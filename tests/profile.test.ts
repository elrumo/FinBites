import { afterAll, describe, expect, test } from 'bun:test'
import { existsSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { UNITS, FEATURE_UNITS, applyMarkers, renderTree, withNeeds } from '../cli/profile.mjs'
import { readEnv } from '../cli/lib.mjs'

const ROOT = join(import.meta.dir, '..')
const SKIP = new Set(['node_modules', '.git', '.nuxt', '.output', '.data', 'dist', '.claude', '.DS_Store'])
const walk = (dir: string, rel = ''): string[] => readdirSync(join(dir, rel)).filter(n => !SKIP.has(n)).flatMap(n => statSync(join(dir, rel, n)).isDirectory() ? walk(dir, `${rel}${n}/`) : [`${rel}${n}`])

describe('markers', () => {
  const tags = new Set(['a'])
  test('blocks and line tags keep or drop, in // # and <!-- --> styles, and negation and either-or work', () => {
    const src = ['x', '// @a', 'in-a', '// @end', '# @b', 'in-b', '# @end', 'both, // @a|b', 'none, // @b', '<!-- @!b -->', 'not-b', '<!-- @end -->', 'y'].join('\n')
    expect(applyMarkers(src, tags)).toBe(['x', 'in-a', 'both,', 'not-b', 'y'].join('\n'))
  })
  test('unbalanced markers are an error naming the file', () => {
    expect(() => applyMarkers('// @a\nx', tags, 'f.ts')).toThrow('f.ts')
    expect(() => applyMarkers('// @end', tags, 'f.ts')).toThrow('f.ts')
  })
})

describe('the template is fully classified', () => {
  // Everything that is neither owned by a unit nor listed here would silently ship in every lite project.
  const CORE = new Set([
    '.dockerignore', '.env.example', '.gitignore', 'Dockerfile', 'nuxt.config.ts', 'package.json', 'tsconfig.json', 'bun.lock', 'startbites.json',
    'app/app.vue', 'app/assets/css/main.css', 'app/layouts/default.vue', 'app/pages/index.vue',
    'public/favicon.svg', 'public/pwa-192.png', 'public/pwa-512.png', 'public/robots.txt',
    'server/api/health.get.ts', 'server/middleware/securityHeaders.ts', 'server/tsconfig.json'
  ])
  test('every file is core or owned by exactly one unit', () => {
    const owners = (path: string) => Object.entries(UNITS).filter(([, u]: any) => u.files?.some((f: string) => path === f || path.startsWith(`${f}/`))).map(([id]) => id)
    const bad = walk(ROOT).filter(f => !f.startsWith('.env') || f === '.env.example').filter(f => owners(f).length !== (CORE.has(f) ? 0 : 1))
    expect(bad).toEqual([])
  })
})

describe('the template itself stays valid', () => {
  // Markers are comments, so the raw template must run as it is (it is also used by simply duplicating the repo):
  // alternatives (`@x` / `@!x`) must not declare the same name twice.
  test('every server and app script parses', () => {
    const t = new Bun.Transpiler({ loader: 'ts' })
    for (const f of walk(ROOT).filter(f => /^(server|app)\/.*\.ts$/.test(f))) expect(() => t.transformSync(readFileSync(join(ROOT, f), 'utf8'))).not.toThrow()
  })
})

describe('rendered projects are self-contained', () => {
  const strip = (f: string, t: string) => t.replace(/<!--[\s\S]*?-->/g, '').replace(/\/\*[\s\S]*?\*\//g, '').replace(/^\s*\/\/.*$/gm, '').replace(/\s\/\/ .*$/gm, '')
  // names that server code and app code get through Nuxt/Nitro auto-imports, and where they are defined
  const defs = (dir: string) => {
    const out = new Map<string, string>()
    for (const f of walk(ROOT).filter(f => f.startsWith(dir) && f.endsWith('.ts'))) {
      for (const m of readFileSync(join(ROOT, f), 'utf8').matchAll(/^export (?:async )?(function|const|class) (\w+)/gm)) out.set(m[2]!, f)
    }
    return out
  }
  const server = defs('server/utils/')
  const app = defs('app/composables/')

  const sets: Record<string, string[]> = { lite: [], 'lite+basicauth': ['basicauth'], all: FEATURE_UNITS }
  for (const f of FEATURE_UNITS) sets[f] = [f]

  for (const [name, features] of Object.entries(sets)) {
    test(`app: ${name}`, () => {
      const files = renderTree(ROOT, { mode: name.startsWith('lite') ? 'lite' : 'app', features })
      const problems: string[] = []
      for (const [path, f] of files) {
        if (typeof f.data !== 'string') continue
        if (/^\s*(\/\/|#|<!--)\s*@\w/m.test(f.data) && !path.startsWith('docs/')) problems.push(`${path}: leftover marker`)
        if (!/^(server|app)\/.*\.(ts|vue)$/.test(path)) continue
        const code = strip(path, f.data)
        for (const [defs, scope] of [[server, 'server/'], [app, 'app/']] as const) {
          if (!path.startsWith(scope)) continue
          for (const [id, definedIn] of defs) {
            if (definedIn === path || files.has(definedIn)) continue
            if (new RegExp(`\\b${id}\\(|\\b${id}\\.(?!value)\\w`).test(code)) problems.push(`${path} uses ${id} from ${definedIn}, which is not in the project`)
          }
        }
      }
      expect(problems).toEqual([])
    })
  }

  test('lite is only the app: no scripts, cli, extra routes or services', () => {
    const files = [...renderTree(ROOT, { mode: 'lite', features: [] }).keys()]
    expect(files.filter(f => /^(scripts|cli|tests|docs|cluster|parse)\//.test(f) || f.startsWith('docker-compose'))).toEqual([])
    expect(files.filter(f => f.startsWith('server/api/') || f.startsWith('server/utils/'))).toEqual(['server/api/health.get.ts'])
    const pkg = JSON.parse(renderTree(ROOT, { mode: 'lite', features: [] }).get('package.json')!.data as string)
    expect(Object.keys(pkg.dependencies).sort()).toEqual(['@iconify-json/lucide', '@nuxt/ui', '@vite-pwa/nuxt', 'nuxt', 'tailwindcss'])
    expect(Object.keys(pkg.scripts).sort()).toEqual(['build', 'dev', 'postinstall', 'preview'])
  })

  test('features pull in what they need and nothing more', () => {
    expect(withNeeds('app', ['cache'])).toEqual(['cache'])
    expect(withNeeds('app', ['helpbites'])).toContain('accounts')
    const files = [...renderTree(ROOT, { mode: 'app', features: ['litellm'] }).keys()]
    expect(files).toContain('server/api/llm/chat.post.ts')
    expect(files).not.toContain('server/utils/parse.ts')
    expect(files.some(f => f.startsWith('scripts/'))).toBe(false)
  })

  test('the Dockerfile only builds scripts that exist and maps only the settings in use', () => {
    const docker = (features: string[]) => renderTree(ROOT, { mode: 'app', features }).get('Dockerfile')!.data as string
    expect(docker([])).not.toContain('scripts')
    expect(docker([])).not.toContain('PLAUSIBLE')
    expect(docker(['accounts'])).toContain('bun build scripts/')
    expect(docker(['plausible'])).toContain('NUXT_PUBLIC_PLAUSIBLE_DOMAIN')
  })

  test('.env.example only lists settings the project reads', () => {
    const env = (features: string[]) => Object.keys(readEnvText(renderTree(ROOT, { mode: 'app', features }).get('.env.example')!.data as string))
    expect(env([])).toEqual(['APP_NAME', 'APP_URL'])
    expect(env(['basicauth'])).toEqual(['APP_NAME', 'APP_URL', 'APP_USER', 'APP_PASS'])
  })
})

function readEnvText(text: string) {
  const dir = mkdtempSync(join(tmpdir(), 'sb-env-'))
  writeFileSync(join(dir, '.env'), text)
  const out = readEnv(join(dir, '.env'))
  rmSync(dir, { recursive: true, force: true })
  return out
}

describe('create, add and remove on a lite project', () => {
  const dir = mkdtempSync(join(tmpdir(), 'sb-lite-'))
  const target = join(dir, 'my-app')
  const run = async (cwd: string, ...args: string[]) => {
    const proc = Bun.spawn(['bun', join(ROOT, 'cli/startbites.mjs'), ...args], { cwd, env: { ...process.env, STARTBITES_PROGRESS: join(dir, 'progress.json') }, stdout: 'pipe', stderr: 'pipe' })
    const [stdout, stderr, exitCode] = await Promise.all([new Response(proc.stdout).text(), new Response(proc.stderr).text(), proc.exited])
    return { stdout, stderr, exitCode }
  }
  afterAll(() => rmSync(dir, { recursive: true, force: true }))

  test('create --lite writes the app and nothing else', async () => {
    const res = await run(dir, 'create', target, '--lite', '--yes', '--no-git', '--no-install')
    expect(res.stderr).toBe('')
    expect(res.exitCode).toBe(0)
    expect(walk(target).filter(f => !f.startsWith('public/'))).toEqual(expect.arrayContaining(['Dockerfile', 'nuxt.config.ts', 'app/pages/index.vue', 'server/api/health.get.ts']))
    expect(existsSync(join(target, 'scripts'))).toBe(false)
    expect(existsSync(join(target, 'server/utils'))).toBe(false)
    expect(JSON.parse(readFileSync(join(target, 'package.json'), 'utf8')).name).toBe('my-app')
    const status = JSON.parse((await run(target, 'status', '--json')).stdout)
    expect(status.mode).toBe('lite')
    expect(status.features.map((f: any) => f.id)).toEqual(['pwa', 'basicauth'])
  })

  test('add basicauth adds the middleware and the login; remove takes both away', async () => {
    const add = await run(target, 'add', 'basicauth', '--yes', '--set', 'APP_USER=me', '--set', 'APP_PASS=long-enough-password')
    expect(add.exitCode).toBe(0)
    expect(existsSync(join(target, 'server/middleware/basicAuth.ts'))).toBe(true)
    expect(readEnv(join(target, '.env')).APP_PASS).toBe('long-enough-password')
    expect(readEnv(join(target, '.env.example'))).toHaveProperty('APP_USER')

    const remove = await run(target, 'remove', 'basicauth', '--yes')
    expect(remove.exitCode).toBe(0)
    expect(existsSync(join(target, 'server/middleware/basicAuth.ts'))).toBe(false)
    expect(readEnv(join(target, '.env')).APP_PASS).toBe('')
    expect(readEnv(join(target, '.env.example'))).not.toHaveProperty('APP_USER')
  })

  test('files you edited are left alone', async () => {
    writeFileSync(join(target, '.env.example'), readFileSync(join(target, '.env.example'), 'utf8') + '# mine\n')
    const add = await run(target, 'add', 'basicauth', '--yes', '--set', 'APP_USER=me', '--set', 'APP_PASS=long-enough-password')
    expect(add.exitCode).toBe(0)
    expect(add.stdout).toContain('.env.example')
    expect(readFileSync(join(target, '.env.example'), 'utf8')).toContain('# mine')
    expect(existsSync(join(target, 'server/middleware/basicAuth.ts'))).toBe(true)
  })

  test('services only the full stack has are refused', async () => {
    expect((await run(target, 'add', 'cache', '--yes')).exitCode).toBe(1)
  })
})

describe('create --app-only with several features', () => {
  const dir = mkdtempSync(join(tmpdir(), 'sb-app-'))
  const target = join(dir, 'my-app')
  const run = async (cwd: string, ...args: string[]) => {
    const proc = Bun.spawn(['bun', join(ROOT, 'cli/startbites.mjs'), ...args], { cwd, env: { ...process.env, STARTBITES_PROGRESS: join(dir, 'progress.json') }, stdout: 'pipe', stderr: 'pipe' })
    const [stdout, stderr, exitCode] = await Promise.all([new Response(proc.stdout).text(), new Response(proc.stderr).text(), proc.exited])
    return { stdout, stderr, exitCode }
  }
  afterAll(() => rmSync(dir, { recursive: true, force: true }))

  test('helpbites brings accounts; removing accounts first is refused; only what is selected exists', async () => {
    const res = await run(dir, 'create', target, '--app-only', '--yes', '--no-git', '--no-install', '--set', 'ENABLE_HELPBITES=y', '--set', 'PARSE_URL=https://p.example/parse', '--set', 'PARSE_ID=x', '--set', 'PARSE_MASTER_KEY=m', '--set', 'HELPBITES_URL=h.example', '--set', 'HELPBITES_PROJECT_KEY=pk', '--set', 'HELPBITES_PROJECT_SECRET=sk')
    expect(res.stderr).toBe('')
    expect(res.exitCode).toBe(0)
    for (const f of ['server/utils/parse.ts', 'server/api/helpbites/token.get.ts', 'app/pages/login.vue']) expect(existsSync(join(target, f))).toBe(true)
    for (const f of ['server/utils/meili.ts', 'server/api/llm', 'docker-compose.yml', 'cli', 'parse']) expect(existsSync(join(target, f))).toBe(false)
    const pkg = JSON.parse(readFileSync(join(target, 'package.json'), 'utf8'))
    expect(pkg.dependencies.ioredis).toBeTruthy()
    expect(pkg.dependencies['@sentry/bun']).toBeUndefined()
    expect((await run(target, 'remove', 'accounts', '--yes')).stderr).toContain('helpbites')
  })

  test('add litellm later brings its files and lets removal take them away', async () => {
    expect((await run(target, 'add', 'litellm', '--yes', '--set', 'LITELLM_API_BASE_URL=l.example/v1')).exitCode).toBe(0)
    expect(existsSync(join(target, 'server/api/llm/chat.post.ts'))).toBe(true)
    expect(readFileSync(join(target, 'app/layouts/default.vue'), 'utf8')).toContain('/chat')
    expect((await run(target, 'remove', 'litellm', '--yes')).exitCode).toBe(0)
    expect(existsSync(join(target, 'server/api/llm'))).toBe(false)
    expect(readFileSync(join(target, 'app/layouts/default.vue'), 'utf8')).not.toContain('/chat')
  })
})

describe('prune on a full project', () => {
  const dir = mkdtempSync(join(tmpdir(), 'sb-full-'))
  const target = join(dir, 'my-app')
  const run = async (cwd: string, ...args: string[]) => {
    const proc = Bun.spawn(['bun', join(ROOT, 'cli/startbites.mjs'), ...args], { cwd, env: { ...process.env, STARTBITES_PROGRESS: join(dir, 'progress.json') }, stdout: 'pipe', stderr: 'pipe' })
    const [stdout, stderr, exitCode] = await Promise.all([new Response(proc.stdout).text(), new Response(proc.stderr).text(), proc.exited])
    return { stdout, stderr, exitCode }
  }
  afterAll(() => rmSync(dir, { recursive: true, force: true }))

  test('a fresh full project has everything; prune removes the unused features and keeps the stack', async () => {
    const created = await run(dir, 'create', target, '--yes', '--no-git', '--no-install', '--set', 'ENABLE_LITELLM=y', '--set', 'LITELLM_API_BASE_URL=l.example/v1')
    expect(created.exitCode).toBe(0)
    for (const f of ['server/api/helpbites/token.get.ts', 'server/utils/meili.ts', 'docker-compose.yml', 'cli/startbites.mjs']) expect(existsSync(join(target, f))).toBe(true)
    expect(readFileSync(join(target, 'server/utils/features.ts'), 'utf8')).not.toContain('@')

    const dry = await run(target, 'prune', '--dry-run')
    expect(dry.stdout).toContain('server/utils/meili.ts')
    expect(existsSync(join(target, 'server/utils/meili.ts'))).toBe(true)

    const res = await run(target, 'prune', '--yes', '--set', 'PRUNE=y')
    expect(res.stderr).toBe('')
    expect(res.exitCode).toBe(0)
    for (const f of ['server/utils/meili.ts', 'server/api/helpbites', 'app/plugins/sentry.client.ts', 'docs/SEARCH.md']) expect(existsSync(join(target, f))).toBe(false)
    for (const f of ['server/api/llm/chat.post.ts', 'server/utils/parse.ts', 'docker-compose.yml', 'cluster', 'cli/startbites.mjs']) expect(existsSync(join(target, f))).toBe(true)
    const pkg = JSON.parse(readFileSync(join(target, 'package.json'), 'utf8'))
    expect(pkg.dependencies['@sentry/bun']).toBeUndefined()
    expect(pkg.dependencies.ioredis).toBeTruthy()
    expect(pkg.scripts.startbites).toBeTruthy()
    expect(readFileSync(join(target, 'app/pages/account.vue'), 'utf8')).not.toContain('useHelpBites')
    expect((await run(target, 'prune', '--yes', '--set', 'PRUNE=y')).stdout).toContain('Nothing to remove')
  })

  test('a pruned project can still add a feature back', async () => {
    const add = await run(target, 'add', 'plausible', '--yes', '--set', 'PLAUSIBLE_DOMAIN=x.example')
    expect(add.exitCode).toBe(0)
    expect(existsSync(join(target, 'app/plugins/plausible.ts'))).toBe(true)
    expect(readEnv(join(target, '.env')).PLAUSIBLE_DOMAIN).toBe('x.example')
  })
})
