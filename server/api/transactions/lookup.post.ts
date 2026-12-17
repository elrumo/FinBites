// After the AI's first pass (categorise.post.ts { ai: true }): the payees still unfiled, looked up on the web by the
// server's AI (server/utils/profiles.ts lookupWithWeb). `web`: false when this server has no search model.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  requireServerAi()
  await rateLimit(`llm:${user.objectId}`, Number(process.env.LLM_RATE_LIMIT_PER_MINUTE) || 20, 60)
  const found = await withLock(`lookup:${user.objectId}`, 5 * 60_000, () => lookupWithWeb(user.objectId, requestLang(event)))
  if (found === null) throw createError({ statusCode: 409, statusMessage: 'Ya se están clasificando: espera un momento' })
  return { web: Boolean(process.env.LITELLM_SEARCH_MODEL), found }
})
