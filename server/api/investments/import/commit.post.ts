// Save a preview: { token, account: id | 'new', name? } → { account, inserted, updated, holdings }.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`broker-import:${user.objectId}`, 60, 3600)
  return commitBrokerImport(user.objectId, await readBody(event) || {})
})
