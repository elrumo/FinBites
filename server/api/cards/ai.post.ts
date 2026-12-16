// The AI writes or changes one Resumen card: { prompt, card?, year, model? } → the card, not stored (see cardAi).
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`llm:${user.objectId}`, Number(process.env.LLM_RATE_LIMIT_PER_MINUTE) || 20, 60)
  const body = await readBody(event).catch(() => ({}))
  return cardAi(await listPayslips(user.objectId), await listProfiles(user.objectId), body, undefined, await readMemories(user.objectId), requestLang(event))
})
