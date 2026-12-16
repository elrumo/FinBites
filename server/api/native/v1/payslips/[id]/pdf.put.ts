// Replace (or add) one payslip's PDF (multipart, like the upload): `file`, and `readings` from the device or nothing
// for this server's AI. The PDF must hold this payslip's period (422 otherwise; replacePdf). → the payslip.
export default defineEventHandler(async (event) => {
  const user = await requireBearer(event)
  await rateLimit(`upload:${user.objectId}`, 500, 3600)
  const p = toPayslip(await getOwned(user.objectId, getRouterParam(event, 'id')!))
  const { file, model, field, sha256 } = await readPdfUpload(event)
  const device = field('readings') ? deviceReadings(field('readings')) : undefined
  if (!device) requireServerAi()
  await assertNewPdf(user.objectId, sha256, p.id)

  return withProgress(event, async (step) => {
    let readings = device
    if (!readings) {
      const example = (await listPayslips(user.objectId)).findLast(x => x.status === 'ok' && x.id !== p.id)
      readings = await extractPayslips(new Uint8Array(file.data), example, model, undefined, step)
    }
    step({ stage: 'save' })
    return nativePayslip(await replacePdf(user.objectId, p, file, sha256, readings))
  })
})
