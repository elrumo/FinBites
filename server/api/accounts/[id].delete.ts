// An account and all its movements and balances. One that comes from a bank connection is removed with the
// connection (DELETE /api/banking/connections/:id), which first revokes the bank's consent.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  const id = getRouterParam(event, 'id')!
  const account = await ownedAccount(user.objectId, id)
  if (account.connection) throw createError({ statusCode: 409, statusMessage: 'Esta cuenta es de un banco conectado: desconecta el banco' })
  await lockedOr409(`account:${id}`, 5 * 60_000, () => dropAccount(user.objectId, id))
  return { ok: true }
})
