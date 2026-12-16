// What a project contains: the template trimmed to the features it uses. The template
// stays the one source of truth; `lite` and `app` projects are RENDERED from it:
//   - a file owned by a unit that is not active is left out (UNITS below),
//   - `// @unit … // @end` blocks and `… // @unit` line tags in the sources (also `#` and `<!-- -->`)
//     are kept or dropped by the same rule; `@!unit` means "when not active", `@a|b` "either".
// Rendering is repeatable: `add` / `remove` render again and only touch files the user has not edited.

import { createHash } from 'node:crypto'
import { chmodSync, existsSync, mkdirSync, readdirSync, readFileSync, rmSync, rmdirSync, statSync, writeFileSync } from 'node:fs'
import { dirname, join } from 'node:path'

// files: paths (file or folder) only this unit needs. needs: units it cannot work without.
// deps / scripts: package.json entries only this unit needs.
export const UNITS = {
  // support code, never asked for by name
  http: { files: ['server/utils/httpError.ts'] },
  endpoints: { needs: ['http'], files: ['server/utils/endpoints.ts'] },
  redis: { needs: ['endpoints'], files: ['server/utils/redis.ts'], deps: ['ioredis'] },
  ratelimit: { needs: ['redis'], files: ['server/utils/rateLimit.ts'] },
  cachelib: { needs: ['redis'], files: ['server/utils/cache.ts'] },
  sse: { files: ['server/utils/sse.ts'] },
  // the /api/features endpoint, its helper and the startup log line: only worth having once some feature is on
  features: { files: ['server/utils/features.ts', 'server/api/features.get.ts', 'server/plugins/boot.ts'] },
  // features (the same ids as cli/features.mjs)
  basicauth: { files: ['server/middleware/basicAuth.ts'] },
  accounts: {
    needs: ['http', 'endpoints', 'cachelib', 'ratelimit'],
    files: ['server/utils/parse.ts', 'server/utils/session.ts', 'server/api/auth', 'app/composables/useAuth.ts', 'app/middleware/auth.ts', 'app/plugins/auth.ts', 'app/pages/login.vue', 'app/pages/signup.vue', 'app/pages/account.vue', 'app/pages/setup.vue', 'server/utils/settings.ts', 'server/middleware/settings.ts', 'scripts/create-user.mjs'],
    scripts: ['create-user']
  },
  cache: { needs: ['cachelib'], files: ['server/api/examples'] },
  meilisearch: {
    needs: ['accounts', 'http', 'endpoints', 'redis', 'ratelimit'],
    files: ['server/utils/meili.ts', 'server/utils/searchIndexes.ts', 'server/utils/embeddings.ts', 'server/api/search', 'docs/SEARCH.md', 'scripts/_args.mjs', 'scripts/reindex.mjs', 'scripts/search-setup.mjs'],
    scripts: ['search:setup', 'reindex']
  },
  semantic: { needs: ['meilisearch', 'ratelimit'], files: ['server/utils/tokenAuth.ts', 'server/api/embeddings.post.ts', 'server/api/admin', 'scripts/search-push.mjs'], scripts: ['search:push'] },
  litellm: { needs: ['ratelimit', 'sse'], files: ['server/utils/litellm.ts', 'server/api/llm', 'app/pages/chat.vue', 'app/composables/useLlmStream.ts'] },
  helpbites: { needs: ['accounts', 'cachelib', 'ratelimit'], files: ['server/utils/helpbites.ts', 'server/api/helpbites', 'app/composables/useHelpBites.ts', 'app/plugins/helpbites.client.ts'] },
  plausible: { files: ['app/plugins/plausible.ts', 'app/composables/useTrack.ts'] },
  sentry: { files: ['app/plugins/sentry.client.ts', 'server/plugins/sentry.ts'], deps: ['@sentry/bun', '@sentry/vue'] },
  // the bundled stack and the template's own tooling: only the full project has them
  full: {
    files: ['server/utils/cluster.ts', 'cluster', 'parse', 'docker-compose.yml', 'docker-compose.dev.yml', 'docker-compose.hub.yml', 'docs/CLUSTER.md', 'cli', 'tests', 'README.md', 'scripts/cluster-status.mjs', 'scripts/gen-icons.mjs', 'scripts/install-cli.mjs'],
    scripts: ['startbites', 'cli:install', 'cli:uninstall', 'icons', 'test', 'cluster:status'],
    deps: ['gpt-tokenizer'] // tests/chat-tokens.test.ts counts tokens with it
  }
}

