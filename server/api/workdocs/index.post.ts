// Upload a work document: multipart `file` (a PDF, or a text file) with `kind` (contrato, retribucion, convenio, otro)
// and `name`; or JSON { kind, name, text }. Only its text is kept (workdocs.ts). → the stored document, without text.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`workdocs:${user.objectId}`, 30, 3600)
  return saveDoc(user.objectId, await readDocUpload(event))
})
