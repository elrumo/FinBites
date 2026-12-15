// Bulk import: the original "Mi nómina" JSON ({ years: { "2025": [ … ] } }) or this app's export (an array).
// Idempotent: a payslip with the same period and amounts is skipped (importPayslips).
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`import:${user.objectId}`, 20, 3600)
  return importPayslips(user.objectId, await readBody<any>(event))
})
