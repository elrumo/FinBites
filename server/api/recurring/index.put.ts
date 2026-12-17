// The user's say on one payee: { key (its merchantKey), every: 'week' | 'month' | 'quarter' | 'year' (recurring), null
// (it isn't) or 'auto' (as found) } → the recurring payments again.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`recurring:${user.objectId}`, 120, 3600)
  const body = await readBody<{ key?: unknown, every?: unknown }>(event).catch(() => ({} as { key?: unknown, every?: unknown }))
  const key = String(body?.key ?? '').trim()
  const every = body?.every
  if (!key || key.length > 80) throw createError({ statusCode: 400, statusMessage: 'Falta el comercio' })
  if (!(every === null || ['week', 'month', 'quarter', 'year', 'auto'].includes(String(every)))) throw createError({ statusCode: 400, statusMessage: 'Frecuencia no válida' })
  await setRecurring(user.objectId, key, every as 'week' | 'month' | 'quarter' | 'year' | 'auto' | null)
  return recurringFor(user.objectId)
})
