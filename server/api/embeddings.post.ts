// An OpenAI-compatible embeddings endpoint backed by this app's embedding source
// (usually the local model). Run it on a dev machine and let another deployment
// call it (EMBEDDING_PROVIDER=openai, EMBEDDING_BASE_URL=https://<dev>/api), or
// use it from any tool that speaks the OpenAI embeddings API.
// Answers 404 until EMBEDDINGS_SERVER_KEY (16+ chars) is set; callers send it as a bearer token.
export default defineEventHandler(async (event) => {
  requireToken(event, 'EMBEDDINGS_SERVER_KEY')
  if (!embeddingsConfigured()) throw createError({ statusCode: 503, statusMessage: 'No embedding source configured (EMBEDDING_PROVIDER)' })
  await rateLimit(`embeddings:${clientIp(event)}`, 600, 60)

  const body = await readBody<{ input?: string | string[], model?: string }>(event).catch(() => ({} as any))
  const input = (Array.isArray(body?.input) ? body.input : [body?.input]).filter((t): t is string => typeof t === 'string')
  if (!input.length || input.length > 256) throw createError({ statusCode: 400, statusMessage: 'input must be 1 to 256 strings' })

  const vectors = await embed(input)
  return { object: 'list', model: process.env.EMBEDDING_MODEL || embeddingProvider(), data: vectors.map((embedding, index) => ({ object: 'embedding', index, embedding })) }
})
