// A business's website and logo by its name (logo.dev's search): ?q= → [{ name, domain, logo? }].
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`logo-search:${user.objectId}`, 120, 3600)
  const q = String(getQuery(event).q ?? '').trim()
  if (q.length < 2) return []
  return searchLogos(q)
})
