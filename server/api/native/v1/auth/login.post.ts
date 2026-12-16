// { email, password } → { user, token }. The app keeps the token in its Keychain and sends it as `Authorization: Bearer`.
export default defineEventHandler(async (event) => {
  const user = await passwordLogin(event, await readBody(event).catch(() => ({})))
  return { user: serializeUser(user), token: user.sessionToken as string }
})
