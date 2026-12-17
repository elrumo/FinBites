// The user changes payees' profiles: { key, name?, kind?, domain?, photo?, contact?, categories?, applyAll? } (null
// takes one away) or { key, reset: true }, or a list of them (up to 300: the app matching contacts) → GET
// /api/profiles's answer, and `filed`: how many movements changed when a payee's categories now go to its movements.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`profiles:${user.objectId}`, 600, 3600)
  const body = await readBody(event).catch(() => ({}))
  let apply = false, moved = 0
  for (const edit of (Array.isArray(body) ? body : [body]).slice(0, 300)) {
    const r = await editProfile(user.objectId, edit)
    if (r !== false) { apply = true; moved += r }
  }
  // After a run already going (an import's), which read the profile before this change.
  const filed = apply ? moved + (await whenFree(() => categoriseAll(user.objectId)) ?? 0) : undefined
  return { ...await profilesFor(user.objectId), ...(filed !== undefined && { filed }) }
})
