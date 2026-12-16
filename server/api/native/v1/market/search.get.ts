// Symbols whose name matches: ?q=Apple → [{ symbol, name, exchange, type }] (Resumen › Tus acciones' search).
export default defineEventHandler(async (event) => {
  const user = await requireBearer(event)
  await rateLimit(`market:${user.objectId}`, 60, 60)
  const text = String(getQuery(event).q || '').trim()
  return text ? searchSymbols(text) : []
})
