// Dokploy deployment through its HTTP API (`x-api-key`, an admin user's key).
// Flow: GitHub repo -> Dokploy project -> compose app from that repo -> env ->
// domains -> deploy. Safe to re-run: it finds what it created last time (ids
// are kept in startbites.json under `deployments`) and updates it.
//
// One project can have several deployments, one per server (primary, secondary,
// tertiary): each is its own compose app, on its own Dokploy (or on a remote
// server of the same Dokploy, with --server-id), with its role in its env.

import { execFileSync } from 'node:child_process'
import { join } from 'node:path'
import { readAllEnv, writeEnv, projectNames, readGlobalEnv, saveGlobalEnv, writeManifest, readManifest, normalizeUrl, parseGithubRemote, git, dim, green, yellow } from './lib.mjs'
import { COMPONENTS, ROLES, parseComponentRoles } from './cluster.mjs'
import { bunnyClient, serverIp, ipKey, pointDomains } from './bunny.mjs'

export function dokployClient(url, apiKey) {
  const base = `${normalizeUrl(url)}/api`
  async function call(procedure, { method = 'GET', query, body } = {}) {
    const qs = query ? `?${new URLSearchParams(query)}` : ''
    const res = await fetch(`${base}/${procedure}${qs}`, {
      method, headers: { 'x-api-key': apiKey, 'content-type': 'application/json' }, body: body ? JSON.stringify(body) : undefined, signal: AbortSignal.timeout(60_000)
    })
    const text = await res.text()
    const data = text ? (() => { try { return JSON.parse(text) } catch { return text } })() : null
    if (!res.ok) throw new Error(`Dokploy ${procedure} -> ${res.status} ${typeof data === 'object' && data ? (data.message || JSON.stringify(data)).slice(0, 300) : String(data).slice(0, 300)}`)
    return data
  }
  return { get: (p, query) => call(p, { query }), post: (p, body) => call(p, { method: 'POST', body }) }
}

const KEEP_OUT = k => k.startsWith('DOKPLOY_') || k === 'PARSE_URL' || k === 'REDIS_URL' || k === 'COMPOSE_PROJECT_NAME'

/** The environment text Dokploy gets: .env (+ .env.cluster) minus CLI-only and localhost-only keys, plus overrides. */
export function productionEnv(env, overrides = {}) {
  return Object.entries({ ...env, ...overrides }).filter(([k, v]) => !KEEP_OUT(k) && v !== undefined && v !== '')
    .map(([k, v]) => `${k}=${/[\s#"'$]/.test(v) ? JSON.stringify(v) : v}`).join('\n') + '\n'
}

/**
 * Compose profiles for one server. `cluster` (gateway + replica-set bootstrap) on any
 * multi-server deployment; `rustfs-sync` where RustFS is not the primary copy; `dashboard`
 * only where this server was given a dashboard domain.
 */
export function profilesFor(env, { role, roleOverrides = {}, dashboard }) {
  const set = new Set(String(env.COMPOSE_PROFILES || '').split(',').map(s => s.trim()).filter(Boolean))
  for (const p of ['cluster', 'rustfs-sync', 'dashboard']) set.delete(p)
  if (role) {
    set.add('cluster')
    if (set.has('rustfs') && (roleOverrides.RUSTFS_ROLE || role) !== 'primary') set.add('rustfs-sync')
  }
  if (dashboard) set.add('dashboard')
  return [...set].join(',')
}

/** Everything that differs per server and per deployment, on top of the shared env. */
export function deploymentEnv({ env, role, roleOverrides = {}, appDomain, filesDomain, address, dashboard }) {
  const clustered = Boolean(role)
  return {
    APP_URL: `https://${appDomain}`,
    ...(filesDomain ? { S3_PUBLIC_URL: `https://${filesDomain}/${env.S3_BUCKET || 'files'}` } : {}),
    ...(clustered ? { REPLICA_ROLE: role, PEER_BIND_IP: address, ...roleOverrides } : {}),
    COMPOSE_PROFILES: profilesFor(env, { role, roleOverrides, dashboard })
  }
}

