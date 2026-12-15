// A symbol's live price and closes, in its currency and in euros: ?symbol=IBM[&interval=1d|1wk|1mo&from=YYYY-MM-DD&to=YYYY-MM-DD]
// (monthly since it listed by default). Prices come from Yahoo Finance through this server.
export default defineEventHandler(async (event) => {
  const user = await requireBearer(event)
  await rateLimit(`market:${user.objectId}`, 60, 60)
  const q = getQuery(event)
  const interval = ['1d', '1wk', '1mo'].includes(String(q.interval)) ? q.interval as Interval : undefined
  return quote(String(q.symbol || ''), { interval, from: q.from ? String(q.from) : undefined, to: q.to ? String(q.to) : undefined })
})
