export default defineEventHandler(async (event) => {
  const { user, token } = await createAccount(event, await readBody(event).catch(() => ({})))
  setSession(event, token)
  return { user }
})
