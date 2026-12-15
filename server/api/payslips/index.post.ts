// One PDF per request (the page uploads several in parallel), which can hold several payslips. Each is read with the
// LLM and goes on the payslip stored for it: one without a PDF (an imported JSON, say) gets it; one that already has
// a PDF is left alone (409 when they all do; replace it by hand from the payslip); else a new payslip (saveReadings).
// Asked with accept: text/event-stream, it streams how far the reading has gone (withProgress).
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`upload:${user.objectId}`, 500, 3600) // ponytail: a first upload can be years of payslips; caps LLM spend per user
  const { file, model, sha256 } = await readPdfUpload(event)
  await assertNewPdf(user.objectId, sha256)

  return withProgress(event, async (step) => {
    const example = (await listPayslips(user.objectId)).findLast(p => p.status === 'ok')
    const readings = await extractPayslips(new Uint8Array(file.data), example, model, undefined, step)
    step({ stage: 'save' })
    return (await saveReadings(user.objectId, file, sha256, readings)).map(toPayslip)
  })
})
