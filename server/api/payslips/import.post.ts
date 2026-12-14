// Bulk import: the original "Mi nómina" JSON ({ years: { "2025": [ … ] } }) or this app's export (an array).
// Idempotent: a payslip with the same period and amounts is skipped.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`import:${user.objectId}`, 20, 3600)
  const body = await readBody<any>(event)
  const rows: any[] = Array.isArray(body) ? body : Object.values(body?.years || {}).flat()
  if (!rows.length || rows.length > 600) throw createError({ statusCode: 400, statusMessage: 'No hay nóminas en el JSON' })

  const key = (p: { year: number, month: number, gross: number, net: number }) => `${p.year}-${p.month}-${p.gross}-${p.net}`
  const seen = new Set((await listPayslips(user.objectId)).map(key))
  let imported = 0
  for (const row of rows) {
    const data = clean(row)
    if (seen.has(key(data))) continue
    await savePayslip(user.objectId, data)
    seen.add(key(data))
    imported++
  }
  return { imported, skipped: rows.length - imported }
})
