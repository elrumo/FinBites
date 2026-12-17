// Store a work document the app read (PDFKit): { kind, name, text } → the stored document, without text. Or
// multipart `file` (PDF) + `kind` + `name`, read here.
export default defineEventHandler(async (event) => {
  const user = await requireBearer(event)
  await rateLimit(`workdocs:${user.objectId}`, 30, 3600)
  return saveDoc(user.objectId, await readDocUpload(event))
})
