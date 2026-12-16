// Read a connection now, with the user there (PSD2 doesn't count these in the 4 background reads a day).
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`bank-refresh:${user.objectId}`, 30, 3600)
  const id = getRouterParam(event, 'id')!
  await ownedObject('BankConnection', user.objectId, id, 'Conexión no encontrada')
  const run = await sync(user.objectId, id, psuOf(event))
  if (!run) throw createError({ statusCode: 409, statusMessage: 'Ya se está actualizando: espera un momento' })
  return run
})
