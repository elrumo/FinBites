// A new consent for a connection whose permission ran out (or is about to): → { url } of the bank's login.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`bank-connect:${user.objectId}`, 20, 3600)
  const id = getRouterParam(event, 'id')!
  const c = await ownedObject('BankConnection', user.objectId, id, 'Conexión no encontrada')
  return { url: await connect(event, user.objectId, c.institution, id) }
})
