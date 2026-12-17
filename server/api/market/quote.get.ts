// A share's live price and its closes, in its currency and in euros: monthly since it listed (Resumen › Tus acciones),
// or `interval` (1d, 1wk, 1mo) from `from` (YYYY-MM-DD) (Inversiones › a security).
export default defineEventHandler(async (event) => {
  if (!useRuntimeConfig(event).public.lite) await requireUser(event)
  const q = getQuery(event)
  const symbol = String(q.symbol || '')
  if (!symbol) return null
  await rateLimit(`market:${clientIp(event)}`, 60, 60)
  const interval = (['1d', '1wk', '1mo'] as const).find(i => i === q.interval)
  return quote(symbol, { interval, from: typeof q.from === 'string' && q.from ? q.from : undefined })
})
