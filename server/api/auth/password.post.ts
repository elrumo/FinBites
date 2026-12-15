// Change the signed-in user's password. Parse ends every session when a
// password changes, so this signs in again and swaps the cookie (changePassword).
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  setSession(event, await changePassword(event, user, await readBody(event).catch(() => ({}))))
  return { ok: true }
})
