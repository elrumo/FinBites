#!/usr/bin/env bun
// StartBites CLI: create a project from the template, see which features are on,
// turn more on later, and deploy to Dokploy (one server or several). Zero dependencies.

import { existsSync, mkdtempSync, readdirSync, readFileSync, writeFileSync, copyFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { execFileSync } from 'node:child_process'
import { basename, dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { parseArgs, makePrompter, makeSession, closePrompts, readEnv, readAllEnv, writeEnv, readManifest, writeManifest, isProject, secret, slugify, projectNames, git, bold, dim, green, yellow, fail, normalizeUrl, readGlobalEnv, saveGlobalEnv, GLOBAL_ENV, MANIFEST } from './lib.mjs'
import { featureById, featuresFor, optionalFeatures, profilesOf } from './features.mjs'
import { deploy, sync, deployAndWait, dokployClient, credentials } from './dokploy.mjs'
import { ROLES } from './cluster.mjs'
import { updateProject } from './update.mjs'
import { renderTree, writeTree, hashTree, reconcile, withNeeds, activeUnits, FEATURE_UNITS } from './profile.mjs'

const HERE = dirname(fileURLToPath(import.meta.url))
const TEMPLATE_ROOT = resolve(HERE, '..')
const DEFAULT_TEMPLATE = process.env.STARTBITES_TEMPLATE || 'https://github.com/elrumo/start-bites.git'

const HELP = `${bold('startbites')}: scaffold, extend and deploy a Nuxt + Parse project

  ${bold('startbites create [dir]')}      new project from the template, with a setup wizard
  ${bold('startbites create --app-only')} just the Nuxt app + a Dockerfile (no Parse/Mongo/Redis stack); you pick the features
  ${bold('startbites create --lite')}     Nuxt + Nuxt UI + PWA and nothing else (optionally one shared login)
  ${bold('startbites prune')}             remove the code, files and dependencies of features this project does not use (--dry-run to look first)
  ${bold('startbites update')}            update every dependency to the latest; majors one at a time, kept only if the check passes (--dry-run, --check "cmd", --no-check)
  ${bold('startbites init')}              run the wizard in an existing checkout (e.g. a duplicated repo)
  ${bold('startbites status')}            what is on, what is off, what is half-configured
  ${bold('startbites add [feature]')}     turn a feature on (or reconfigure it)
  ${bold('startbites remove [feature]')}  turn a feature off
  ${bold('startbites deploy')}            push to GitHub, create the app in Dokploy (compose; a Dockerfile Application for --lite/--app-only), set env + domains, deploy
  ${bold('startbites deploy --role secondary')}   the same for one server of a multi-server setup
  ${bold('startbites deploy sync')}       push the current settings to Dokploy and redeploy (all servers, or --role)
  ${bold('startbites deploy status')}     Dokploy's view of each deployment
  ${bold('startbites cluster')}           multi-server setup (same as \`add cluster\`); \`cluster status\` checks the peers

Features: ${optionalFeatures().map(f => f.id).join(', ')}, basicauth  (app-only: accounts instead of storage/dashboard/cluster; lite: basicauth only)

Options: --yes (accept defaults, never prompt)  --set KEY=VALUE (answer a prompt)  --json (status)
  create:  --template <git url>  --no-install  --no-git  --app-only | --lite  (or --set MODE=app|lite)
  add helpbites:  --admin-key ak_…  (or HELPBITES_ADMIN_KEY)  creates the HelpBites project for you
  deploy:  the Dokploy URL and key are remembered in ~/.startbites/config.env (also holds BUNNY_API_KEY, which points the domains' DNS at Dokploy) and reused by every project
           --dokploy-url  --api-key  --domain  --files-domain  --dashboard-domain  --repo owner/name  --branch
           --bunny-key <key> (or BUNNY_API_KEY)  creates A records at Bunny DNS for the domains; --server-ip <ip> (saved per Dokploy instance), --dns-zone
           --role primary|secondary|tertiary  --roles mongo=primary,parse=secondary,…  --server-id <dokploy server>
Run from the project root. Secrets only ever go in .env / .env.cluster (gitignored).`

// ---- helpers ------------------------------------------------------------------

function projectRoot() {
  const root = process.cwd()
  if (!isProject(root)) fail(`Run this inside a StartBites project (a folder with ${MANIFEST} and docker-compose.yml), or use \`startbites create\`.`)
  return root
}

/** 'full' (the bundled stack), 'app' (Nuxt app, services you run), 'lite' (Nuxt + Nuxt UI + PWA). */
const modeOf = root => readManifest(root).mode || 'full'
const FOLDER_NOTE = { app: 'app-only project', lite: 'lite project' }

function ensureEnvFile(root) {
  const env = join(root, '.env')
  if (!existsSync(env)) copyFileSync(join(root, '.env.example'), env)
  return env
}

const urlsFor = (root, env) => [...new Set([env.APP_URL, readManifest(root).domains?.app && `https://${readManifest(root).domains.app}`, 'http://localhost:3000'].filter(Boolean))]

async function enableFeature(root, id, ctx) {
  const feature = featureById(id)
  const envFile = ensureEnvFile(root)
  const env = readEnv(envFile)
  const features = { meilisearch: featureById('meilisearch').detect(env, root).state !== 'off', rustfs: profilesOf(env).includes('rustfs'), accounts: (readManifest(root).features || []).includes('accounts') || featureById('accounts').detect(env, root).state !== 'off' }
  const updates = await feature.enable({ ...ctx, env, root, features, appOnly: modeOf(root) !== 'full', appName: env.APP_NAME || readManifest(root).name, appUrls: urlsFor(root, env) })
  writeEnv(envFile, updates)
  if (id === 'helpbites') writeManifest(root, { helpbites: { enabled: true } })
  console.log(`${green('✓')} ${feature.label} enabled`)
  return updates
}

// ---- commands -----------------------------------------------------------------

function printStatus(root, asJson) {
  const hasEnv = existsSync(join(root, '.env'))
  const env = hasEnv ? readEnv(join(root, '.env')) : readEnv(join(root, '.env.example'))
  const appOnly = modeOf(root) !== 'full'
  const rows = featuresFor(modeOf(root)).map(f => ({ id: f.id, label: f.label, core: Boolean(f.core), ...f.detect(env, root) }))
  const manifest = readManifest(root)
  if (asJson) return console.log(JSON.stringify({ name: manifest.name, mode: modeOf(root), profiles: profilesOf(env), features: rows, deployments: manifest.deployments || null, domains: manifest.domains || null, cluster: manifest.cluster || null }, null, 2))

  console.log(`\n${bold(manifest.name || basename(root))}${hasEnv ? '' : yellow('   (no .env yet: run `startbites init`)')}\n`)
  for (const r of rows) {
    const mark = r.state === 'on' ? green('● on     ') : r.state === 'partial' ? yellow('◐ partial') : dim('○ off    ')
    console.log(`  ${mark}  ${r.label.padEnd(36)} ${dim(r.note || '')}`)
  }
  if (appOnly) return console.log(`\n  ${dim('app only: build the Dockerfile anywhere (docker build -t app . && docker run --env-file .env -p 3000:3000 app)')}${rows.some(r => !r.core && r.state === 'off') ? `\n  ${dim(`Turn on: startbites add ${rows.filter(r => !r.core && r.state === 'off').map(r => r.id).join(' | ')}`)}` : ''}\n`)
  console.log(`\n  compose profiles (local): ${profilesOf(env).join(', ') || dim('none')}`)
  const deployments = Object.entries(manifest.deployments || {})
  if (!deployments.length) console.log(`  dokploy: ${dim('not deployed (startbites deploy)')}`)
  for (const [key, d] of deployments) console.log(`  dokploy ${key.padEnd(9)} ${green('linked')} ${dim(`${d.url}${key !== 'main' && manifest.cluster?.servers?.[key] ? `  (${manifest.cluster.servers[key].address})` : ''}`)}`)
  if (manifest.domains?.app) console.log(`  app: https://${manifest.domains.app}`)
  if (manifest.cluster?.servers) {
    const missingRoles = Object.keys(manifest.cluster.servers).filter(r => !manifest.deployments?.[r])
    if (missingRoles.length) console.log(`  ${yellow('not deployed yet:')} ${missingRoles.join(', ')}  ${dim('(startbites deploy --role …)')}`)
  }
  const off = rows.filter(r => !r.core && r.state === 'off').map(r => r.id)
  if (off.length) console.log(`\n  ${dim(`Turn on: startbites add ${off.join(' | ')}`)}`)
  console.log()
}

/** For lite and app projects the files depend on the features, so they are chosen before anything is written. */
async function askFeatures(mode, p, args) {
  console.log(`\n${bold('Features')} ${dim('(only what you pick is included in the project; add more later with `startbites add`)')}`)
  const chosen = []
  for (const f of optionalFeatures(mode)) if (await p.confirm(`  Include ${f.label}?`, false, { key: `ENABLE_${f.id.toUpperCase()}` })) chosen.push(f.id)
  return chosen
}

const needsNote = (mode, chosen) => {
  const all = withNeeds(mode, chosen)
  const extra = all.filter(id => !chosen.includes(id))
  if (extra.length) console.log(dim(`  Also included because ${chosen.join(' / ')} need${chosen.length === 1 ? 's' : ''} it: ${extra.join(', ')}`))
  return all
}

/** Render the template for these features into `root` (creating it, or updating what the user has not edited). */
function syncFilesFrom(source, root, mode, features) {
  const manifest = readManifest(root)
  const files = renderTree(source, { mode, features })
  const templatePkg = JSON.parse(readFileSync(join(source, 'package.json'), 'utf8'))
  let hashes
  if (!existsSync(join(root, 'package.json'))) hashes = writeTree(root, files)
  else {
    const out = reconcile(root, files, manifest.files || {}, { templatePkg, units: activeUnits(mode, features) })
    hashes = out.hashes
    if (out.skipped.length) console.log(yellow(`  You edited these, so they were not updated for the feature change: ${out.skipped.join(', ')}\n  Copy the matching parts from the template, or revert them and run the command again.`))
    if (out.kept.length) console.log(yellow(`  You edited these, so they were not removed: ${out.kept.join(', ')}`))
  }
  writeManifest(root, { template: 'start-bites', version: 1, mode, features, files: hashes })
}

const syncFiles = (root, mode, features, args) => withSource(args, source => syncFilesFrom(source, root, mode, features))

async function wizard(root, args, p, chosen) {
  const mode = modeOf(root)
  const envFile = ensureEnvFile(root)
  const env = readEnv(envFile)
  const manifest = readManifest(root)
  const name = await p.ask('Project name', manifest.name || basename(root), { key: 'APP_NAME' })
  const slug = slugify(name)
  const appUrl = normalizeUrl(await p.ask('Local/dev app URL (production domain comes with `deploy`)', env.APP_URL || 'http://localhost:3000', { key: 'APP_URL' }))

  const base = { APP_NAME: name, APP_URL: appUrl }
  if (mode === 'full') {
    // Fresh checkouts get their own secrets; an existing .env keeps the ones it has.
    if (!env.PARSE_MASTER_KEY || /^change-me/.test(env.PARSE_MASTER_KEY)) base.PARSE_MASTER_KEY = secret(24)
    Object.assign(base, projectNames(name, env))
  } else if (env.REDIS_URL === readEnv(join(root, '.env.example')).REDIS_URL) base.REDIS_URL = '' // nothing bundled: no Redis unless a feature asks for one
  writeEnv(envFile, base)
  writeManifest(root, { name, createdWith: 'startbites' })
  if (mode !== 'full') { // the template's own package name would otherwise stay
    const pkgFile = join(root, 'package.json')
    writeFileSync(pkgFile, JSON.stringify({ ...JSON.parse(readFileSync(pkgFile, 'utf8')), name: slug }, null, 2) + '\n')
  }

  if (mode === 'full') {
    console.log(`\n${bold('Optional features')} ${dim('(you can add any of these later with `startbites add`)')}`)
    // The cluster is asked last: it depends on whether Meilisearch and RustFS were chosen.
    for (const f of [...optionalFeatures(mode).filter(f => f.id !== 'cluster'), featureById('cluster')]) {
      const on = f.detect(readEnv(envFile), root).state === 'on'
      if (await p.confirm(`  Enable ${f.label}?${on ? ' (already on)' : ''}`, false, { key: `ENABLE_${f.id.toUpperCase()}` })) await enableFeature(root, f.id, { p, args })
    }
  } else {
    // A project made by `create` already has its files; `init` on an existing one asks and re-renders.
    if (!chosen) { chosen = needsNote(mode, await askFeatures(mode, p, args)); await syncFiles(root, mode, chosen, args) }
    for (const id of chosen) await enableFeature(root, id, { p, args })
  }
  printStatus(root)
}

const GITIGNORE = ['node_modules', '.nuxt', '.output', '.data', '.env', '.env.*', '!.env.example', '.DS_Store', 'dist', '*.log', '.idea', '.vscode', '.claude', 'startbites.json']

/** Make sure .gitignore keeps secrets and build output out of the first commit (adds only what is missing). */
function ensureGitignore(root) {
  const file = join(root, '.gitignore')
  const text = existsSync(file) ? readFileSync(file, 'utf8') : ''
  const have = new Set(text.split('\n').map(l => l.trim()))
  const missing = GITIGNORE.filter(l => !have.has(l))
  if (missing.length) writeFileSync(file, text.replace(/\n*$/, '\n') + missing.join('\n') + '\n')
}

/** Offer to publish the new repo as a private GitHub repo with `gh`. */
async function offerGithubPush(root, name, p) {
  if (!await p.confirm('Push this project to your GitHub as a private repo?', false, { key: 'GITHUB_PUSH' })) return
  try {
    execFileSync('gh', ['repo', 'create', await p.ask('Repository name', slugify(name), { key: 'GITHUB_REPO' }), '--private', '--source', '.', '--remote', 'origin', '--push'], { cwd: root, stdio: 'inherit' })
    console.log(`${green('✓')} pushed to GitHub (private)`)
  } catch {
    console.log(yellow('Could not create the repo (is `gh` installed and logged in?). Run `gh auth login`, then `gh repo create --private --source . --push`.'))
  }
}

/** A short README for lite and app projects (the template's own README describes the full stack). */
function writeReadme(root, mode, features) {
  const name = readManifest(root).name || basename(root)
  const image = slugify(basename(root))
  writeFileSync(join(root, 'README.md'), `# ${name}

A Nuxt 4 + Nuxt UI app with a PWA manifest, started from StartBites (${mode} project${features.length ? `; features: ${features.join(', ')}` : ''}).

\`\`\`bash
bun install && bun run dev        # http://localhost:3000
docker build -t ${image} . && docker run --env-file .env -p 3000:3000 ${image}
\`\`\`

Settings are env vars (\`.env.example\` lists the ones this project reads). Deploy the \`Dockerfile\` anywhere (Dokploy: Application → Dockerfile) with the same variables.
\`startbites status\` shows what is on; \`startbites add <feature>\` / \`remove <feature>\` change it.
`)
}

/** Where the template to render comes from: this checkout if it is the template itself (its sources still carry the `@feature` markers; a generated project's do not), else a fresh clone. */
async function withSource(args, fn) {
  const isTemplate = isProject(TEMPLATE_ROOT) && /^# @end$/m.test(readFileSync(join(TEMPLATE_ROOT, '.env.example'), 'utf8'))
  if (!args.values.template && isTemplate) return fn(TEMPLATE_ROOT)
  const dir = mkdtempSync(join(tmpdir(), 'startbites-'))
  console.log(dim(`Cloning ${args.values.template || DEFAULT_TEMPLATE}…`))
  try {
    execFileSync('git', ['clone', '--depth', '1', args.values.template || DEFAULT_TEMPLATE, dir], { stdio: 'inherit' })
    return await fn(dir)
  } finally { rmSync(dir, { recursive: true, force: true }) }
}

async function create(args, p) {
  const target = resolve(args._[1] || await p.ask('Project directory', 'my-app'))
  // A folder left by an unfinished `create` is picked up where it stopped instead of refused.
  const continuing = p.resumed && isProject(target)
  if (!continuing && existsSync(target) && readdirSync(target).length) fail(`${target} is not empty`)

  const mode = continuing ? modeOf(target) : args.flags.has('lite') ? 'lite' : args.flags.has('app-only') ? 'app' : await p.choose('What do you want to create?', [
    { value: 'full', label: 'Full stack: Nuxt app + Parse, MongoDB, Redis in a docker-compose file (Dokploy-ready)' },
    { value: 'app', label: 'Nuxt app: the app and a Dockerfile, only the features you choose (services you run yourself)' },
    { value: 'lite', label: 'Lite: Nuxt + Nuxt UI + PWA and nothing else (plus a Dockerfile)' }
  ], 'full', { key: 'MODE' })

  let chosen
  if (continuing) {
    console.log(dim(`Continuing the unfinished setup in ${target}`))
    chosen = readManifest(target).features
  } else {
    if (mode !== 'full') chosen = needsNote(mode, await askFeatures(mode, p, args))
    await withSource(args, (source) => {
      if (mode === 'full') writeTree(target, renderTree(source, { mode }))
      else syncFilesFrom(source, target, mode, chosen)
    })
    writeManifest(target, { template: 'start-bites', version: 1, mode })
    if (mode !== 'full') writeReadme(target, mode, chosen)
  }

  await wizard(target, args, p, chosen)
  if (mode !== 'full') writeReadme(target, mode, readManifest(target).features)
  ensureGitignore(target)
  if (!args.flags.has('no-git')) {
    git(['init', '-q', '-b', 'main'], { cwd: target })
    git(['add', '-A'], { cwd: target })
    git(['commit', '-q', '-m', 'Initial commit from StartBites'], { cwd: target })
    console.log(`${green('✓')} git repository created`)
    await offerGithubPush(target, readManifest(target).name || basename(target), p)
  }
  if (!args.flags.has('no-install') && await p.confirm('Install dependencies (updated to the latest versions) now?', true)) execFileSync('bun', ['update', '--latest'], { cwd: target, stdio: 'inherit' })

  if (mode !== 'full') return console.log(`\n${green('Done.')} Next:\n  cd ${target}\n  bun run dev\n  docker build -t app . && docker run --env-file .env -p 3000:3000 app   ${dim('the Dockerfile is what you deploy')}\n`)
  console.log(`\n${green('Done.')} Next:\n  cd ${target}\n  docker compose -f docker-compose.yml -f docker-compose.dev.yml up -d sb-mongo sb-parse sb-redis\n  bun run dev\n  bun startbites deploy      ${dim('when you want it live on Dokploy')}\n`)
}

async function add(args, p, enable) {
  const root = projectRoot()
  const mode = modeOf(root)
  let id = args._[1]
  if (!id) id = await p.choose(`Which feature to turn ${enable ? 'on' : 'off'}?`, optionalFeatures(mode).map(f => ({ value: f.id, label: `${f.label} ${dim(`(${f.detect(readEnv(join(root, '.env')), root).state})`)}` })), undefined, { key: 'FEATURE' })
  const feature = featureById(id)
  if (!feature || feature.core || !optionalFeatures(mode).includes(feature)) fail(`Unknown feature "${id}"${FOLDER_NOTE[mode] ? ` for a ${FOLDER_NOTE[mode]}` : ''}. Options: ${optionalFeatures(mode).map(f => f.id).join(', ')}`)
  // lite and app projects always follow their features; a full project does once `prune` has trimmed it
  const trimmed = (mode !== 'full' || Boolean(readManifest(root).features)) && FEATURE_UNITS.includes(id)
  const had = readManifest(root).features || []

  if (enable) {
    if (trimmed) {
      const features = needsNote(mode, [...new Set([...had, id])])
      await syncFiles(root, mode, features, args)
      // what the new feature pulled in needs its settings too
      for (const dep of features.filter(f => f !== id && !had.includes(f))) await enableFeature(root, dep, { p, args })
    }
    await enableFeature(root, id, { p, args })
  } else {
    const rest = had.filter(f => f !== id)
    if (trimmed && withNeeds(mode, rest).includes(id)) fail(`${feature.label} is needed by ${rest.filter(f => withNeeds(mode, [f]).includes(id)).join(', ')}: remove that first.`)
    writeEnv(ensureEnvFile(root), feature.disable(readEnv(join(root, '.env'))))
    await feature.onDisable?.(root)
    console.log(`${green('✓')} ${feature.label} disabled`)
    if (trimmed) await syncFiles(root, mode, rest, args)
  }
  if (mode !== 'full') {
    writeReadme(root, mode, readManifest(root).features)
    return console.log(dim('Run `bun install` if dependencies changed. Code of features that are off was removed from the project.'))
  }
  if (Object.keys(readManifest(root).deployments || {}).length) {
    if (args.flags.has('sync') || await p.confirm('This project is deployed on Dokploy. Push the new settings and redeploy?', false)) await syncAndDeploy(root, args)
    else console.log(dim('Run `startbites deploy sync` when you want Dokploy to pick this up.'))
  }
}

/** Remove what the project does not use: the files, `@feature` blocks and dependencies of every feature that is off. */
async function prune(args, p) {
  const root = projectRoot()
  const mode = modeOf(root)
  const envFile = join(root, '.env')
  if (!existsSync(envFile)) fail('No .env yet: run `startbites init` first, so what is used can be told from what is not.')
  const env = readEnv(envFile)
  // `accounts` is the bundled Parse in a full project: always used there.
  const used = FEATURE_UNITS.filter(id => (mode === 'full' && id === 'accounts') || featureById(id).detect(env, root).state !== 'off')
  const keep = withNeeds(mode, used)
  const manifest = readManifest(root)

  await withSource(args, async (source) => {
    const templatePkg = JSON.parse(readFileSync(join(source, 'package.json'), 'utf8'))
    const want = renderTree(source, { mode, features: keep })
    // Trimmed projects remember what they were rendered from; a full one is compared with the whole template.
    const previous = manifest.files || hashTree(renderTree(source, { mode }))
    const gone = Object.keys(previous).filter(f => !want.has(f) && existsSync(join(root, f)))
    const off = FEATURE_UNITS.filter(id => !keep.includes(id))
    console.log(`\n${bold('Used:')} ${keep.join(', ') || dim('nothing beyond the app')}\n${bold('Unused:')} ${off.join(', ') || dim('nothing')}`)
    if (!gone.length) return console.log(`\n${green('✓')} Nothing to remove.`)
    console.log(`\nWould remove ${gone.length} file(s):\n${gone.map(f => `  ${f}`).join('\n')}\n${dim('plus the unused feature code inside shared files, and their dependencies in package.json')}`)
    if (args.flags.has('dry-run')) return
    if (!await p.confirm('Remove them? (files you edited are never touched)', false, { key: 'PRUNE' })) return console.log('Left as it was.')
    const out = reconcile(root, want, previous, { templatePkg, units: activeUnits(mode, keep) })
    writeManifest(root, { features: keep, files: out.hashes })
    if (mode !== 'full') writeReadme(root, mode, keep)
    if (out.skipped.length) console.log(yellow(`  You edited these, so they were not updated: ${out.skipped.join(', ')}`))
    if (out.kept.length) console.log(yellow(`  You edited these, so they were not removed: ${out.kept.join(', ')}`))
    console.log(`${green('✓')} Pruned. Run \`bun install\` to drop the unused dependencies. \`startbites add <feature>\` brings any of it back.`)
  })
}

async function syncAndDeploy(root, args) {
  for (const { api, composeId, applicationId, key } of await sync({ root, args })) {
    await deployAndWait({ api, composeId, applicationId })
    console.log(`${green('✓')} ${key} deployed`)
  }
}

async function deployCommand(args, p) {
  const root = projectRoot()
  const sub = args._[1]
  if (sub === 'sync') return syncAndDeploy(root, args)
  if (sub === 'status') {
    const m = readManifest(root)
    const env = readAllEnv(root)
    const entries = Object.entries(m.deployments || {})
    if (!entries.length) fail('Not deployed yet')
    for (const [key, d] of entries) {
      const api = dokployClient(d.url, credentials({ args, env, key, saved: d }).apiKey)
      const c = d.applicationId ? await api.get('application.one', { applicationId: d.applicationId }) : await api.get('compose.one', { composeId: d.composeId })
      console.log(`${key.padEnd(10)} ${c.name}: ${c.applicationStatus || c.composeStatus}`)
    }
    return
  }
  if (sub) fail(`Unknown deploy command "${sub}"`)

  const { api, composeId, applicationId, appDomain, url, apiKey, bunnyKey, key } = await deploy({ root, p, args })
  const suffix = key === 'main' ? '' : `_${key.toUpperCase()}`
  // Remember where to deploy next time: the URL in .env, and URL + key machine-wide (never overwriting what is already there).
  writeEnv(join(root, '.env'), { [`DOKPLOY_URL${suffix}`]: url, ...(args.values['api-key'] ? { [`DOKPLOY_API_KEY${suffix}`]: args.values['api-key'] } : {}) })
  const known = readGlobalEnv()
  const fresh = Object.fromEntries(Object.entries({ DOKPLOY_URL: url, DOKPLOY_API_KEY: apiKey, BUNNY_API_KEY: bunnyKey }).filter(([k, v]) => v && !known[k] && !(suffix && k.startsWith('DOKPLOY')))) // per-server pairs belong to one cluster, not to the machine
  if (Object.keys(fresh).length) { saveGlobalEnv(fresh); console.log(dim(`Saved the Dokploy URL/key and Bunny key in ${GLOBAL_ENV}: other projects will not ask again.`)) }
  await deployAndWait({ api, composeId, applicationId })
  console.log(`\n${green('✓')} ${key === 'main' ? '' : `${key} `}deployed. App: ${bold(`https://${appDomain}`)}  ${dim('(DNS must point the domain at your Dokploy server)')}`)

  const env = readEnv(join(root, '.env'))
  if (env.HELPBITES_URL && (args.values['admin-key'] || process.env.HELPBITES_ADMIN_KEY)) {
    const { setupHelpbites } = await import('./helpbites.mjs')
    await setupHelpbites({ url: env.HELPBITES_URL, adminKey: args.values['admin-key'] || process.env.HELPBITES_ADMIN_KEY, name: env.APP_NAME, siteUrl: `https://${appDomain}`, origins: [`https://${appDomain}`] })
    console.log(`${green('✓')} HelpBites now allows https://${appDomain}`)
  }
  const m = readManifest(root)
  if (m.cluster?.servers) {
    const left = Object.keys(m.cluster.servers).filter(r => !m.deployments?.[r])
    console.log(left.length ? `\nNext servers: ${left.map(r => `startbites deploy --role ${r}`).join('  |  ')}` : `\nAll servers deployed. Point ${m.domains.app}${m.domains.files ? ` and ${m.domains.files}` : ''} at them with DNS failover or a load balancer (health check: /api/health, role in the X-Node-Role header), see docs/CLUSTER.md.`)
  }
}

async function clusterCommand(args, p) {
  const sub = args._[1] || 'setup'
  if (sub === 'setup') { args._ = ['add', 'cluster']; return add(args, p, true) }
  if (sub === 'status') {
    const root = projectRoot()
    execFileSync('bun', ['scripts/cluster-status.mjs'], { cwd: root, stdio: 'inherit', env: { ...process.env, ...readAllEnv(root) } })
    return
  }
  fail(`Unknown cluster command "${sub}" (setup, status)`)
}

async function updateCommand(args) {
  const root = projectRoot()
  const scripts = JSON.parse(readFileSync(join(root, 'package.json'), 'utf8')).scripts || {}
  const check = args.flags.has('no-check') ? '' : args.values.check || (scripts.test ? 'bun run test' : '')
  await updateProject(root, { check, dryRun: args.flags.has('dry-run') })
}

// ---- main ----------------------------------------------------------------------

async function main() {
  let args
  try { args = parseArgs(process.argv.slice(2)) } catch (e) { return fail(e.message) }
  const command = args._[0]
  if (args.flags.has('help') || !command || command === 'help') return console.log(HELP)
  const session = makeSession([command, ...args._.slice(1), process.cwd()].join(' '))
  const p = makePrompter(args, session)
  if (session.resumed && !p.quiet) console.log(dim('Your answers from the last unfinished run are the defaults: press Enter to keep them.'))
  try {
    if (command === 'create') await create(args, p)
    else if (command === 'init') await wizard(projectRoot(), args, p)
    else if (command === 'status') printStatus(projectRoot(), args.flags.has('json'))
    else if (command === 'add') await add(args, p, true)
    else if (command === 'remove') await add(args, p, false)
    else if (command === 'deploy') await deployCommand(args, p)
    else if (command === 'update') await updateCommand(args)
    else if (command === 'prune') await prune(args, p)
    else if (command === 'cluster') await clusterCommand(args, p)
    else fail(`Unknown command "${command}". Try \`startbites help\`.`)
    session.clear()
  } catch (error) {
    fail(error.message)
  } finally {
    closePrompts()
  }
}

main()
