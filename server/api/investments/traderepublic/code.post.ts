// Finish logging in to Trade Republic: waits for the approval in TR's app, or takes { code } from an authenticator.
// → { id } of the connection; its portfolio fills in the background.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  if (!trConfigured()) throw createError({ statusCode: 503, statusMessage: 'Trade Republic no está activado en este servidor' })
  await rateLimit(`tr-code:${user.objectId}`, 10, 3600)
  const code = (await readBody<any>(event))?.code
  if (code != null && code !== '' && !/^\d{4,8}$/.test(String(code))) throw createError({ statusCode: 400, statusMessage: 'Código no válido' })
  return { id: await trLoginComplete(user.objectId, code ? String(code) : undefined) }
})
