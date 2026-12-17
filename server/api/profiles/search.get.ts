// A business's website and logo by its name (logo.dev's search): ?q= → [{ name, domain, logo?, pick? }]. With ?key= (a
// payee's key) the server's AI marks the one that payee is, when it's fairly sure: `pick: true`, first. Without AI, or
// when it fails, the results as logo.dev gives them.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`logo-search:${user.objectId}`, 120, 3600)
  const query = getQuery(event)
  const q = String(query.q ?? '').trim()
  if (q.length < 2) return []
  const found = await searchLogos(q)
  const key = String(query.key ?? '').trim().slice(0, 120)
  const i = key ? await pickLogo(user.objectId, key, q, found).catch((e) => { console.warn(`[logos] AI pick: ${e?.message || e}`); return undefined }) : undefined
  return i === undefined ? found : [{ ...found[i]!, pick: true }, ...found.filter((_, j) => j !== i)]
})
