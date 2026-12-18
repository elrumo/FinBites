// Documentos: every file the user uploaded (shared/utils/documents.ts DocumentItem), newest first.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  return listDocuments(user.objectId)
})
