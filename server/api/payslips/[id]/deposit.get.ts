// A payslip's deposit in the bank, whether the user picked it, and the money in that may have paid it (depositFor).
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  return depositFor(user.objectId, getRouterParam(event, 'id') || '')
})
