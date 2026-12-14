import { afterAll, beforeAll, describe, expect, test } from 'bun:test'
import { EndpointDown, endpointList, fanOut, roleOf, withFailover } from '../server/utils/endpoints'
import { embed, embeddingDimensions } from '../server/utils/embeddings'
import { meili } from '../server/utils/meili'

describe('endpoint lists', () => {
  const peers = { REDIS_PEERS: 'r1,r2,r3' }

  test('a server\'s own slot is swapped for its local address', () => {
    expect(endpointList('REDIS', 'local', { ...peers, REPLICA_ROLE: 'secondary' })).toEqual(['r1', 'local', 'r3'])
    expect(endpointList('REDIS', 'local', { ...peers, REPLICA_ROLE: 'primary', REDIS_ROLE: 'tertiary' })).toEqual(['r1', 'r2', 'local'])
  })

  test('no peers means just the local address; no role keeps the peers and tries local last', () => {
    expect(endpointList('REDIS', 'local', {})).toEqual(['local'])
    expect(endpointList('REDIS', 'local', peers)).toEqual(['r1', 'r2', 'r3', 'local'])
    expect(endpointList('REDIS', undefined, {})).toEqual([])
  })

  test('component role overrides REPLICA_ROLE, junk roles are ignored', () => {
    expect(roleOf('MONGO', { REPLICA_ROLE: 'primary', MONGO_ROLE: 'tertiary' })).toBe('tertiary')
    expect(roleOf('MONGO', { REPLICA_ROLE: 'boss' })).toBeNull()
  })
})

describe('failover', () => {
  test('withFailover moves past unreachable endpoints but not past real answers', async () => {
    const seen: string[] = []
    const ok = await withFailover(['http://a-test', 'http://b-test'], async (e) => { seen.push(e); if (e.startsWith('http://a')) throw new EndpointDown(e, 'refused'); return e })
    expect(ok).toBe('http://b-test')
    await expect(withFailover(['http://c-test', 'http://d-test'], async () => { throw new Error('bad request') })).rejects.toThrow('bad request')
  })

  test('fanOut reaches every endpoint, survives some failing, throws when all fail', async () => {
    const r = await fanOut(['x', 'y'], async e => { if (e === 'x') throw new Error('down'); return e })
    expect(r.ok).toBe(1)
    await expect(fanOut(['x', 'y'], async () => { throw new Error('down') })).rejects.toThrow('unavailable')
  })
})

describe('embeddings (OpenAI-compatible source) and Meilisearch fan-out', () => {
  let server: ReturnType<typeof Bun.serve>
  const writes: Record<string, any[]> = { a: [], b: [] }

  beforeAll(() => {
    server = Bun.serve({
      port: 0,
      async fetch(req) {
        const u = new URL(req.url)
        if (u.pathname === '/v1/embeddings') {
          const { input } = await req.json()
          return Response.json({ data: input.map((t: string, index: number) => ({ index, embedding: [t.length, 0, 1] })).reverse() /* out of order on purpose */ })
        }
        const m = /^\/(a|b)\/(.+)$/.exec(u.pathname)
        if (m && m[2] === 'indexes/t/documents') { writes[m[1]!].push(await req.json()); return Response.json({ taskUid: 1 }) }
        if (m && m[2] === 'indexes/t/search') return Response.json({ hits: [{ id: m[1] }] })
        return new Response('nope', { status: 404 })
      }
    })
  })
  afterAll(() => server.stop())

  test('embed batches through the configured API and keeps input order; dimensions are measured', async () => {
    process.env.EMBEDDING_PROVIDER = 'openai'
    process.env.EMBEDDING_BASE_URL = `http://localhost:${server.port}/v1`
    const out = await embed(['aa', 'b', 'cccc'])
    expect(out.map(v => v[0])).toEqual([2, 1, 4])
    expect(await embeddingDimensions()).toBe(3)
  })

  test('meili writes to every instance and reads from the first that answers', async () => {
    process.env.MEILI_PEERS = `http://localhost:${server.port}/a,http://localhost:${server.port}/b`
    process.env.MEILI_URL = ''
    process.env.REPLICA_ROLE = ''
    await meili.add('t', [{ id: '1' }])
    expect(writes.a).toHaveLength(1)
    expect(writes.b).toHaveLength(1)
    expect((await meili.search('t', 'x'))[0]).toEqual({ id: 'a' })
    process.env.MEILI_PEERS = `http://localhost:1/dead,http://localhost:${server.port}/b`
    expect((await meili.search('t', 'x'))[0]).toEqual({ id: 'b' })
  })
})
