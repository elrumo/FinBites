// Start connecting a bank: { name, country } of one from /api/banking/institutions → { url } of the bank's own login.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`bank-connect:${user.objectId}`, 20, 3600)
  const body = await readBody<any>(event)
  return { url: await connect(event, user.objectId, { name: String(body?.name || ''), country: String(body?.country || '').toUpperCase() }) }
})
