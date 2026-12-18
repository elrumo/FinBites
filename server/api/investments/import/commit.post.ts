// Save a preview: { token, account: id | 'new', name? } → { account, inserted, updated, holdings, importId }. Sent as
// multipart with the PDFs again (`file`, several, as the preview), they're kept for Documentos.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`broker-import:${user.objectId}`, 60, 3600)
  if (!String(getHeader(event, 'content-type') || '').startsWith('multipart/')) return commitBrokerImport(user.objectId, await readBody(event) || {})
  const files = await readPdfUploads(event)
  const form = await readMultipartFormData(event)
  const field = (name: string) => form?.find(f => f.name === name)?.data.toString() || ''
  return commitBrokerImport(user.objectId, { token: field('token'), account: field('account'), name: field('name') }, files)
})
