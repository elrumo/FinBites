// Documents of one search index as they should be indexed, from Parse, a page at a time:
//   GET /api/admin/search/examples/export?after=<objectId>&limit=200
// -> { documents, next }   (`next` is the cursor for the following page, null at the end)
// Used by scripts/search-push.mjs to embed documents on a dev machine. Needs SEARCH_ADMIN_TOKEN.
export default defineEventHandler(async (event) => {
  requireToken(event, 'SEARCH_ADMIN_TOKEN')
  const index = getSearchIndex(getRouterParam(event, 'index') || '')
  if (!index) throw createError({ statusCode: 404, statusMessage: 'Unknown index' })
  const { after = '', limit = '200' } = getQuery(event) as Record<string, string>
  const size = Math.min(Math.max(Number(limit) || 200, 1), 500)

  const where = after ? `&where=${encodeURIComponent(JSON.stringify({ objectId: { $gt: String(after) } }))}` : ''
  const { results } = await parseRequest<{ results: Record<string, any>[] }>(`/classes/${index.parseClass}?order=objectId&limit=${size}${where}`, { master: true })
  return { documents: results.map(index.toDocument), next: results.length === size ? results.at(-1)!.objectId : null }
})
