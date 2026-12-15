// One PDF per request (the page uploads several in parallel): extract with the LLM, then put the PDF on the
// payslip it belongs to. One already stored for it without a PDF (an imported JSON, say) gets it; one that
// already has a PDF is left alone (409, replace it by hand from the payslip); else a new payslip.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`upload:${user.objectId}`, 500, 3600) // ponytail: a first upload can be years of payslips; caps LLM spend per user
  const { file, model, sha256 } = await readPdfUpload(event)
  await assertNewPdf(user.objectId, sha256)

  const example = (await listPayslips(user.objectId)).findLast(p => p.status === 'ok')
  const data = await extractPayslip(new Uint8Array(file.data), example, model)
  await assertNewPdf(user.objectId, sha256) // ponytail: again after the minutes-long extraction; a unique (owner, sha256) index if two tabs race within ms
  const same = sameSlip(await listPayslips(user.objectId), data) // listed again: parallel uploads saved meanwhile
  if (same?.hasPdf) throw createError({ statusCode: 409, statusMessage: `${periodLabel(data)} ya tiene PDF` })

  const pdf = await storePdf(file, sha256)
  if (same) await attachPdf(user.objectId, same, data, pdf)
  const id = same?.id ?? (await savePayslip(user.objectId, data, pdf)).objectId
  return toPayslip(await getOwned(user.objectId, id))
})
