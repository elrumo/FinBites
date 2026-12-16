// Forget the user's own Enable Banking application (connections made with it stop until reconnected).
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await dropOwnApp(user.objectId)
  return bankingAppInfo(user.objectId)
})
