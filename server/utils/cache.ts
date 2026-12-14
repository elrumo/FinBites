import { createHash } from 'node:crypto'
import { getHeader, getMethod, getRequestURL, setHeader, type EventHandler, type H3Event } from 'h3'

// Modular cache: pick a driver with CACHE_DRIVER=none|memory|redis (default
// none, so nothing is cached until you ask). Use it three ways:
//   cache.wrap('key', 60, () => expensive())       any server code
//   cachedHandler(handler, { ttl: 60, tags: [...] })   a whole endpoint
//   cache.invalidateTag('posts')                    when the data changes
// Values are JSON-serialised, so cache plain data, not class instances.

interface Driver {
  get(key: string): Promise<string | null>
  set(key: string, value: string, ttl: number, tags: string[]): Promise<void>
  del(key: string): Promise<void>
  invalidateTag(tag: string): Promise<void>
}

export function cacheDriverName(): 'none' | 'memory' | 'redis' {
  const wanted = (process.env.CACHE_DRIVER || 'none').toLowerCase()
  if (wanted === 'redis') return useRedis() ? 'redis' : 'memory'
  return wanted === 'memory' ? 'memory' : 'none'
}

const PREFIX = () => process.env.CACHE_PREFIX || 'sb:cache:'

// ponytail: per-process LRU-ish map, capped; use the redis driver when several replicas must agree.
const MAX_MEMORY_ENTRIES = 2000
const memory = new Map<string, { value: string, expiresAt: number }>()
const memoryTags = new Map<string, Set<string>>()
const memoryDriver: Driver = {
  async get(key) {
    const hit = memory.get(key)
    if (!hit) return null
    if (hit.expiresAt < Date.now()) { memory.delete(key); return null }
    return hit.value
  },
  async set(key, value, ttl, tags) {
    if (memory.size >= MAX_MEMORY_ENTRIES) memory.delete(memory.keys().next().value!)
    memory.set(key, { value, expiresAt: Date.now() + ttl * 1000 })
    for (const tag of tags) (memoryTags.get(tag) || memoryTags.set(tag, new Set()).get(tag)!).add(key)
  },
  async del(key) { memory.delete(key) },
  async invalidateTag(tag) {
    for (const key of memoryTags.get(tag) || []) memory.delete(key)
    memoryTags.delete(tag)
  }
}

const redisDriver: Driver = {
  async get(key) { return useRedis()!.get(PREFIX() + key) },
  async set(key, value, ttl, tags) {
    const redis = useRedis()!
    const multi = redis.multi().set(PREFIX() + key, value, 'EX', ttl)
    for (const tag of tags) multi.sadd(`${PREFIX()}tag:${tag}`, PREFIX() + key).expire(`${PREFIX()}tag:${tag}`, ttl * 2)
    await multi.exec()
  },
  async del(key) { await useRedis()!.del(PREFIX() + key) },
  async invalidateTag(tag) {
    const redis = useRedis()!
    const setKey = `${PREFIX()}tag:${tag}`
    const keys = await redis.smembers(setKey)
    if (keys.length) await redis.del(...keys)
    await redis.del(setKey)
  }
}

function driver(): Driver | null {
  const name = cacheDriverName()
  return name === 'redis' ? redisDriver : name === 'memory' ? memoryDriver : null
}

// A broken cache must never break a request: every call degrades to "miss".
async function safe<T>(fn: () => Promise<T>, fallback: T): Promise<T> {
  try { return await fn() } catch (error) {
    console.warn('[cache]', (error as Error).message)
    return fallback
  }
}

export const cache = {
  get enabled() { return cacheDriverName() !== 'none' },
  async get<T>(key: string): Promise<T | null> {
    const d = driver()
    const raw = d ? await safe(() => d.get(key), null) : null
    return raw === null ? null : JSON.parse(raw) as T
  },
  async set(key: string, value: unknown, ttlSeconds: number, tags: string[] = []): Promise<void> {
    const d = driver()
    if (d && value !== undefined) await safe(() => d.set(key, JSON.stringify(value), ttlSeconds, tags), undefined)
  },
  async del(key: string): Promise<void> {
    const d = driver()
    if (d) await safe(() => d.del(key), undefined)
  },
  async invalidateTag(tag: string): Promise<void> {
    const d = driver()
    if (d) await safe(() => d.invalidateTag(tag), undefined)
  },
  /** Cached result of `fn`, or run it and keep the result for `ttlSeconds`. */
  async wrap<T>(key: string, ttlSeconds: number, fn: () => Promise<T>, options: { tags?: string[] } = {}): Promise<T> {
    const hit = await this.get<{ v: T }>(key)
    if (hit) return hit.v
    const value = await fn()
    await this.set(key, { v: value }, ttlSeconds, options.tags)
    return value
  }
}

export type CachedHandlerOptions = {
  /** Seconds to keep a response. */
  ttl: number
  /** Tags to invalidate it by later (`cache.invalidateTag`). A function may derive them from the request. */
  tags?: string[] | ((event: H3Event) => string[])
  /** 'public' (default): one entry for everyone. 'user': one per signed-in user. Never use 'public' for personal data. */
  scope?: 'public' | 'user'
  /** Extra request parts that change the response (header names, e.g. 'accept-language'). */
  vary?: string[]
}

/**
 * Wrap an endpoint so successful GET responses are served from the cache.
 * Responses must be JSON-serialisable. `X-Cache: HIT|MISS|BYPASS` says what happened.
 *   export default cachedHandler(async () => ({ ... }), { ttl: 60, tags: ['stats'] })
 */
export function cachedHandler<T>(handler: (event: H3Event) => T | Promise<T>, options: CachedHandlerOptions): EventHandler {
  return defineEventHandler(async (event) => {
    if (!cache.enabled || getMethod(event) !== 'GET') {
      setHeader(event, 'X-Cache', 'BYPASS')
      return handler(event)
    }
    const url = getRequestURL(event)
    let who = ''
    if (options.scope === 'user') {
      const user = await requireUser(event)
      who = user.objectId
    }
    const varied = (options.vary || []).map(name => `${name}=${getHeader(event, name) || ''}`).join('&')
    const key = 'ep:' + createHash('sha1').update(`${url.pathname}?${url.searchParams}|${who}|${varied}`).digest('hex')

    const hit = await cache.get<{ v: unknown }>(key)
    if (hit) {
      setHeader(event, 'X-Cache', 'HIT')
      return hit.v
    }
    const value = await handler(event)
    const tags = typeof options.tags === 'function' ? options.tags(event) : options.tags
    await cache.set(key, { v: value }, options.ttl, tags)
    setHeader(event, 'X-Cache', 'MISS')
    return value
  })
}
