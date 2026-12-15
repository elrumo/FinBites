// A share's live price and its monthly closes since it listed, in its currency and in euros (Resumen › Tus acciones).
export default defineEventHandler(async (event) => {
  if (!useRuntimeConfig(event).public.lite) await requireUser(event)
  const symbol = String(getQuery(event).symbol || '')
  if (!symbol) return null
  await rateLimit(`market:${clientIp(event)}`, 60, 60)
  return quote(symbol)
})
