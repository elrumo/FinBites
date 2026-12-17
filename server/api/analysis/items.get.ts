// What one of Análisis's figures is made of: ?period= (as /api/analysis) &bucket=income|spending|saving|fixed|moved
// &category= (an id, '-' for none) &key= (a payee's) → { period, total, count, items: [Txn & { bucket, eur }] }.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  const q = getQuery(event)
  const bucket = ['income', 'spending', 'saving', 'fixed', 'moved'].includes(String(q.bucket)) ? q.bucket as 'income' : undefined
  const text = (v: unknown) => typeof v === 'string' && v ? v.slice(0, 80) : undefined
  return analysisItemsFor(user.objectId, readPeriod(q.period), { bucket, category: text(q.category), key: text(q.key) })
})
