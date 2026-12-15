// The payslip's PDF (404 when it has none). The app keeps a copy, so the response may be cached privately.
export default defineEventHandler(async (event) => {
  const user = await requireBearer(event)
  const o = await getOwned(user.objectId, getRouterParam(event, 'id')!)
  const res = await payslipPdf(o)
  setResponseHeaders(event, {
    'Content-Type': 'application/pdf',
    'Content-Disposition': `inline; filename="nomina-${o.year}-${o.month}.pdf"; filename*=UTF-8''${encodeURIComponent(o.fileName || `nomina-${o.year}-${o.month}.pdf`)}`,
    'Cache-Control': 'private, max-age=3600',
    ...(o.sha256 && { ETag: `"${o.sha256}"` })
  })
  return res.body
})
