import { describe, expect, test } from 'bun:test'
// @ts-ignore
import { pointDomains, serverIp, ipKey } from '../cli/bunny.mjs'

describe('pointDomains', () => {
  test('creates, updates, and skips A records; makes a zone when none matches', async () => {
    const calls: string[] = []
    const bunny = {
      get: async (p: string) => p.startsWith('/dnszone?') ? { Items: [{ Id: 1, Domain: 'example.com' }] } : { Records: [{ Id: 7, Type: 0, Name: 'old', Value: '1.1.1.1' }, { Id: 8, Type: 0, Name: 'same', Value: '9.9.9.9' }] },
      put: async (p: string, b: any) => { calls.push(`PUT ${p} ${b.Name}`) },
      post: async (p: string, b: any) => { calls.push(`POST ${p}`); return { Id: 2, Domain: b.Domain } }
    }
    const out = await pointDomains({ bunny, hosts: ['new.example.com', 'old.example.com', 'same.example.com', 'a.other.io'], ip: '9.9.9.9', log: () => {} })
    expect(out.map((r: any) => r.state)).toEqual(['created', 'updated', 'exists', 'created'])
    expect(calls).toEqual(['PUT /dnszone/1/records new', 'POST /dnszone/1/records/7', 'POST /dnszone', 'PUT /dnszone/2/records a'])
  })

  test('serverIp prefers the flag, then the IP saved for that Dokploy, then what Dokploy reports, not the URL\'s DNS', async () => {
    const api = { get: async (p: string) => (p === 'settings.getIp' ? '65.108.2.93' : { ipAddress: '10.0.0.5' }) }
    const url = 'https://dokploy.example.com'
    const base = { api, dokployUrl: url, args: { values: {}, set: {} } }
    expect(ipKey(url)).toBe('SERVER_IP_DOKPLOY_EXAMPLE_COM')
    expect(await serverIp({ ...base, args: { values: { 'server-ip': '1.1.1.1' }, set: {} }, known: { SERVER_IP_DOKPLOY_EXAMPLE_COM: '2.2.2.2' } })).toEqual({ ip: '1.1.1.1', source: 'given' })
    expect(await serverIp({ ...base, known: { SERVER_IP_DOKPLOY_EXAMPLE_COM: '2.2.2.2' } })).toEqual({ ip: '2.2.2.2', source: 'saved' })
    expect((await serverIp(base)).ip).toBe('65.108.2.93')
    expect((await serverIp({ ...base, serverId: 'srv-1' })).ip).toBe('10.0.0.5')
  })
})
