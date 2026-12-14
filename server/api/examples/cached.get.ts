// Pattern: any GET endpoint can be cached by wrapping its handler. With
// CACHE_DRIVER set, repeat calls within 30 s are served from the cache
// (watch the X-Cache header). `cache.invalidateTag('demo')` clears it early.
export default cachedHandler(async () => ({ generatedAt: new Date().toISOString() }), { ttl: 30, tags: ['demo'] })
