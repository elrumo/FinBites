// Search the `examples` index (keywords, plus meaning when embeddings are on).
//   GET /api/search/examples?q=…&semantic=0.5   (semantic: 0 keywords only … 1 meaning only)
// Pattern for your own: register the index in utils/searchIndexes.ts, never take its name from the request unchecked.
export default defineEventHandler(async (event) => {
  if (!meiliConfigured()) throw createError({ statusCode: 503, statusMessage: 'Meilisearch is not configured' })
  await rateLimit(`search:${clientIp(event)}`, 60, 60)
  const { q = '', semantic } = getQuery(event) as Record<string, string>
  const ratio = semantic === undefined ? undefined : Math.min(Math.max(Number(semantic) || 0, 0), 1)
  return { hits: await searchDocs(getSearchIndex('examples')!, String(q).slice(0, 200), { limit: 10, semantic: ratio }) }
})