/** Dokploy URL and key for one deployment: a role-specific pair (DOKPLOY_URL_SECONDARY…) wins over the shared one; the project's .env wins over the machine-wide config (~/.startbites/config.env). */
export function credentials({ args, env, key, saved }) {
  const suffix = key === 'main' ? '' : `_${key.toUpperCase()}`
  const g = readGlobalEnv()
  const url = args.values['dokploy-url'] || process.env[`DOKPLOY_URL${suffix}`] || env[`DOKPLOY_URL${suffix}`] || saved?.url || process.env.DOKPLOY_URL || env.DOKPLOY_URL || g[`DOKPLOY_URL${suffix}`] || g.DOKPLOY_URL
  const apiKey = args.values['api-key'] || process.env[`DOKPLOY_API_KEY${suffix}`] || env[`DOKPLOY_API_KEY${suffix}`] || process.env.DOKPLOY_API_KEY || env.DOKPLOY_API_KEY || g[`DOKPLOY_API_KEY${suffix}`] || g.DOKPLOY_API_KEY
  return { url, apiKey, suffix }
}

/** Make sure the project is a GitHub repo with its code pushed; returns { owner, repo, branch }. */
async function ensureGithub({ root, p, args }) {
  const remote = git(['remote', 'get-url', 'origin'], { cwd: root, allowFail: true })
  let gh = parseGithubRemote(remote)
  const branch = args.values.branch || git(['rev-parse', '--abbrev-ref', 'HEAD'], { cwd: root, allowFail: true }) || 'main'

  if (args.values.repo) {
    const [owner, repo] = args.values.repo.split('/')
    return { owner, repo, branch }
  }
  if (!gh) {
    if (!await p.confirm('No GitHub remote yet. Create a private GitHub repo with `gh` and push this project?', true)) {
      throw new Error('Dokploy deploys from GitHub: add an `origin` remote and push, or pass --repo owner/name')
    }
    const name = await p.ask('Repository name', readManifest(root).name)
    if (git(['status', '--porcelain'], { cwd: root, allowFail: true })) { git(['add', '-A'], { cwd: root }); git(['commit', '-m', 'Initial commit from StartBites'], { cwd: root }) }
    execFileSync('gh', ['repo', 'create', name, '--private', '--source', '.', '--remote', 'origin', '--push'], { cwd: root, stdio: 'inherit' })
    gh = parseGithubRemote(git(['remote', 'get-url', 'origin'], { cwd: root }))
  } else if (git(['status', '--porcelain'], { cwd: root, allowFail: true }) || git(['log', `origin/${branch}..HEAD`, '--oneline'], { cwd: root, allowFail: true })) {
    if (await p.confirm(`Uncommitted or unpushed changes on ${branch}. Commit everything and push to ${gh.owner}/${gh.repo}?`, true)) {
      if (git(['status', '--porcelain'], { cwd: root })) { git(['add', '-A'], { cwd: root }); git(['commit', '-m', 'Update from StartBites'], { cwd: root }) }
      git(['push', 'origin', branch], { cwd: root })
    }
  }
  if (!gh) throw new Error('Could not work out the GitHub repository')
  return { ...gh, branch }
}

function pickRole(args, manifest) {
  const role = args.values.role
  if (role && !ROLES.includes(role)) throw new Error(`--role must be one of ${ROLES.join(', ')}`)
  if (role && !manifest.cluster?.servers?.[role]) throw new Error(`No ${role} server configured: run \`startbites add cluster\` first`)
  return role || null
}

