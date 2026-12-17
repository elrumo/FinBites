import { randomUUID } from 'node:crypto'
import { createError } from 'h3'

// One holder at a time for a key (a bank connection's sync, an account's import), across every app replica when Redis
// is there (SET NX PX, released only by its holder), else within this process. A holder that dies frees it at `ttlMs`.
// ponytail: with no Redis and several replicas, two can hold the same key; the merge is idempotent, so the cost is a
// wasted run. Run Redis (it ships in the compose file) when there's more than one app container.

const local = new Map<string, number>()
const RELEASE = 'if redis.call("get", KEYS[1]) == ARGV[1] then return redis.call("del", KEYS[1]) else return 0 end'

/** `fn` while holding `key`; null without running it when someone else holds it. */
export async function withLock<T>(key: string, ttlMs: number, fn: () => Promise<T>): Promise<T | null> {
  const redis = useRedis()
  const token = randomUUID()
  let got = false
  if (redis) {
    try { got = (await redis.set(`sb:lock:${key}`, token, 'PX', ttlMs, 'NX')) === 'OK' } catch { got = false }
    if (!got && redis.status !== 'ready') got = takeLocal(key, ttlMs) // Redis down: this replica's own lock
    else if (!got) return null
  } else got = takeLocal(key, ttlMs)
  if (!got) return null
  try {
    return await fn()
  } finally {
    if (local.get(key)) local.delete(key)
    else await redis?.eval(RELEASE, 1, `sb:lock:${key}`, token).catch(() => {})
  }
}

function takeLocal(key: string, ttlMs: number) {
  const until = local.get(key)
  if (until && until > Date.now()) return false
  local.set(key, Date.now() + ttlMs)
  return true
}

/**
 * `run` (a withLock call) again until it gets its lock: for a change the user just made, which a run already going read
 * too early to see. → its result, or null after `tries`. ponytail: polls every `waitMs`; a held lock's holder could
 * signal instead if waits get long.
 */
export async function whenFree<T>(run: () => Promise<T | null>, tries = 120, waitMs = 500): Promise<T | null> {
  for (let i = 1; ; i++) {
    const out = await run()
    if (out !== null || i >= tries) return out
    await new Promise(r => setTimeout(r, waitMs))
  }
}

/** withLock that says 409 when it is taken: for a request the user made. */
export async function lockedOr409<T>(key: string, ttlMs: number, fn: () => Promise<T>, message = 'Ya se está actualizando: espera un momento'): Promise<T> {
  let ran = false
  const out = await withLock(key, ttlMs, async () => { ran = true; return fn() })
  if (!ran) throw createError({ statusCode: 409, statusMessage: message })
  return out as T
}
