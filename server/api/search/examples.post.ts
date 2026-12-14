// Add an example record (signed-in users): saved in Parse, the source of truth,
// then indexed. `bun scripts/reindex.mjs examples` can rebuild the index from Parse at any time.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  if (!meiliConfigured()) throw createError({ statusCode: 503, statusMessage: 'Meilisearch is not configured' })
  await rateLimit(`search-add:${user.objectId}`, 30, 60)
  const body = await readBody<{ title?: string, body?: string }>(event).catch(() => ({} as any))
  const title = String(body?.title || '').trim().slice(0, 200)
  if (!title) throw createError({ statusCode: 400, statusMessage: 'title is required' })

  const index = getSearchIndex('examples')!
  const created = await parseRequest<{ objectId: string }>(`/classes/${index.parseClass}`, { master: true, body: { title, body: String(body?.body || '').slice(0, 5000), authorId: user.objectId } })
  await indexDocs(index, [index.toDocument({ objectId: created.objectId, title, body: body?.body || '', authorId: user.objectId })])
  return { id: created.objectId }
})
