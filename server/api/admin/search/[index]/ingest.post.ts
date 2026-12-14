// Receive documents, usually with `_vectors` already computed elsewhere (a dev
// machine with a fast local model), and write them to every Meilisearch instance:
//   POST /api/admin/search/examples/ingest   { documents: [{ id, title, …, _vectors: { default: [..] } }] }
// Vectors must have the size of this deployment's embedding model; documents
// without vectors are embedded here. Needs SEARCH_ADMIN_TOKEN.
export default defineEventHandler(async (event) => {
  requireToken(event, 'SEARCH_ADMIN_TOKEN')
  const index = getSearchIndex(getRouterParam(event, 'index') || '')
  if (!index) throw createError({ statusCode: 404, statusMessage: 'Unknown index' })
  const { documents } = await readBody<{ documents?: any[] }>(event).catch(() => ({} as any))
  if (!Array.isArray(documents) || !documents.length || documents.length > 500) throw createError({ statusCode: 400, statusMessage: 'documents must be 1 to 500 items' })
  if (documents.some(d => !d || typeof d.id !== 'string')) throw createError({ statusCode: 400, statusMessage: 'every document needs a string id' })

  const sent = documents.find(d => d._vectors?.default)?._vectors.default as number[] | undefined
  const expected = embeddingsConfigured() ? await embeddingDimensions() : sent?.length
  if (sent && expected && sent.length !== expected) throw createError({ statusCode: 400, statusMessage: `Vectors have ${sent.length} dimensions but this deployment's model produces ${expected}: use the same EMBEDDING_MODEL` })

  return { indexed: await indexDocs(index, documents, { dimensions: expected }) }
})
