// A position's page (Inversiones › a security): investments.ts holdingPageFor.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  return holdingPageFor(user.objectId, getRouterParam(event, 'id')!)
})
