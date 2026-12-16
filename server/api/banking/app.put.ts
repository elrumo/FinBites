// The user's own Enable Banking application { appId, key (PEM) }: checked with one call, then the key is sealed.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`bank-app:${user.objectId}`, 10, 3600)
  const app = readApp(await readBody(event))
  await ebAspsps(app, 'ES').catch((e) => { throw createError({ statusCode: 400, statusMessage: `Enable Banking: ${e.message}` }) })
  await saveOwnApp(user.objectId, app)
  return bankingAppInfo(user.objectId)
})
