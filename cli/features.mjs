// The feature registry: one entry per switchable capability. `detect` reads the
// project's .env (the single source of truth, so a duplicated repo is detected
// the same as a CLI-made one); `enable`/`disable` return the env changes to write.
// The app decides the same things from the same variables (server/utils/features.ts).

import { existsSync } from 'node:fs'
import { join } from 'node:path'
import { normalizeUrl, secret, slugify } from './lib.mjs'
import { setupHelpbites } from './helpbites.mjs'
import { clusterFeature } from './cluster.mjs'
import { execFileSync } from 'node:child_process'
import { readFileSync } from 'node:fs'

export const profilesOf = env => String(env.COMPOSE_PROFILES || '').split(',').map(s => s.trim()).filter(Boolean)
const profiles = (env, name, on) => ({ COMPOSE_PROFILES: [...new Set(on ? [...profilesOf(env), name] : profilesOf(env).filter(p => p !== name))].join(',') })
const missing = (env, keys) => keys.filter(k => !env[k])
const state = (miss, ok) => miss.length ? { state: 'partial', note: `missing ${miss.join(', ')}` } : { state: 'on', note: ok }

export const FEATURES = [
  {
    id: 'parse', label: 'Parse + MongoDB + Redis', core: true, fullOnly: true,
    detect: env => /^(|change-me.*)$/.test(env.PARSE_MASTER_KEY || '')
      ? { state: 'partial', note: 'PARSE_MASTER_KEY is empty or still the placeholder' }
      : { state: 'on', note: `app id ${env.PARSE_ID}` }
  },
  {
    id: 'pwa', label: 'PWA', core: true, lite: true,
    detect: (_env, root) => existsSync(join(root, 'public/pwa-512.png')) ? { state: 'on', note: 'manifest + service worker (replace public/pwa-*.png with your icons)' } : { state: 'partial', note: 'icons missing: bun run icons' }
  },
  {
    // One shared login for the whole app (HTTP Basic). The only add-on a lite project offers.
    id: 'basicauth', label: 'Shared login (APP_USER / APP_PASS)', lite: true,
    detect: env => env.APP_USER && env.APP_PASS ? { state: 'on', note: `user ${env.APP_USER}` } : env.APP_USER || env.APP_PASS ? { state: 'partial', note: 'set both APP_USER and APP_PASS' } : { state: 'off' },
    async enable({ p, env }) {
      const user = await p.ask('Username', env.APP_USER || 'admin', { key: 'APP_USER' })
      const pass = env.APP_PASS || await p.ask('Password (blank = generate)', '', { key: 'APP_PASS' }) || secret(18)
      console.log(`  Everything in the app now asks for: ${user} / ${pass}`)
      return { APP_USER: user, APP_PASS: pass }
    },
    disable: () => ({ APP_USER: '', APP_PASS: '' })
  },
  {
    // App-only projects have no bundled Parse: accounts mean pointing the app at one you already run.
    id: 'accounts', label: 'Accounts (an existing Parse Server)', appOnly: true,
    detect: env => env.PARSE_URL && env.PARSE_ID ? state(missing(env, ['PARSE_MASTER_KEY']), env.PARSE_URL) : { state: 'off' },
    async enable({ p, env }) {
      return {
        PARSE_URL: normalizeUrl(await p.ask('Parse Server URL (ends in /parse)', env.PARSE_URL, { key: 'PARSE_URL' })),
        PARSE_ID: await p.ask('Parse application id', env.PARSE_ID, { key: 'PARSE_ID' }),
        PARSE_MASTER_KEY: await p.ask('Parse master key', env.PARSE_MASTER_KEY, { key: 'PARSE_MASTER_KEY' })
      }
    },
    disable: () => ({ PARSE_URL: '', PARSE_ID: '', PARSE_MASTER_KEY: '' })
  },
  {
    id: 'cache', label: 'Cache layer',
    detect: env => ['memory', 'redis'].includes(env.CACHE_DRIVER) ? { state: 'on', note: `${env.CACHE_DRIVER} driver` } : { state: 'off' },
    async enable({ p, env, appOnly }) {
      const driver = await p.choose('Cache driver', [{ value: 'redis', label: `redis (shared across replicas, recommended${appOnly ? '; needs a Redis you run' : ''})` }, { value: 'memory', label: 'memory (one process only)' }], appOnly ? 'memory' : 'redis', { key: 'CACHE_DRIVER' })
      if (driver === 'redis' && appOnly) return { CACHE_DRIVER: driver, REDIS_URL: await p.ask('Redis URL', env.REDIS_URL || 'redis://localhost:6379', { key: 'REDIS_URL' }) }
      return { CACHE_DRIVER: driver }
    },
    disable: () => ({ CACHE_DRIVER: 'none' })
  },
  {
    id: 'storage', label: 'File storage (S3 / RustFS)', fullOnly: true,
    detect(env) {
      if (env.PARSE_FILES !== 's3') return { state: 'off', note: 'Parse files go to MongoDB GridFS' }
      const bundled = profilesOf(env).includes('rustfs')
      return state(missing(env, ['S3_BUCKET', 'S3_ACCESS_KEY', 'S3_SECRET_KEY', 'S3_PUBLIC_URL']), bundled ? 'bundled RustFS' : 'external S3')
    },
    async enable({ p, env }) {
      const mode = await p.choose('Where should Parse store files?', [
        { value: 'rustfs', label: 'Bundled RustFS (a self-hosted S3 service in this compose file)' },
        { value: 'external', label: 'An existing S3 bucket (AWS, R2, Backblaze, MinIO…)' }
      ], 'rustfs', { key: 'STORAGE_MODE' })
      const bucket = await p.ask('Bucket name', env.S3_BUCKET || 'files', { key: 'S3_BUCKET' })
      if (mode === 'rustfs') {
        return {
          PARSE_FILES: 's3', S3_BUCKET: bucket, S3_REGION: 'us-east-1',
          S3_ACCESS_KEY: env.S3_ACCESS_KEY || `rustfs${secret(6).replace(/[^a-z0-9]/gi, '')}`, S3_SECRET_KEY: env.S3_SECRET_KEY || secret(24),
          S3_ENDPOINT_URL: 'http://sb-rustfs:9000',
          // Dev address; `deploy` replaces it with https://<files domain>/<bucket>.
          S3_PUBLIC_URL: `http://localhost:9000/${bucket}`,
          ...profiles(env, 'rustfs', true)
        }
      }
      return {
        PARSE_FILES: 's3', S3_BUCKET: bucket,
        S3_REGION: await p.ask('Region', env.S3_REGION || 'us-east-1', { key: 'S3_REGION' }),
        S3_ACCESS_KEY: await p.ask('Access key', env.S3_ACCESS_KEY, { key: 'S3_ACCESS_KEY' }),
        S3_SECRET_KEY: await p.ask('Secret key', env.S3_SECRET_KEY, { key: 'S3_SECRET_KEY' }),
        S3_ENDPOINT_URL: await p.ask('Endpoint URL (blank for AWS S3)', '', { key: 'S3_ENDPOINT_URL' }),
        S3_PUBLIC_URL: await p.ask('Public base URL files are served from', '', { key: 'S3_PUBLIC_URL' }),
        ...profiles(env, 'rustfs', false)
      }
    },
    disable: env => ({ PARSE_FILES: '', ...profiles(env, 'rustfs', false) })
  },
  {
    id: 'meilisearch', label: 'Meilisearch',
    detect(env) {
      const url = env.MEILI_INTERNAL_URL || env.MEILI_URL
      if (!url) return { state: 'off' }
      return state(missing(env, ['MEILI_MASTER_KEY']), env.MEILI_INTERNAL_URL ? 'bundled instance' : `external ${env.MEILI_URL}`)
    },
    async enable({ p, env, appOnly }) {
      const mode = appOnly ? 'external' : await p.choose('Meilisearch', [{ value: 'bundled', label: 'Run one in this compose file' }, { value: 'external', label: 'Use an existing instance' }], 'bundled', { key: 'MEILI_MODE' })
      if (mode === 'bundled') return { MEILI_URL: 'http://localhost:7700', MEILI_INTERNAL_URL: 'http://sb-meili:7700', MEILI_MASTER_KEY: env.MEILI_MASTER_KEY || secret(24), ...profiles(env, 'meili', true) }
      return { MEILI_URL: normalizeUrl(await p.ask('Meilisearch URL', env.MEILI_URL, { key: 'MEILI_URL' })), MEILI_INTERNAL_URL: '', MEILI_MASTER_KEY: await p.ask('Master or admin API key', env.MEILI_MASTER_KEY, { key: 'MEILI_MASTER_KEY' }), ...profiles(env, 'meili', false) }
    },
    disable: env => ({ MEILI_URL: '', MEILI_INTERNAL_URL: '', ...profiles(env, 'meili', false) })
  },
  {
    id: 'dashboard', label: 'Parse admin dashboard', fullOnly: true,
    detect: env => env.PARSE_DASHBOARD_PASSWORD ? { state: 'on', note: `login ${env.PARSE_DASHBOARD_USER || 'admin'}` } : { state: 'off' },
    async enable({ p, env }) {
      const user = await p.ask('Dashboard username', env.PARSE_DASHBOARD_USER || 'admin', { key: 'PARSE_DASHBOARD_USER' })
      const password = env.PARSE_DASHBOARD_PASSWORD || await p.ask('Dashboard password (blank = generate)', '', { key: 'PARSE_DASHBOARD_PASSWORD' }) || secret(18)
      console.log(`  Dashboard login: ${user} / ${password}`)
      console.log('  Its pages call Parse from your browser: reach Parse over a VPN or local port, never a public domain (docs/CLUSTER.md).')
      return { PARSE_DASHBOARD_USER: user, PARSE_DASHBOARD_PASSWORD: password, ...profiles(env, 'dashboard', true) }
    },
    disable: env => ({ PARSE_DASHBOARD_PASSWORD: '', ...profiles(env, 'dashboard', false) })
  },
  {
    id: 'semantic', label: 'Semantic (hybrid) search',
    detect(env) {
      if (!env.EMBEDDING_PROVIDER) return { state: 'off' }
      const miss = missing(env, env.EMBEDDING_PROVIDER === 'openai' ? ['EMBEDDING_API_KEY'] : [])
      if (!env.MEILI_URL && !env.MEILI_INTERNAL_URL) return { state: 'partial', note: 'needs Meilisearch: startbites add meilisearch' }
      return state(miss, `${env.EMBEDDING_PROVIDER}${env.EMBEDDING_MODEL ? `, ${env.EMBEDDING_MODEL}` : ''}${env.SEARCH_ADMIN_TOKEN ? ', dev push on' : ''}`)
    },
    async enable({ p, env, root, args }) {
      const mode = await p.choose('Where do embeddings come from?', [
        { value: 'local', label: 'A local model run by the app (free, private; a small CPU model by default)' },
        { value: 'openai', label: 'An OpenAI-compatible API (OpenAI, LiteLLM, or your dev machine\'s /api/embeddings)' }
      ], 'local', { key: 'EMBEDDING_PROVIDER' })
      let updates
      if (mode === 'local') {
        updates = { EMBEDDING_PROVIDER: 'local', EMBEDDING_MODEL: await p.ask('Model (transformers.js, Hugging Face id)', env.EMBEDDING_MODEL || 'Xenova/all-MiniLM-L6-v2', { key: 'EMBEDDING_MODEL' }), EMBEDDINGS_LOCAL: '1' }
        const has = /huggingface\/transformers/.test(readFileSync(join(root, 'package.json'), 'utf8'))
        if (!has && !args.flags.has('no-install')) {
          console.log('  Installing @huggingface/transformers (dev) so scripts and `bun run dev` can run the model…')
          try { execFileSync('bun', ['add', '-d', '@huggingface/transformers'], { cwd: root, stdio: 'inherit' }) } catch { console.log('  Install failed: run `bun add -d @huggingface/transformers` yourself.') }
        }
      } else {
        updates = {
          EMBEDDING_PROVIDER: 'openai',
          EMBEDDING_BASE_URL: await p.ask('API base URL', env.EMBEDDING_BASE_URL || 'https://api.openai.com/v1', { key: 'EMBEDDING_BASE_URL' }),
          EMBEDDING_API_KEY: await p.ask('API key', env.EMBEDDING_API_KEY, { key: 'EMBEDDING_API_KEY' }),
          EMBEDDING_MODEL: await p.ask('Model', env.EMBEDDING_MODEL || 'text-embedding-3-small', { key: 'EMBEDDING_MODEL' })
        }
      }
      if (await p.confirm('Embed documents on a dev machine and push them to production? (fast bulk indexing)', false, { key: 'SEARCH_PUSH' })) {
        updates.SEARCH_ADMIN_TOKEN = env.SEARCH_ADMIN_TOKEN || secret(24)
        console.log('  On your dev machine (same EMBEDDING_MODEL, EMBEDDING_PROVIDER=local):')
        console.log('    bun scripts/search-push.mjs --from https://<your app> --token $SEARCH_ADMIN_TOKEN')
      }
      if (await p.confirm('Let this app serve embeddings too (POST /api/embeddings, OpenAI-compatible)?', false, { key: 'EMBEDDINGS_SERVER' })) updates.EMBEDDINGS_SERVER_KEY = env.EMBEDDINGS_SERVER_KEY || secret(24)
      return updates
    },
    disable: () => ({ EMBEDDING_PROVIDER: '', EMBEDDINGS_LOCAL: '0', SEARCH_ADMIN_TOKEN: '', EMBEDDINGS_SERVER_KEY: '' })
  },
  {
    // Unofficial: pytr in a sidecar reads a user's Trade Republic portfolio (never orders or payouts).
    id: 'traderepublic', label: 'Trade Republic portfolio (unofficial, pytr sidecar)', fullOnly: true,
    detect(env) {
      if (!profilesOf(env).includes('traderepublic') && !env.TR_SIDECAR_URL) return { state: 'off' }
      return state(missing(env, ['TR_SIDECAR_URL', 'TR_SIDECAR_SECRET']), env.TR_SIDECAR_URL)
    },
    async enable({ env }) {
      console.log('  Trade Republic has no public API: this uses pytr, an unofficial client. Users log in with their phone, PIN and the TR app.')
      return { TR_SIDECAR_URL: 'http://sb-traderepublic:8080', TR_SIDECAR_SECRET: env.TR_SIDECAR_SECRET || secret(32), ...profiles(env, 'traderepublic', true) }
    },
    disable: env => ({ TR_SIDECAR_URL: '', ...profiles(env, 'traderepublic', false) })
  },
  {
    id: 'litellm', label: 'LiteLLM connector + SSE endpoint',
    detect: env => env.LITELLM_API_BASE_URL ? state(missing(env, ['LITELLM_DEFAULT_MODEL']), env.LITELLM_API_BASE_URL) : { state: 'off' },
    async enable({ p, env, appOnly, features }) {
      const updates = {
        LITELLM_API_BASE_URL: normalizeUrl(await p.ask('LiteLLM base URL (OpenAI-compatible, ends in /v1)', env.LITELLM_API_BASE_URL, { key: 'LITELLM_API_BASE_URL' })),
        LITELLM_API_KEY: await p.ask('LiteLLM API key', env.LITELLM_API_KEY, { key: 'LITELLM_API_KEY' }),
        LITELLM_DEFAULT_MODEL: await p.ask('Default model', env.LITELLM_DEFAULT_MODEL || 'gpt-4o-mini', { key: 'LITELLM_DEFAULT_MODEL' })
      }
      // Without accounts there is no one to sign in: the endpoint is open (rate limited per IP).
      if (appOnly && !features.accounts) {
        updates.LLM_PUBLIC = 'true'
        console.log('  No accounts in this project, so /api/llm/chat is open to anyone who reaches the app. Lock it with `startbites add basicauth`.')
      }
      return updates
    },
    disable: () => ({ LITELLM_API_BASE_URL: '' })
  },
  {
    id: 'helpbites', label: 'HelpBites support',
    detect: env => env.HELPBITES_URL ? state(missing(env, ['HELPBITES_PROJECT_KEY', 'HELPBITES_PROJECT_SECRET']), env.HELPBITES_URL) : { state: 'off' },
    async enable({ p, env, args, appName, appUrls }) {
      const url = normalizeUrl(await p.ask('HelpBites URL', env.HELPBITES_URL, { key: 'HELPBITES_URL' }))
      // The admin key never touches disk: flag, env var, or prompt.
      const adminKey = args.values['admin-key'] || process.env.HELPBITES_ADMIN_KEY || await p.ask('HelpBites admin API key (ak_…, blank to enter project keys by hand)', '', { key: 'HELPBITES_ADMIN_KEY' })
      let result
      if (adminKey) {
        result = await setupHelpbites({ url, adminKey, name: appName, siteUrl: appUrls[0], origins: appUrls })
        console.log(`  HelpBites project "${appName}" ${result.existed ? 'found and updated' : 'created'} (${result.projectKey})`)
      } else {
        result = { projectKey: await p.ask('Project public key (pk_…)', env.HELPBITES_PROJECT_KEY, { key: 'HELPBITES_PROJECT_KEY' }), secret: await p.ask('Project secret (sk_…)', env.HELPBITES_PROJECT_SECRET, { key: 'HELPBITES_PROJECT_SECRET' }) }
      }
      return { HELPBITES_URL: url, HELPBITES_PROJECT_KEY: result.projectKey, HELPBITES_PROJECT_SECRET: result.secret, HELPBITES_ADMIN_EMAILS: env.HELPBITES_ADMIN_EMAILS || await p.ask('Your email (marks you as a HelpBites admin)', '', { key: 'HELPBITES_ADMIN_EMAILS' }) }
    },
    disable: () => ({ HELPBITES_URL: '' })
  },
  {
    id: 'plausible', label: 'Plausible analytics',
    detect: env => env.PLAUSIBLE_DOMAIN ? { state: 'on', note: env.PLAUSIBLE_DOMAIN } : { state: 'off' },
    async enable({ p, env, appUrls }) {
      const host = await p.ask('Plausible host (blank = plausible.io)', '', { key: 'PLAUSIBLE_HOST' })
      return {
        PLAUSIBLE_DOMAIN: await p.ask('Site domain registered in Plausible', env.PLAUSIBLE_DOMAIN || new URL(appUrls.at(-1)).hostname, { key: 'PLAUSIBLE_DOMAIN' }),
        PLAUSIBLE_SCRIPT_URL: host ? `${normalizeUrl(host)}/js/script.js` : 'https://plausible.io/js/script.js'
      }
    },
    disable: () => ({ PLAUSIBLE_DOMAIN: '' })
  },
  {
    id: 'sentry', label: 'Error tracking (Sentry / Bugsink)',
    detect: env => env.SENTRY_DSN ? { state: 'on', note: new URL(env.SENTRY_DSN).host } : { state: 'off' },
    async enable({ p, env }) {
      return {
        SENTRY_DSN: await p.ask('DSN (Sentry, Bugsink or GlitchTip project)', env.SENTRY_DSN, { key: 'SENTRY_DSN' }),
        SENTRY_DSN_PUBLIC: await p.ask('Separate DSN for the browser (blank = same)', env.SENTRY_DSN_PUBLIC, { key: 'SENTRY_DSN_PUBLIC' })
      }
    },
    disable: () => ({ SENTRY_DSN: '', SENTRY_DSN_PUBLIC: '' })
  }
]

FEATURES.push({ ...clusterFeature, fullOnly: true })

export const featureById = id => FEATURES.find(f => f.id === id)
/** Features that make sense for a project: `mode` is 'full', 'app' (Nuxt app, services you run yourself) or 'lite' (Nuxt + Nuxt UI + PWA). */
export const featuresFor = (mode = 'full') => FEATURES.filter(f => mode === 'lite' ? f.lite : mode === 'app' ? !f.fullOnly : !f.appOnly)
export const optionalFeatures = mode => featuresFor(mode).filter(f => !f.core)
export { slugify }
