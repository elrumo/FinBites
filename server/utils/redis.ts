import Redis from 'ioredis'
import { endpointList, redact } from './endpoints'

// One client per process, on the first reachable endpoint of the REDIS_PEERS
// list (see endpoints.ts). When the current one drops out the client moves to
// the next; every 15 s a better-ranked endpoint that came back is returned to.
// Returns null when no Redis is configured, so callers must handle "no Redis".
//
// Redis here is a cache and a rate-limit counter, never the source of truth,
// so each server's Redis is independent: moving endpoints means a cold cache,
// not lost data.

type State = { urls: string[], index: number, client: Redis | null, timer?: ReturnType<typeof setInterval> }
const g = globalThis as unknown as { __sbRedis?: State }

function connect(state: State, index: number) {
  const client = new Redis(state.urls[index]!, { maxRetriesPerRequest: 1, connectTimeout: 2000, retryStrategy: attempt => attempt > 2 ? null : 300 })
  client.on('error', () => {}) // surfaced as command errors; 'end' drives failover
  client.on('end', () => {
    if (state.client !== client) return
    if (state.urls.length > 1) {
      const next = (state.index + 1) % state.urls.length
      console.warn(`[redis] ${redact(state.urls[state.index]!)} is down, switching to ${redact(state.urls[next]!)}`)
      connect(state, next)
    } else setTimeout(() => state.client === client && connect(state, 0), 2000)
  })
  state.client = client
  state.index = index
}

export async function reachable(url: string): Promise<boolean> {
  const probe = new Redis(url, { lazyConnect: true, maxRetriesPerRequest: 0, connectTimeout: 1500, retryStrategy: () => null })
  probe.on('error', () => {})
  try { await probe.connect(); return (await probe.ping()) === 'PONG' } catch { return false } finally { probe.disconnect() }
}

export function useRedis(): Redis | null {
  if (!g.__sbRedis) {
    const urls = endpointList('REDIS', process.env.REDIS_URL)
    if (!urls.length) return null
    const state: State = { urls, index: 0, client: null }
    connect(state, 0)
    if (urls.length > 1) {
      state.timer = setInterval(async () => {
        for (let i = 0; i < state.index; i++) {
          if (await reachable(state.urls[i]!)) {
            console.warn(`[redis] ${redact(state.urls[i]!)} is back, switching to it`)
            const old = state.client
            connect(state, i)
            old?.disconnect()
            return
          }
        }
      }, 15_000)
      state.timer.unref?.()
    }
    g.__sbRedis = state
  }
  return g.__sbRedis.client
}

/** Which endpoint the client is on right now (for status pages). */
export const redisCurrent = () => g.__sbRedis ? redact(g.__sbRedis.urls[g.__sbRedis.index]!) : null
