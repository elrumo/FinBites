// Start logging in to Trade Republic (unofficial, through the pytr sidecar): { phone, pin } → { countdown, authenticator }.
// The PIN goes to the sidecar for this login only: nothing stores or logs it.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  if (!trConfigured()) throw createError({ statusCode: 503, statusMessage: 'Trade Republic no está activado en este servidor' })
  await rateLimit(`tr-login:${user.objectId}`, 10, 3600)
  const body = await readBody<any>(event)
  const phone = trPhone(String(body?.phone || ''))
  const pin = String(body?.pin || '')
  if (!phone) throw createError({ statusCode: 400, statusMessage: 'Escribe el teléfono con su prefijo (+34…)' })
  if (!/^\d{4}$/.test(pin)) throw createError({ statusCode: 400, statusMessage: 'El PIN de Trade Republic tiene 4 cifras' })
  return trLoginStart(user.objectId, phone, pin)
})
