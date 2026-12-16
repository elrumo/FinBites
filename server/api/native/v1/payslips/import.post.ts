// Bulk import of payslip data without PDFs: this app's export (an array of payslips) or the original "Mi nómina" JSON.
// Also how the app moves on-device data to a server. Idempotent → { imported, skipped }.
export default defineEventHandler(async (event) => {
  const user = await requireBearer(event)
  await rateLimit(`import:${user.objectId}`, 20, 3600)
  return importPayslips(user.objectId, await readBody<any>(event))
})
