// The movement that paid a payslip, picked by hand: { txn: id }, or { txn: null } to leave it to the matching. → as GET.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`deposit:${user.objectId}`, 120, 3600)
  const body = await readBody<{ txn?: unknown }>(event).catch(() => ({} as { txn?: unknown }))
  return depositFor(user.objectId, getRouterParam(event, 'id') || '', { txn: body?.txn ?? null })
})
