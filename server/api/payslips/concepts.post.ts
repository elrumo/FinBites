// What each concept of the user's payslips is, in a sentence: { ai?: true, model? } → { descriptions: by
// `${sign}${concept}`, missing }. With `ai` (and the server's AI) the missing ones are written first (concepts.ts).
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  const body = await readBody<{ ai?: boolean, model?: string }>(event).catch(() => ({} as { ai?: boolean, model?: string }))
  const ai = Boolean(body?.ai) && llmConfigured()
  if (ai) await aiRateLimit(user.objectId)
  return describeConcepts(user.objectId, requestLang(event), ai, typeof body?.model === 'string' ? body.model : undefined)
})
