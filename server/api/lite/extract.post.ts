// Read one PDF with the user's AI and return the payslips in it; the browser stores them (and the PDF). Nothing is kept here.
// Fields: file, model, known (comma-separated sha256 of the PDFs the browser has), example (a payslip that added up).
export default defineEventHandler(async (event) => {
  const ai = await liteAi(event)
  const { file, model, field, sha256 } = await readPdfUpload(event)
  if (field('known').split(',').includes(sha256)) throw createError({ statusCode: 409, statusMessage: 'Este PDF ya está subido' })
  let example: ReturnType<typeof clean> | undefined
  try { example = clean(JSON.parse(field('example'))) } catch { /* none, or not a payslip */ }
  return withProgress(event, async step => ({ data: await extractPayslips(new Uint8Array(file.data), example, model, ai, step), sha256 }))
})
