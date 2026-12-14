// The signed-in user's HelpBites identity token. The widget calls this whenever it needs a fresh one.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`hb-token:${user.objectId}`, 60, 60)
  setResponseHeader(event, 'Cache-Control', 'no-store')
  return { token: helpbites.mintToken(user) }
})