const SUPPORT = new Set(['http', 'endpoints', 'redis', 'ratelimit', 'cachelib', 'sse', 'features', 'full'])
/** Units that stand for something the user chooses. */
export const FEATURE_UNITS = Object.keys(UNITS).filter(u => !SUPPORT.has(u))
for (const u of FEATURE_UNITS) if (u !== 'basicauth') (UNITS[u].needs ||= []).push('features')
// `@any`: at least one of these is on, so the "what is enabled" card has something to show.
const BADGED = ['accounts', 'cachelib', 'meilisearch', 'litellm', 'helpbites', 'plausible', 'sentry']

/**
 * Every unit a project needs: the chosen features plus what they depend on. A `full` project
 * with no feature list has everything; given one (after `prune`) it has the bundled stack plus those.
 */
export function activeUnits(mode, features) {
  if (mode === 'full' && !features) return new Set(Object.keys(UNITS))
  const set = new Set()
  const add = (u) => {
    if (!UNITS[u]) throw new Error(`Unknown feature "${u}"`)
    if (set.has(u)) return
    set.add(u)
    UNITS[u].needs?.forEach(add)
  }
  if (mode === 'full') add('full')
  ;(features || []).forEach(add)
  return set
}

/** The chosen features with the ones they pull in, in dependency order (what `add` has to configure). */
export const withNeeds = (mode, features) => [...activeUnits(mode, features)].filter(u => FEATURE_UNITS.includes(u))

// ---- markers ------------------------------------------------------------------

const EXPR = String.raw`(?:end|!?\w+(?:\|!?\w+)*)`
const LINE = new RegExp(String.raw`^\s*(?:\/\/|#|<!--)\s*@(${EXPR})\s*(?:-->)?\s*$`)
const SUFFIX = new RegExp(String.raw`\s*(?:\/\/|#|<!--)\s*@(!?\w+(?:\|!?\w+)*)\s*(?:-->)?\s*$`)
const on = (expr, tags) => expr.split('|').some(t => (t[0] === '!' ? !tags.has(t.slice(1)) : tags.has(t)))
const PROCESSED = /^(app|server)\/.*\.(ts|vue|js|mjs)$|^(nuxt\.config\.ts|Dockerfile|\.env\.example)$/

/** Keep or drop the marked parts of one source file; marker lines never reach the output. */
export function applyMarkers(text, tags, file = '') {
  const stack = []
  const out = []
  for (const line of text.split('\n')) {
    const block = LINE.exec(line)
    if (block) {
      if (block[1] === 'end') { if (!stack.length) throw new Error(`${file}: @end without a block`); stack.pop() } else stack.push(on(block[1], tags))
      continue
    }
    if (stack.includes(false)) continue
    const tag = SUFFIX.exec(line)
    if (tag && line.slice(0, tag.index).trim()) { if (on(tag[1], tags)) out.push(line.slice(0, tag.index)); continue }
    out.push(line)
  }
  if (stack.length) throw new Error(`${file}: a block is never closed with @end`)
  return out.join('\n')
}

// ---- rendering ----------------------------------------------------------------

const SKIP_ANYWHERE = new Set(['node_modules', '.git', '.nuxt', '.output', '.data', 'dist', '.claude', '.DS_Store'])
const hash = data => createHash('sha1').update(data).digest('hex')

function* walk(root, dir = '') {
  for (const name of readdirSync(join(root, dir))) {
    if (SKIP_ANYWHERE.has(name)) continue
    const rel = dir ? `${dir}/${name}` : name
    if (statSync(join(root, rel)).isDirectory()) yield* walk(root, rel)
    else yield rel
  }
}

const ownedBy = path => Object.entries(UNITS).filter(([, u]) => u.files?.some(f => path === f || path.startsWith(`${f}/`))).map(([id]) => id)

/** package.json with the dependencies and scripts of inactive units removed. */
export function pkgFor(pkg, units) {
  const out = structuredClone(pkg)
  for (const [id, u] of Object.entries(UNITS)) {
    if (units.has(id)) continue
    for (const d of u.deps || []) { delete out.dependencies?.[d]; delete out.devDependencies?.[d] }
    for (const s of u.scripts || []) delete out.scripts?.[s]
  }
  return out
}

/**
 * The files of a project, from the template at `source`: Map(path -> { data, mode }).
 * `full` is the whole template (markers removed); `lite` and `app` keep only what the features need.
 */
