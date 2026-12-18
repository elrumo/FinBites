// Renta › Lo que dicen tus cuentas for ?year=: its sales with their gains, dividends and interest, what the AI found
// and the payslips' share lots with the security each is (server/utils/renta.ts rentaMovesFor).
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  return rentaMovesFor(user.objectId, Math.trunc(Number(getQuery(event).year)), getCookie(event, 'ticker'))
})
