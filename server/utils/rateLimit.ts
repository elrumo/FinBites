import { createError, getHeader, getRequestIP, type H3Event } from 'h3'

/** The caller's address. TRUST_PROXY_HOPS = proxies in front of the app (1 on Dokploy's Traefik): counted from the right of X-Forwarded-For so a client can't choose its own. */
export function clientIp(event: H3Event): string {
  const hops = Math.max(1, Number.parseInt(process.env.TRUST_PROXY_HOPS || '', 10) || 1)
  const chain = String(getHeader(event, 'x-forwarded-for') || '').split(',').map(p => p.trim()).filter(Boolean)
  return chain[chain.length - hops] || chain[0] || getRequestIP(event) || 'unknown'
}

// Fixed window. Redis when available (shared by all replicas), else per process.
// ponytail: in-memory fallback is per replica; run Redis (it ships in the compose file) for exact limits.
const local = new Map<string, { count: number, resetAt: number }>()

export async function rateLimit(key: string, limit: number, windowSeconds: number): Promise<void> {
  let count: number
  const redis = useRedis()
  try {
    if (redis) {
      const [incr] = await redis.multi().incr(`sb:rl:${key}`).expire(`sb:rl:${key}`, windowSeconds, 'NX').exec() || []
      count = Number(incr?.[1] || 0)
    } else {
      const now = Date.now()
      let hit = local.get(key)
      if (!hit || hit.resetAt < now) local.set(key, hit = { count: 0, resetAt: now + windowSeconds * 1000 })
      count = ++hit.count
      if (local.size > 5000) for (const [k, v] of local) if (v.resetAt < now) local.delete(k)
    }
  } catch (error) {
    console.warn('[rateLimit] unavailable, allowing request:', (error as Error).message)
    return
  }
  if (count > limit) throw createError({ statusCode: 429, statusMessage: 'Too many requests', data: { retryAfter: windowSeconds } })
}