export function renderTree(source, { mode, features }) {
  const units = activeUnits(mode, features)
  const tags = new Set([...units, mode])
  if (BADGED.some(u => units.has(u))) tags.add('any')
  const files = new Map()
  const keep = []
  for (const path of walk(source)) {
    if (['.env', '.env.cluster', 'startbites.json'].includes(path) || (mode !== 'full' && path === 'bun.lock')) continue
    if (ownedBy(path).some(u => !units.has(u))) continue
    keep.push(path)
  }
  // a Dockerfile step bundles scripts/*.mjs, so it only exists when some script does
  if (keep.some(p => /^scripts\/[^_][^/]*\.mjs$/.test(p))) tags.add('scripts')
  for (const path of keep) {
    const raw = readFileSync(join(source, path))
    const mod = statSync(join(source, path)).mode & 0o777
    let data = raw.includes(0) ? raw : raw.toString('utf8')
    if (typeof data === 'string' && PROCESSED.test(path)) data = applyMarkers(data, tags, path)
    if (path === '.env.example') data = data.replace(/\n{3,}/g, '\n\n').replace(/\n*$/, '\n') // the sections that were dropped leave gaps
    if (path === 'package.json' && mode !== 'full') data = JSON.stringify(pkgFor(JSON.parse(data), units), null, 2) + '\n'
    files.set(path, { data, mode: mod })
  }
  return files
}

// ---- writing ------------------------------------------------------------------

function put(root, path, { data, mode }) {
  const file = join(root, path)
  mkdirSync(dirname(file), { recursive: true })
  writeFileSync(file, data)
  chmodSync(file, mode)
}

function pruneEmptyDirs(root, path) {
  for (let dir = dirname(path); dir && dir !== '.'; dir = dirname(dir)) {
    try { rmdirSync(join(root, dir)) } catch { return }
  }
}

/** Write a whole rendered project into an empty folder; returns what a later `reconcile` needs to know. */
export function writeTree(root, files) {
  for (const [path, f] of files) put(root, path, f)
  return hashTree(files)
}

/** path -> hash of every text file of a render (package.json excluded: it is merged, not replaced). */
export function hashTree(files) {
  const hashes = {}
  for (const [path, f] of files) if (typeof f.data === 'string' && path !== 'package.json') hashes[path] = hash(f.data)
  return hashes
}

/** Dependencies and scripts of units that are now on or off, in a package.json the user may have edited. */
function syncPackage(root, templatePkg, units) {
  const file = join(root, 'package.json')
  const pkg = JSON.parse(readFileSync(file, 'utf8'))
  const want = pkgFor(templatePkg, units)
  for (const [id, u] of Object.entries(UNITS)) {
    for (const d of u.deps || []) for (const k of ['dependencies', 'devDependencies']) {
      const v = want[k]?.[d]
      if (units.has(id) && v) (pkg[k] ||= {})[d] = v
      else if (pkg[k]) delete pkg[k][d]
    }
    for (const s of u.scripts || []) {
      if (units.has(id) && want.scripts?.[s]) (pkg.scripts ||= {})[s] = want.scripts[s]
      else if (pkg.scripts) delete pkg.scripts[s]
    }
  }
  writeFileSync(file, JSON.stringify(pkg, null, 2) + '\n')
}

/**
 * Bring an existing project in line with `files` (a fresh render): add what is missing, update
 * and remove what is still exactly as it was last rendered, and leave anything the user edited
 * alone. `previous` is the path -> hash map from the last render. Returns the new hashes plus
 * `skipped` (edited files that would have changed) and `kept` (edited files that would have gone).
 */
export function reconcile(root, files, previous, { templatePkg, units }) {
  const hashes = {}
  const skipped = []
  const kept = []
  for (const [path, f] of files) {
    const file = join(root, path)
    if (path === 'package.json') { if (existsSync(file)) syncPackage(root, templatePkg, units); else put(root, path, f); continue }
    const text = typeof f.data === 'string'
    if (!existsSync(file)) { put(root, path, f); if (text) hashes[path] = hash(f.data); continue }
    if (!text) continue // images and the like: the user's from the first copy on
    const current = hash(readFileSync(file))
    if (current === hash(f.data)) hashes[path] = current
    else if (current === previous[path]) { put(root, path, f); hashes[path] = hash(f.data) }
    else { skipped.push(path); if (previous[path]) hashes[path] = previous[path] }
  }
  for (const [path, old] of Object.entries(previous)) {
    if (files.has(path)) continue
    const file = join(root, path)
    if (!existsSync(file)) continue
    if (hash(readFileSync(file)) === old) { rmSync(file); pruneEmptyDirs(root, path) } else kept.push(path)
  }
  return { hashes, skipped, kept }
}
