// The user changes payees' profiles: { key, name?, kind?, domain?, photo?, contact? } (null takes one away) or
// { key, reset: true }, or a list of them (up to 300: the app matching contacts) → GET /api/profiles's answer.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`profiles:${user.objectId}`, 600, 3600)
  const body = await readBody(event).catch(() => ({}))
  for (const edit of (Array.isArray(body) ? body : [body]).slice(0, 300)) await editProfile(user.objectId, edit)
  return profilesFor(user.objectId)
})
