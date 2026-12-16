// A broker's PDFs read, not stored (multipart, `file` several times): positions, movements, what doesn't add up, how
// many are already stored, and a sealed `token` that commit.post.ts saves without reading them again.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`broker-import:${user.objectId}`, 60, 3600) // each PDF is an AI call
  return previewBrokerImport(user.objectId, await readPdfUploads(event))
})