/** Ask for replicas, the registry images go through and the build server (listed from Dokploy); --set REPLICAS / REGISTRY / BUILD_SERVER (an id or "none") answer them. A build server needs a registry to hand the image over. */
async function runtimeChoices({ api, p }) {
  const list = async path => { const r = await api.get(path).catch(() => []); return Array.isArray(r) ? r : [] }
  const replicas = Math.max(1, Math.floor(Number(await p.ask('How many replicas?', '1', { key: 'REPLICAS' }))) || 1)
  const registries = await list('registry.all')
  const buildServers = await list('server.buildServers')
  const none = (label) => ({ value: 'none', label })
  const registryOptions = registries.map(r => ({ value: r.registryId, label: r.registryName }))
  let registryId = registries.length ? await p.choose('Which registry should the image be pushed to?', [none('None (keep the image on the server)'), ...registryOptions], 'none', { key: 'REGISTRY' }) : 'none'
  const buildServerId = buildServers.length ? await p.choose('Which build server?', [none('None (build on the deployment server)'), ...buildServers.map(s => ({ value: s.serverId, label: s.name }))], 'none', { key: 'BUILD_SERVER' }) : 'none'
  if (buildServerId !== 'none' && registryId === 'none') {
    if (!registries.length) throw new Error('A build server hands the image over through a registry: add one in Dokploy (Settings -> Registry) first')
    registryId = await p.choose('Which registry should the build server push to?', registryOptions, registries[0].registryId, { key: 'REGISTRY' })
  }
  return { replicas, ...(registryId !== 'none' ? { registryId } : {}), ...(buildServerId !== 'none' ? { buildServerId, buildRegistryId: registryId } : {}) }
}

