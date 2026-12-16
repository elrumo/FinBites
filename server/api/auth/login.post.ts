export default defineEventHandler(async (event) => {
  const user = await passwordLogin(event, await readBody(event).catch(() => ({})))
  setSession(event, user.sessionToken)
  return { user: serializeUser(user) }
})
