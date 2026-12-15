// Upload one PDF (multipart): `file`, and either `readings`, a JSON array of the payslips the app read from it on the
// device, or nothing, for this server's AI to read it (`model` picks the model). Each reading goes on the payslip
// stored for it or becomes a new one (saveReadings); status comes from the arithmetic check, never from the app.
// With accept: text/event-stream it streams `step` events while it reads, then `result` (or `error`).
// → the payslips stored or updated.
export default defineEventHandler(async (event) => {
  const user = await requireBearer(event)
  await rateLimit(`upload:${user.objectId}`, 500, 3600)
  const { file, model, field, sha256 } = await readPdfUpload(event)
  const device = field('readings') ? deviceReadings(field('readings')) : undefined
  if (!device) requireServerAi()
  await assertNewPdf(user.objectId, sha256)

  return withProgress(event, async (step) => {
    let readings = device
    if (!readings) {
      const example = (await listPayslips(user.objectId)).findLast(p => p.status === 'ok')
      readings = await extractPayslips(new Uint8Array(file.data), example, model, undefined, step)
    }
    step({ stage: 'save' })
    return (await saveReadings(user.objectId, file, sha256, readings)).map(nativePayslip)
  })
})
