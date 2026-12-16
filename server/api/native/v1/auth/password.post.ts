// { current, next } → { token }: Parse ends the account's sessions when its password changes, so the app swaps in this one.
// The account's other devices are signed out (their next request is a 401).
export default defineEventHandler(async (event) => {
  const user = await requireBearer(event)
  return { token: await changePassword(event, user, await readBody(event).catch(() => ({}))) }
})
