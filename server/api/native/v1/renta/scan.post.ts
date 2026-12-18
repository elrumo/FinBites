// Renta › Buscar con la IA with this server's AI: { year, model?, ticker? } → the year's profile with what the AI found
// in the bank movements, stored (rentaScan). `ticker`: the company's shares (the web keeps it in a cookie).
export default defineEventHandler(async (event) => {
  const user = await requireBearer(event)
  requireServerAi()
  await aiRateLimit(user.objectId)
  const body = await readBody(event).catch(() => ({}))
  return rentaScan(user.objectId, body, typeof body?.ticker === 'string' ? body.ticker.slice(0, 20) : undefined, requestLang(event))
})
