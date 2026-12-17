// What each concept of the account's payslips is: { ai?: true, model? } → { descriptions, missing } (concepts.ts).
// With `ai` this server's AI writes the missing ones (503 without it); without, only those kept.
export default defineEventHandler(async (event) => {
  const user = await requireBearer(event)
  const body = await readBody<{ ai?: boolean, model?: string }>(event).catch(() => ({} as { ai?: boolean, model?: string }))
  if (body?.ai) { requireServerAi(); await aiRateLimit(user.objectId) }
  return describeConcepts(user.objectId, requestLang(event), Boolean(body?.ai), typeof body?.model === 'string' ? body.model : undefined)
})
