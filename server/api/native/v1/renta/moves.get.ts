// Renta › Lo que dicen tus cuentas for ?year=&ticker=: the year's sales with their gains, dividends and interest, what
// the AI found and the payslips' share lots (rentaMovesFor). `ticker`: the company's shares (the web keeps it in a cookie).
export default defineEventHandler(async (event) => {
  const user = await requireBearer(event)
  const { year, ticker } = getQuery(event)
  return rentaMovesFor(user.objectId, Math.trunc(Number(year)), typeof ticker === 'string' ? ticker.slice(0, 20) : undefined)
})
