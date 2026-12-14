import { afterAll, beforeAll, describe, expect, test } from 'bun:test'
import { mkdtempSync, readFileSync, rmSync, existsSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { basename, join } from 'node:path'
import { parseArgs, updateEnvText, readEnv, parseGithubRemote } from '../cli/lib.mjs'
import { productionEnv, profilesFor, deploymentEnv } from '../cli/dokploy.mjs'
import { parseComponentRoles, buildClusterEnv } from '../cli/cluster.mjs'
import { FEATURES } from '../cli/features.mjs'

describe('cli helpers', () => {
  test('parseArgs: positionals, flags, values and --set', () => {
    const a = parseArgs(['add', 'litellm', '--yes', '--admin-key', 'ak_1', '--set', 'A=b=c'])
    expect(a._).toEqual(['add', 'litellm'])
    expect(a.flags.has('yes')).toBe(true)
    expect(a.values['admin-key']).toBe('ak_1')
    expect(a.set).toEqual({ A: 'b=c' })
  })

  test('updateEnvText keeps comments, updates in place, appends new keys, quotes spaces', () => {
    const out = updateEnvText('# hi\nA=1\n\nB=2\n', { B: '3', C: 'x y' })
    expect(out).toBe('# hi\nA=1\n\nB=3\nC="x y"\n')
  })

  test('parseGithubRemote handles https and ssh', () => {
    expect(parseGithubRemote('https://github.com/me/app.git')).toEqual({ owner: 'me', repo: 'app' })
    expect(parseGithubRemote('git@github.com:me/app.git')).toEqual({ owner: 'me', repo: 'app' })
    expect(parseGithubRemote('https://gitlab.com/me/app')).toBeNull()
  })

  test('productionEnv drops CLI-only and localhost-only keys and empty values, applies overrides', () => {
    const text = productionEnv({ A: '1', DOKPLOY_API_KEY: 'k', PARSE_URL: 'http://localhost', EMPTY: '', APP_URL: 'http://localhost:3000' }, { APP_URL: 'https://x.dev' })
    expect(text).toBe('A=1\nAPP_URL=https://x.dev\n')
  })

  test('a fresh .env.example has every optional feature off', () => {
    const env = readEnv(join(import.meta.dir, '../.env.example'))
    for (const f of FEATURES.filter(f => !f.core && !f.appOnly)) expect(f.detect(env, '/nope').state).toBe('off')
    expect(FEATURES[0].detect(env, '/nope').state).toBe('partial') // placeholder master key
  })
})

describe('cluster helpers', () => {
  test('parseComponentRoles maps component=role pairs and rejects nonsense', () => {
    expect(parseComponentRoles('mongo=primary, parse=secondary')).toEqual({ MONGO_ROLE: 'primary', PARSE_ROLE: 'secondary' })
    expect(() => parseComponentRoles('mongo=boss')).toThrow()
    expect(() => parseComponentRoles('postgres=primary')).toThrow()
  })

  test('buildClusterEnv orders every peer list primary, secondary, tertiary', () => {
    const e = buildClusterEnv({ servers: { primary: '10.0.0.1', secondary: '10.0.0.2' }, features: { meilisearch: true, rustfs: true }, dbName: 'shop' })
    expect(e.MONGO_PEERS).toBe('10.0.0.1:27017,10.0.0.2:27017')
    expect(e.MONGO_URI).toMatch(/^mongodb:\/\/root:[A-Za-z0-9]+@10\.0\.0\.1:27017,10\.0\.0\.2:27017\/shop\?replicaSet=rs0&authSource=admin$/)
    expect(e.PARSE_PEERS).toBe('http://10.0.0.1:1337/parse,http://10.0.0.2:1337/parse')
    expect(e.REDIS_PEERS).toContain('@10.0.0.2:6379')
    expect(e.S3_PEERS).toBe('http://10.0.0.1:9000,http://10.0.0.2:9000')
    expect(e.S3_ENDPOINT_URL).toBe('http://sb-gateway:9100')
    expect(Buffer.from(e.MONGO_KEYFILE, 'base64').length).toBe(48)
  })

  test('profilesFor adds cluster, rustfs-sync off the primary, and dashboard only where asked', () => {
    const env = { COMPOSE_PROFILES: 'meili,rustfs,dashboard,cluster' }
    expect(profilesFor(env, {}).split(',').sort()).toEqual(['meili', 'rustfs'])
    expect(profilesFor(env, { role: 'primary' }).split(',').sort()).toEqual(['cluster', 'meili', 'rustfs'])
    expect(profilesFor(env, { role: 'secondary', dashboard: true }).split(',').sort()).toEqual(['cluster', 'dashboard', 'meili', 'rustfs', 'rustfs-sync'])
    // a per-component override wins: RustFS primary on a secondary server needs no sync
    expect(profilesFor(env, { role: 'secondary', roleOverrides: { RUSTFS_ROLE: 'primary' } })).not.toContain('rustfs-sync')
  })

  test('deploymentEnv sets role, bind address and shared URLs only for clustered deployments', () => {
    const single = deploymentEnv({ env: { COMPOSE_PROFILES: '' }, appDomain: 'a.dev' })
    expect(single).toEqual({ APP_URL: 'https://a.dev', COMPOSE_PROFILES: '' })
    const second = deploymentEnv({ env: { COMPOSE_PROFILES: 'rustfs', S3_BUCKET: 'files' }, role: 'secondary', roleOverrides: { MONGO_ROLE: 'tertiary' }, appDomain: 'a.dev', filesDomain: 'f.dev', address: '10.0.0.2' })
    expect(second).toMatchObject({ REPLICA_ROLE: 'secondary', PEER_BIND_IP: '10.0.0.2', MONGO_ROLE: 'tertiary', S3_PUBLIC_URL: 'https://f.dev/files' })
  })
})

describe('cli against mock HelpBites + Dokploy', () => {
  const calls: string[] = []
  const bodies: Record<string, any> = {}
  let server: ReturnType<typeof Bun.serve>
  let dir: string
  let cwd = ''
  let config = ''
  let polls = 0
  const projects: any[] = []

  // Async spawn: the mock server lives in this process, so a blocking spawn would deadlock it.
  const run = async (...args: string[]) => {
    const proc = Bun.spawn(['bun', join(import.meta.dir, '../cli/startbites.mjs'), ...args], { cwd: cwd || dir, env: { ...process.env, STARTBITES_POLL_MS: '10', STARTBITES_CONFIG: config, BUNNY_API_URL: `http://localhost:${server.port}` }, stdout: 'pipe', stderr: 'pipe' })
    const [stdout, stderr, exitCode] = await Promise.all([new Response(proc.stdout).text(), new Response(proc.stderr).text(), proc.exited])
    return { stdout, stderr, exitCode }
  }

  beforeAll(async () => {
    server = Bun.serve({
      port: 0,
      async fetch(req) {
        const u = new URL(req.url)
        const key = `${req.method} ${u.pathname}`
        calls.push(key)
        const body = ['POST', 'PUT', 'PATCH'].includes(req.method) ? await req.json().catch(() => ({})) : null
        if (body) bodies[key] = body
        // HelpBites
        if (key === 'GET /hb/v1/admin/projects') return Response.json({ projects: [] })
        if (key === 'POST /hb/v1/admin/projects') return Response.json({ project: { id: 'p1', publicKey: 'pk_mock', name: body.name }, secret: 'sk_mock' })
        // Bunny DNS
        if (key === 'GET /dnszone') return Response.json({ Items: [{ Id: 7, Domain: 'example.com' }] })
        if (key === 'GET /dnszone/7') return Response.json({ Records: [] })
        if (key === 'PUT /dnszone/7/records') return Response.json({})
        // Dokploy
        if (req.headers.get('x-api-key') !== 'dk' && u.pathname.startsWith('/api/')) return new Response('{"message":"no"}', { status: 401 })
        if (key === 'GET /api/project.all') return Response.json(projects)
        if (key === 'POST /api/project.create') { projects.push({ projectId: 'dp1', name: body.name, environments: [{ environmentId: 'env1' }] }); return Response.json({}) }
        if (key === 'GET /api/github.githubProviders') return Response.json([{ githubId: 'gh1' }])
        if (key === 'POST /api/compose.create') return Response.json({ composeId: 'c1' })
        if (key === 'POST /api/compose.update') return Response.json(true)
        if (key === 'GET /api/domain.byComposeId') return Response.json([])
        if (key === 'POST /api/domain.create') return Response.json({})
        if (key === 'POST /api/compose.deploy') return Response.json(true)
        if (key === 'POST /api/application.create') return Response.json({ applicationId: 'a1' })
        if (key === 'GET /api/domain.byApplicationId') return Response.json([])
        if (key === 'GET /api/application.one') return Response.json({ name: 'lite', applicationStatus: 'done' })
        if (['saveGithubProvider', 'saveBuildType', 'saveEnvironment', 'update', 'deploy'].some(a => key === `POST /api/application.${a}`)) return Response.json(true)
        if (key === 'GET /api/registry.all') return Response.json([{ registryId: 'r1', registryName: 'ghcr' }])
        if (key === 'GET /api/server.buildServers') return Response.json([{ serverId: 'bs1', name: 'builder' }])
        if (key === 'GET /api/compose.one') return Response.json({ name: 'proj', composeStatus: ++polls < 2 ? 'running' : 'done' })
        return new Response('not mocked: ' + key, { status: 404 })
      }
    })
    dir = mkdtempSync(join(tmpdir(), 'sb-cli-'))
    config = join(dir, 'global', 'config.env')
    const made = Bun.spawn(['bun', join(import.meta.dir, '../cli/startbites.mjs'), 'create', dir, '--yes', '--no-install', '--no-git', '--set', 'ENABLE_STORAGE=true'], { stdout: 'ignore' })
    expect(await made.exited).toBe(0)
  })
  afterAll(() => { server.stop(); rmSync(dir, { recursive: true, force: true }) })

  test('add helpbites with an admin key creates the project and fills .env, never storing the key', async () => {
    const res = await run('add', 'helpbites', '--yes', '--admin-key', 'ak_secretadmin', '--set', `HELPBITES_URL=http://localhost:${server.port}/hb`)
    expect(res.exitCode).toBe(0)
    const env = readEnv(join(dir, '.env'))
    expect(env.HELPBITES_PROJECT_KEY).toBe('pk_mock')
    expect(env.HELPBITES_PROJECT_SECRET).toBe('sk_mock')
    expect(readFileSync(join(dir, '.env'), 'utf8')).not.toContain('ak_secretadmin')
    expect(readFileSync(join(dir, 'startbites.json'), 'utf8')).not.toContain('ak_secretadmin')
    expect(bodies['POST /hb/v1/admin/projects'].allowedOrigins).toContain('http://localhost:3000')
  })

  test('deploy creates the Dokploy project, compose app, env, domains and deploys', async () => {
    const res = await run('deploy', '--yes', '--dokploy-url', `http://localhost:${server.port}`, '--api-key', 'dk', '--domain', 'app.example.com', '--files-domain', 'files.example.com', '--repo', 'me/proj')
    expect(res.stderr).toBe('')
    expect(res.exitCode).toBe(0)
    expect(calls).toContain('POST /api/project.create')
    expect(bodies['POST /api/compose.create'].environmentId).toBe('env1')
    const update = bodies['POST /api/compose.update']
    expect(update).toMatchObject({ composeId: 'c1', sourceType: 'github', githubId: 'gh1', owner: 'me', repository: 'proj', composePath: './docker-compose.yml' })
    expect(update.env).toContain('APP_URL=https://app.example.com')
    expect(update.env).toContain('S3_PUBLIC_URL=https://files.example.com/files')
    expect(update.env).toContain('HELPBITES_PROJECT_SECRET=sk_mock')
    expect(update.env).not.toContain('DOKPLOY')
    // names are per project, never the template's, so two projects on one machine cannot collide
    const slug = readEnv(join(dir, '.env')).PROJECT_NAME
    expect(slug).not.toBe('start-bites')
    expect(update.env).toContain(`PROJECT_NAME=${slug}`)
    expect(update.env).toContain(`PARSE_ID=${slug}`)
    expect(update.env).toContain(`PARSE_DB_NAME=${slug.replace(/-/g, '_')}`)
    expect(calls.filter(c => c === 'POST /api/domain.create')).toHaveLength(2)
    expect(calls).toContain('POST /api/compose.deploy')
    const manifest = JSON.parse(readFileSync(join(dir, 'startbites.json'), 'utf8'))
    expect(manifest.deployments.main.composeId).toBe('c1')
    expect(manifest.domains).toEqual({ app: 'app.example.com', files: 'files.example.com' })
  })

  test('deploy sync pushes the env again and redeploys without creating anything new', async () => {
    const before = calls.filter(c => c === 'POST /api/compose.create').length
    await run('add', 'cache', '--yes', '--set', 'CACHE_DRIVER=memory') // asks to sync; --yes declines
    const res = await run('deploy', 'sync', '--yes', '--api-key', 'dk')
    expect(res.exitCode).toBe(0)
    expect(calls.filter(c => c === 'POST /api/compose.create').length).toBe(before)
    expect(bodies['POST /api/compose.update'].env).toContain('CACHE_DRIVER=memory')
  })

  test('a cluster: setup writes .env.cluster, each --role deploys its own compose app with its role and addresses', async () => {
    const setup = await run('add', 'cluster', '--yes', '--set', 'PRIMARY_ADDRESS=10.0.0.1', '--set', 'SECONDARY_ADDRESS=10.0.0.2', '--set', 'TERTIARY_ADDRESS=10.0.0.3')
    expect(setup.exitCode).toBe(0)
    const cluster = readEnv(join(dir, '.env.cluster'))
    expect(cluster.MONGO_PEERS).toBe('10.0.0.1:27017,10.0.0.2:27017,10.0.0.3:27017')
    expect(readEnv(join(dir, '.env')).MONGO_PEERS).toBeFalsy() // never leaks into the dev .env

    let n = 0
    const createBodies: any[] = []
    for (const role of ['secondary', 'primary']) {
      const before = calls.length
      const res = await run('deploy', '--yes', '--role', role, '--roles', 'dashboard=secondary', '--dokploy-url', `http://localhost:${server.port}`, '--api-key', 'dk', '--repo', 'me/proj')
      expect(res.stderr).toBe('')
      expect(res.exitCode).toBe(0)
      createBodies.push(bodies['POST /api/compose.create'])
      n++
      expect(calls.slice(before)).toContain('POST /api/compose.create')
    }
    expect(createBodies[0].name).toBe(`${basename(dir)}-secondary`)
    expect(createBodies[1].name).toBe(`${basename(dir)}-primary`)
    const manifest = JSON.parse(readFileSync(join(dir, 'startbites.json'), 'utf8'))
    expect(Object.keys(manifest.deployments).sort()).toEqual(['main', 'primary', 'secondary'])
    // the last push was the primary's
    const env = bodies['POST /api/compose.update'].env
    expect(env).toContain('REPLICA_ROLE=primary')
    expect(env).toContain('PEER_BIND_IP=10.0.0.1')
    expect(env).toContain('MONGO_PEERS=10.0.0.1:27017')
    expect(env).toMatch(/COMPOSE_PROFILES=.*cluster/)
    expect(env).not.toContain('rustfs-sync')
    expect(env).toContain('DASHBOARD_ROLE=secondary')

    // sync pushes every deployment, secondary included
    const sync = await run('deploy', 'sync', '--yes', '--api-key', 'dk', '--role', 'secondary')
    expect(sync.exitCode).toBe(0)
    expect(bodies['POST /api/compose.update'].env).toContain('REPLICA_ROLE=secondary')
    expect(bodies['POST /api/compose.update'].env).toContain('rustfs-sync')
  })

  test('the first deploy saves the Dokploy URL and key machine-wide; a lite project then deploys a Dockerfile Application without being told them', async () => {
    expect(readEnv(config)).toEqual({ DOKPLOY_URL: `http://localhost:${server.port}`, DOKPLOY_API_KEY: 'dk' })
    cwd = mkdtempSync(join(tmpdir(), 'sb-lite-'))
    try {
      const made = Bun.spawn(['bun', join(import.meta.dir, '../cli/startbites.mjs'), 'create', cwd, '--lite', '--yes', '--no-install', '--no-git'], { stdout: 'ignore' })
      expect(await made.exited).toBe(0)
      const res = await run('deploy', '--yes', '--domain', 'lite.example.com', '--repo', 'me/lite', '--bunny-key', 'bk', '--set', 'REPLICAS=3', '--set', 'REGISTRY=r1', '--set', 'BUILD_SERVER=bs1')
      expect(res.stderr).toBe('')
      expect(res.exitCode).toBe(0)
      expect(bodies['POST /api/application.update']).toMatchObject({ applicationId: 'a1', replicas: 3, registryId: 'r1', buildServerId: 'bs1', buildRegistryId: 'r1' })
      expect(bodies['POST /api/application.saveBuildType']).toMatchObject({ applicationId: 'a1', buildType: 'dockerfile', dockerfile: 'Dockerfile' })
      expect(bodies['POST /api/application.saveGithubProvider']).toMatchObject({ applicationId: 'a1', owner: 'me', repository: 'lite' })
      expect(bodies['POST /api/application.saveEnvironment'].env).toContain('APP_URL=https://lite.example.com')
      expect(bodies['POST /api/domain.create']).toMatchObject({ host: 'lite.example.com', port: 3000, applicationId: 'a1', domainType: 'application' })
      expect(bodies['PUT /dnszone/7/records']).toMatchObject({ Type: 0, Name: 'lite', Value: '127.0.0.1' })
      expect(readEnv(config).BUNNY_API_KEY).toBe('bk')
      expect(calls).toContain('POST /api/application.deploy')
      expect(JSON.parse(readFileSync(join(cwd, 'startbites.json'), 'utf8')).deployments.main.applicationId).toBe('a1')
    } finally { rmSync(cwd, { recursive: true, force: true }); cwd = '' }
  })
})
