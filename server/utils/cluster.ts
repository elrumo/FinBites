import { connect } from 'node:net'
import { endpointList, redact, roleOf, splitList, type Role } from './endpoints'
import { meiliCall, meiliEndpoints } from './meili'
import { parseEndpoints } from './parse'
import { reachable } from './redis'

// What this server is and which of its peers answer. Used by `/api/health?deep=1`
// and `bun scripts/cluster-status.mjs`.

export type EndpointStatus = { endpoint: string, up: boolean, ms?: number, error?: string }

async function probe(endpoint: string, fn: () => Promise<unknown>): Promise<EndpointStatus> {
  const started = Date.now()
  try { await fn(); return { endpoint: redact(endpoint), up: true, ms: Date.now() - started } } catch (error) { return { endpoint: redact(endpoint), up: false, error: (error as Error).message } }
}

const tcp = (hostPort: string) => new Promise<void>((resolve, reject) => {
  const [host, port] = hostPort.replace(/^\w+:\/\//, '').split('/')[0]!.split(':')
  const socket = connect({ host, port: Number(port) || 27017, timeout: 2000 }, () => { socket.destroy(); resolve() })
  socket.on('error', reject)
  socket.on('timeout', () => { socket.destroy(); reject(new Error('timeout')) })
})

const http = async (url: string) => { const res = await fetch(url, { signal: AbortSignal.timeout(3000) }); if (!res.ok) throw new Error(`HTTP ${res.status}`) }

export async function clusterStatus() {
  const redisUrls = endpointList('REDIS', process.env.REDIS_URL)
  const s3 = splitList(process.env.S3_PEERS)
  const mongo = splitList(process.env.MONGO_PEERS)
  const components: Record<string, EndpointStatus[]> = {
    parse: await Promise.all(parseEndpoints().map(u => probe(u, () => http(`${u}/health`)))),
    redis: await Promise.all(redisUrls.map(u => probe(u, async () => { if (!await reachable(u)) throw new Error('no PONG') }))),
    ...(meiliEndpoints().length ? { meilisearch: await Promise.all(meiliEndpoints().map(u => probe(u, () => meiliCall(u, '/health')))) } : {}),
    ...(mongo.length ? { mongo: await Promise.all(mongo.map(h => probe(h, () => tcp(h)))) } : {}),
    ...(s3.length ? { rustfs: await Promise.all(s3.map(u => probe(u, () => http(`${u.replace(/\/+$/, '')}/health`)))) } : {})
  }
  const components_roles: Record<string, Role | null> = Object.fromEntries(['APP', 'PARSE', 'MONGO', 'REDIS', 'MEILI', 'RUSTFS', 'DASHBOARD'].map(c => [c.toLowerCase(), roleOf(c)]))
  return { role: roleOf('APP'), roles: components_roles, components }
}

/** The shape safe to show publicly: counts, no addresses. */
export function summarize(status: Awaited<ReturnType<typeof clusterStatus>>) {
  const components = Object.fromEntries(Object.entries(status.components).map(([name, list]) => {
    const up = list.filter(e => e.up).length
    return [name, { up, total: list.length, state: up === 0 ? 'down' : up < list.length ? 'degraded' : 'up' }]
  }))
  return { role: status.role, roles: status.roles, components }
}