/** Create or update the Dokploy app for one server (a compose app; for app-only and lite projects an Application built from the Dockerfile) and return what is needed to deploy it. */
export async function deploy({ root, p, args, log = console.log }) {
  const manifest = readManifest(root)
  const env = readAllEnv(root)
  const single = ['app', 'lite'].includes(manifest.mode) // one Dockerfile, no compose, no cluster
  let role = pickRole(args, manifest)
  if (!role && manifest.cluster?.servers) {
    role = await p.choose('Which server is this deployment?', Object.keys(manifest.cluster.servers).map(r => ({ value: r, label: `${r} (${manifest.cluster.servers[r].address})` })), undefined, { key: 'ROLE' })
  }
  const key = role || 'main'
  const saved = manifest.deployments?.[key]

  const creds = credentials({ args, env, key, saved })
  const url = normalizeUrl(creds.url || await p.ask(`Dokploy URL${role ? ` for the ${role} server` : ''} (https://dokploy.example.com)`))
  const apiKey = creds.apiKey || await p.ask('Dokploy API key (Settings -> Profile -> API/CLI)')
  if (!url || !apiKey) throw new Error('A Dokploy URL and API key are required')
  const api = dokployClient(url, apiKey)

  // Domains are shared by every server of a cluster (DNS or a load balancer picks one), so asked once.
  const appDomain = args.values.domain || manifest.domains?.app || await p.ask('Domain for the app (app.example.com)')
  if (!appDomain) throw new Error('The app needs a domain')
  const usesRustfs = !single && String(env.COMPOSE_PROFILES || '').split(',').includes('rustfs')
  const filesDomain = usesRustfs ? (args.values['files-domain'] || manifest.domains?.files || await p.ask('Domain for file downloads (files.example.com)')) : ''
  if (usesRustfs && !filesDomain) throw new Error('Bundled RustFS needs a public domain so browsers can fetch files')
  // The Parse dashboard runs only on servers given a domain for it.
  const wantsDashboard = !single && Boolean(env.PARSE_DASHBOARD_PASSWORD)
  const dashboardDomain = wantsDashboard ? (args.values['dashboard-domain'] ?? saved?.domains?.dashboard ?? await p.ask('Domain for the Parse dashboard on this server (blank = not on this server)', '')) : ''

  log(dim('Checking the Dokploy API key…'))
  const projects = await api.get('project.all')
  const repo = await ensureGithub({ root, p, args })
  const name = manifest.name || repo.repo
  if (!single) { // a project still on the template's names gets its own, kept in .env so later syncs agree; Parse's id and DB name only before the first deploy (they hold data)
    const own = projectNames(name, env, saved ? ['PROJECT_NAME'] : undefined)
    if (Object.keys(own).length) { writeEnv(join(root, '.env'), own); Object.assign(env, own) }
  }
  const composeName = role ? `${name}-${role}` : name

  // --- project + environment
  let project = projects.find(x => x.projectId === saved?.projectId)
  if (!project) {
    // Ask where the app goes; without a terminal (--yes) it joins a project of the same name, else gets a new one. --set PROJECT=<projectId|new> answers it.
    const sameName = projects.find(x => x.name === name)
    const pick = await p.choose('Which Dokploy project should the app go in?', [
      { value: 'new', label: `Create a new project (${name})` },
      ...projects.map(x => ({ value: x.projectId, label: x.name }))
    ], sameName?.projectId || 'new', { key: 'PROJECT' })
    project = projects.find(x => x.projectId === pick)
  }
  if (!project) {
    await api.post('project.create', { name, description: 'Created by StartBites' })
    project = (await api.get('project.all')).find(x => x.name === name)
  }
  if (!project) throw new Error('Created the Dokploy project but could not find it again')
  const projectId = project.projectId
  // Ids kept from an earlier deploy count only while that app still exists in this project (it may have been deleted or the project changed).
  const kind = single ? 'application' : 'compose'
  const idKey = `${kind}Id`
  const savedEnv = project.environments?.find(e => (e[single ? 'applications' : 'compose'] || []).some(c => c[idKey] === saved?.[idKey]))
  const environmentId = savedEnv?.environmentId || project.environments?.[0]?.environmentId
  if (!environmentId) throw new Error('The Dokploy project has no environment')

  // --- source: Dokploy's GitHub app when installed, else a plain git URL (public repos)
  const providers = await api.get('github.githubProviders').catch(() => [])
  const provider = Array.isArray(providers) ? providers[0] : null
  const source = provider
    ? { sourceType: 'github', githubId: provider.githubId || provider.github?.githubId, owner: repo.owner, repository: repo.repo, branch: repo.branch }
    : { sourceType: 'git', customGitUrl: `https://github.com/${repo.owner}/${repo.repo}.git`, customGitBranch: repo.branch }
  if (!provider) log(yellow('No GitHub app connected in Dokploy (Settings -> Git): using the public clone URL, so the repo must be public.'))

  // --- the Dokploy app: compose, or a plain Application building the Dockerfile
  const serverId = args.values['server-id'] || (savedEnv ? saved.serverId : undefined)
  let id = savedEnv ? saved[idKey] : undefined
  const created = !id
  if (!id) {
    const created = await api.post(`${kind}.create`, single
      ? { name: composeName, environmentId, ...(serverId ? { serverId } : {}) }
      : { name: composeName, environmentId, composeType: 'docker-compose', sourceType: source.sourceType, ...(serverId ? { serverId } : {}) })
    id = created?.[idKey]
    if (!id) id = (await api.get('project.one', { projectId })).environments?.flatMap(e => e[kind === 'compose' ? 'compose' : 'applications'] || []).find(c => c.name === composeName)?.[idKey]
  }
  if (!id) throw new Error(`Could not find the ${kind} app Dokploy created`)

  const roleOverrides = args.values.roles !== undefined ? parseComponentRoles(args.values.roles) : (saved?.roleOverrides || {})
  const address = role ? manifest.cluster.servers[role].address : ''
  const overrides = deploymentEnv({ env, role, roleOverrides, appDomain, filesDomain, address, dashboard: Boolean(dashboardDomain) })
  if (single) {
    delete overrides.COMPOSE_PROFILES
    await api.post(source.sourceType === 'github' ? 'application.saveGithubProvider' : 'application.saveGitProvider', source.sourceType === 'github'
      ? { applicationId: id, githubId: source.githubId, owner: source.owner, repository: source.repository, branch: source.branch, buildPath: '/', triggerType: 'push', enableSubmodules: false }
      : { applicationId: id, customGitUrl: source.customGitUrl, customGitBranch: source.customGitBranch, customGitBuildPath: '/', watchPaths: [], enableSubmodules: false })
    await api.post('application.saveBuildType', { applicationId: id, buildType: 'dockerfile', dockerfile: 'Dockerfile', dockerContextPath: '.', dockerBuildStage: '', herokuVersion: '24', railpackVersion: '0.15.4' })
    await api.post('application.saveEnvironment', { applicationId: id, env: productionEnv(env, overrides), buildArgs: '', buildSecrets: '', createEnvFile: true })
    await api.post('application.update', { applicationId: id, autoDeploy: true, ...(created ? await runtimeChoices({ api, p }) : {}) })
  } else {
    await api.post('compose.update', { composeId: id, ...source, composePath: './docker-compose.yml', autoDeploy: true, env: productionEnv(env, overrides) })
  }
  log(green('✓') + ` ${composeName}: ${single ? 'application (Dockerfile)' : 'compose app'} configured (${repo.owner}/${repo.repo}@${repo.branch}${role ? `, role ${role}` : ''})${single ? '' : `, profiles: ${overrides.COMPOSE_PROFILES || 'none'}`}`)

  // --- domains (skip hosts that exist). With several servers, files go through the gateway, which fails over.
  const existing = await api.get(`domain.by${single ? 'Application' : 'Compose'}Id`, { [idKey]: id }).catch(() => [])
  const want = [
    { host: appDomain, port: 3000, ...(single ? {} : { serviceName: 'app' }) },
    ...(filesDomain ? [role ? { host: filesDomain, port: 9100, serviceName: 'sb-gateway' } : { host: filesDomain, port: 9000, serviceName: 'sb-rustfs' }] : []),
    ...(dashboardDomain ? [{ host: dashboardDomain, port: 4040, serviceName: 'sb-parse-dashboard' }] : [])
  ]
  for (const d of want) {
    if (Array.isArray(existing) && existing.some(e => e.host === d.host)) continue
    await api.post('domain.create', { ...d, [idKey]: id, domainType: kind, https: true, certificateType: 'letsencrypt' })
    log(green('✓') + ` Domain ${d.host} -> ${d.serviceName ? `${d.serviceName}:` : ':'}${d.port}`)
  }

  // --- DNS: A records at Bunny pointing at this server. Skipped on clusters, where DNS failover decides who gets traffic.
  let bunnyKey = args.values['bunny-key'] || process.env.BUNNY_API_KEY || env.BUNNY_API_KEY || readGlobalEnv().BUNNY_API_KEY
  if (!bunnyKey && !role) bunnyKey = await p.ask('Bunny.net API key to point the domains at this server (blank = set DNS yourself)', '', { key: 'BUNNY_API_KEY' })
  if (bunnyKey && role) log(yellow('Bunny DNS skipped: with several servers, point the domains at them with DNS failover (docs/CLUSTER.md).'))
  else if (bunnyKey) {
    try {
      const found = await serverIp({ args, api, serverId, dokployUrl: url, known: readGlobalEnv() })
      // A guess is confirmed (and can be changed) once; the answer is kept for this Dokploy instance.
      const ip = found.source === 'given' || found.source === 'saved' ? found.ip : await p.ask(`IP the domains should point to (${found.source})`, found.ip, { key: 'SERVER_IP' })
      if (ip && (found.source === 'given' || (found.source !== 'saved' && !p.quiet))) { saveGlobalEnv({ [ipKey(url, serverId)]: ip }); log(dim(`  Saved ${ip} as the IP of ${new URL(url).hostname}; change it with --server-ip.`)) }
      else if (found.source !== 'saved') log(dim(`  IP ${ip}: ${found.source}. Pass --server-ip to set another.`))
      for (const r of await pointDomains({ bunny: bunnyClient(bunnyKey), hosts: want.map(d => d.host), ip, zoneName: args.values['dns-zone'] })) log(green('✓') + ` DNS ${r.host} -> ${r.ip} (${r.state})`)
    } catch (error) {
      log(yellow(`Bunny DNS failed (${error.message}); point the domains at the server yourself.`))
    }
  }

  const deployment = { url, projectId, environmentId, [idKey]: id, ...(serverId ? { serverId } : {}), ...(Object.keys(roleOverrides).length ? { roleOverrides } : {}), domains: { ...(dashboardDomain ? { dashboard: dashboardDomain } : {}) } }
  writeManifest(root, {
    deployments: { ...manifest.deployments, [key]: deployment },
    domains: { app: appDomain, ...(filesDomain ? { files: filesDomain } : {}) }
  })
  return { api, [idKey]: id, appDomain, url, apiKey, bunnyKey, key }
}

