import { describe, expect, test } from 'bun:test'
import { EndpointDown, endpointList, fanOut, roleOf, withFailover } from '../server/utils/endpoints'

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
