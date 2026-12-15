export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  const o = await getOwned(user.objectId, getRouterParam(event, 'id')!)
  if (!o.file) throw createError({ statusCode: 404, statusMessage: 'Esta nómina no tiene PDF' })
  const res = await payslipPdf(o)
  setResponseHeaders(event, {
    'Content-Type': 'application/pdf',
    'Content-Disposition': `inline; filename="nomina-${o.year}-${o.month}.pdf"; filename*=UTF-8''${encodeURIComponent(o.fileName || `nomina-${o.year}-${o.month}.pdf`)}`,
    'Cache-Control': 'private, max-age=3600'
  })
  return res.body
})
