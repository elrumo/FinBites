// One PDF per request (the page uploads several in parallel), which can hold several payslips. Each is read with the
// LLM and goes on the payslip stored for it: one without a PDF (an imported JSON, say) gets it; one that already has
// a PDF is left alone (409 when they all do; replace it by hand from the payslip); else a new payslip.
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
    await assertNewPdf(user.objectId, sha256) // ponytail: again after the minutes-long extraction; a unique (owner, sha256) index if two tabs race within ms
    const stored = await listPayslips(user.objectId) // listed again: parallel uploads saved meanwhile
    const todo = readings.map(data => ({ data, same: sameSlip(stored, data) })).filter(r => !r.same?.hasPdf)
    if (!todo.length) throw createError({ statusCode: 409, statusMessage: `${periodsLabel(readings)} ya ${readings.length > 1 ? 'tienen' : 'tiene'} PDF` })

    const pdf = await storePdf(file, sha256) // once; every payslip in it points at the same file
    const ids: string[] = []
    for (const { data, same } of todo) {
      if (same) await attachPdf(user.objectId, same, data, pdf)
      ids.push(same?.id ?? (await savePayslip(user.objectId, data, pdf)).objectId)
    }
    return Promise.all(ids.map(async id => toPayslip(await getOwned(user.objectId, id))))
  })
})