/** Push the current env to a linked compose app (or every one) and return what to redeploy. */
export async function sync({ root, args, log = console.log }) {
  const manifest = readManifest(root)
  const env = readAllEnv(root)
  const deployments = manifest.deployments || {}
  const keys = args.values.role ? [args.values.role] : Object.keys(deployments)
  if (!keys.length || keys.some(k => !deployments[k]?.composeId && !deployments[k]?.applicationId)) throw new Error('Not deployed yet: run `startbites deploy`' + (args.values.role ? ` --role ${args.values.role}` : ''))

  const out = []
  for (const key of keys) {
    const dep = deployments[key]
    const role = key === 'main' ? null : key
    const creds = credentials({ args, env, key, saved: dep })
    const api = dokployClient(creds.url, creds.apiKey)
    const overrides = deploymentEnv({
      env, role, roleOverrides: dep.roleOverrides || {}, appDomain: manifest.domains?.app, filesDomain: manifest.domains?.files,
      address: role ? manifest.cluster?.servers?.[role]?.address : '', dashboard: Boolean(dep.domains?.dashboard)
    })
    if (dep.applicationId) {
      delete overrides.COMPOSE_PROFILES
      await api.post('application.saveEnvironment', { applicationId: dep.applicationId, env: productionEnv(env, overrides), buildArgs: '', buildSecrets: '', createEnvFile: true })
    } else await api.post('compose.update', { composeId: dep.composeId, env: productionEnv(env, overrides) })
    log(green('✓') + ` ${key}: environment pushed`)
    out.push({ api, composeId: dep.composeId, applicationId: dep.applicationId, key })
  }
  return out
}

/** Start a deploy and follow it until Dokploy reports done or error. */
export async function deployAndWait({ api, composeId, applicationId, log = console.log, timeoutMs = 15 * 60_000, pollMs = Number(process.env.STARTBITES_POLL_MS) || 4000 }) {
  const kind = applicationId ? 'application' : 'compose'
  const id = applicationId || composeId
  await api.post(`${kind}.deploy`, { [`${kind}Id`]: id, title: 'StartBites deploy' })
  log(dim('Deploying (first builds take a few minutes)…'))
  const started = Date.now()
  let last = ''
  while (Date.now() - started < timeoutMs) {
    await new Promise(r => setTimeout(r, pollMs))
    const status = (await api.get(`${kind}.one`, { [`${kind}Id`]: id }))?.[`${kind}Status`]
    if (status !== last) { log(dim(`  status: ${status}`)); last = status }
    if (status === 'done') return true
    if (status === 'error') throw new Error('Dokploy reports the deploy failed: open the deployment logs in Dokploy')
  }
  throw new Error('Timed out waiting for the deploy; check Dokploy')
}

export { COMPONENTS }
