// File the movements nobody filed: by the rules and known payees ({}), or first by the server's AI ({ ai: true }).
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  const body = await readBody<{ ai?: boolean, model?: string }>(event).catch(() => ({} as { ai?: boolean, model?: string }))
  let ai = 0
  if (body?.ai) {
    requireServerAi()
    await rateLimit(`llm:${user.objectId}`, Number(process.env.LLM_RATE_LIMIT_PER_MINUTE) || 20, 60)
    ai = await categoriseWithAi(user.objectId, body.model)
  }
  const changed = await categoriseAll(user.objectId)
  if (changed === null) throw createError({ statusCode: 409, statusMessage: 'Ya se están clasificando: espera un momento' })
  return { ai, changed }
})
