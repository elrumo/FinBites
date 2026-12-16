// Disconnect a bank: the consent is revoked at the bank; `?keep=1` keeps its accounts as manual ones, else they go.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  return disconnect(user.objectId, getRouterParam(event, 'id')!, getQuery(event).keep === '1')
})
