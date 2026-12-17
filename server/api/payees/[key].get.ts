// A payee's page (a shop, a company or a person, by payeeKey): { payee: payeeHistory, txns: their movements, newest first }.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  const raw = getRouterParam(event, 'key') || ''
  let key = raw
  try { key = decodeURIComponent(raw) } catch {} // a key with a stray % stays as it came
  return payeePageFor(user.objectId, key.slice(0, 80))
})
