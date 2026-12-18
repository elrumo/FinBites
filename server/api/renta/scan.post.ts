// Renta › Buscar con la IA: { year, model? } → the year's profile with what the AI found in the bank movements, stored (rentaScan).
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`llm:${user.objectId}`, Number(process.env.LLM_RATE_LIMIT_PER_MINUTE) || 20, 60)
  return rentaScan(user.objectId, await readBody(event).catch(() => ({})), getCookie(event, 'ticker'), requestLang(event))
})
