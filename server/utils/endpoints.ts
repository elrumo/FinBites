import { httpError } from './httpError'

// Redundancy across servers, in one idea. Every component that can run on up to
// three servers has one ordered list of endpoints, the same on all of them:
//
//   REDIS_PEERS=redis://10.0.0.1:6379,redis://10.0.0.2:6379,redis://10.0.0.3:6379
//                 ^ primary             ^ secondary           ^ tertiary
//
// A server's role (REPLICA_ROLE, or a per-component override like MONGO_ROLE)
// is its position in the list. Its own slot is swapped for the local address
// (so it never goes out through the network to reach itself), and clients try
// the list in order, falling through to the next endpoint when one is down.
// Without *_PEERS (a single server) every list is just the local address.

export const ROLES = ['primary', 'secondary', 'tertiary'] as const
export type Role = typeof ROLES[number]

export const splitList = (value?: string) => String(value || '').split(',').map(s => s.trim()).filter(Boolean)

/** This server's role for a component (`PARSE`, `MONGO`, `REDIS`, `MEILI`, `RUSTFS`, `APP`…): its own override, else REPLICA_ROLE, else null (single server). */
export function roleOf(component: string, env: Record<string, string | undefined> = process.env): Role | null {
  const wanted = String(env[`${component}_ROLE`] || env.REPLICA_ROLE || '').toLowerCase()
  return (ROLES as readonly string[]).includes(wanted) ? wanted as Role : null
}

/** Ordered endpoints for a component, with this server's own slot replaced by `local`. */
export function endpointList(component: string, local?: string, env: Record<string, string | undefined> = process.env): string[] {
  const peers = splitList(env[`${component}_PEERS`])
  if (!peers.length) return local ? [local] : []
  const role = roleOf(component, env)
  const slot = role ? ROLES.indexOf(role) : -1
  if (local) {
    if (slot >= 0 && slot < peers.length) peers[slot] = local
    else if (!peers.includes(local)) peers.push(local) // not in the list (a dev machine): last resort
  }
  return peers
}

/** Strip credentials before logging an endpoint. */
export const redact = (url: string) => url.replace(/\/\/[^@/]*@/, '//***@')

/** Thrown for "could not reach it" (network error, 5xx): the cue to try the next endpoint. Anything else is a real answer and is not retried. */
export class EndpointDown extends Error {
  constructor(public endpoint: string, message: string) { super(message) }
}

const downUntil = new Map<string, number>()
const COOL_DOWN_MS = 10_000

/** Try `fn` on each endpoint in order, skipping ones that failed in the last 10 s (unless all did). */
export async function withFailover<T>(endpoints: string[], fn: (endpoint: string) => Promise<T>): Promise<T> {
  const now = Date.now()
  const ordered = [...endpoints.filter(e => (downUntil.get(e) || 0) <= now), ...endpoints.filter(e => (downUntil.get(e) || 0) > now)]
  let last: unknown
  for (const endpoint of ordered) {
    try {
      const result = await fn(endpoint)
      downUntil.delete(endpoint)
      return result
    } catch (error) {
      if (!(error instanceof EndpointDown)) throw error
      downUntil.set(endpoint, Date.now() + COOL_DOWN_MS)
      console.warn(`[failover] ${redact(endpoint)} unreachable (${error.message})${endpoints.length > 1 ? ', trying the next' : ''}`)
      last = error
    }
  }
  throw httpError(502, 'Service unavailable on every server', last)
}

/** Run `fn` on every endpoint (writes that must reach all replicas). Resolves with how many succeeded; throws only when none did. */
export async function fanOut<T>(endpoints: string[], fn: (endpoint: string, index: number) => Promise<T>): Promise<{ ok: number, results: (T | undefined)[] }> {
  const settled = await Promise.allSettled(endpoints.map((e, i) => fn(e, i)))
  const failed = settled.flatMap((s, i) => s.status === 'rejected' ? [{ i, reason: s.reason }] : [])
  for (const f of failed) console.warn(`[fanout] ${redact(endpoints[f.i]!)} missed a write (${(f.reason as Error).message}); repair it with the reindex script`)
  if (failed.length === settled.length) throw httpError(502, 'Service unavailable on every server', failed[0]?.reason)
  return { ok: settled.length - failed.length, results: settled.map(s => s.status === 'fulfilled' ? s.value : undefined) }
}
