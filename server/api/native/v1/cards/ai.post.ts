// This server's AI writes or changes one card: { prompt, card?, year, model? } → the card, not stored (cardAi).
export default defineEventHandler(async (event) => {
  const user = await requireBearer(event)
  requireServerAi()
  await aiRateLimit(user.objectId)
  return cardAi(await listPayslips(user.objectId), await listProfiles(user.objectId), await readBody(event).catch(() => ({})), undefined, await readMemories(user.objectId), requestLang(event))
})
