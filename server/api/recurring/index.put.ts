// The user's say on one payee: { key (its merchantKey), every: 'week' | 'month' | 'quarter' | 'year' (recurring), null
// (it isn't) or 'auto' (as found), and optionally what counts as it, each changed only when sent: amounts (cents),
// keys (other names of the same merchant), from (YYYY-MM-DD); [] or null takes one away } → the recurring payments again.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`recurring:${user.objectId}`, 120, 3600)
  const body = await readBody<{ key?: unknown, every?: unknown, amounts?: unknown, keys?: unknown, from?: unknown }>(event).catch(() => ({} as { key?: unknown, every?: unknown, amounts?: unknown, keys?: unknown, from?: unknown }))
  const key = String(body?.key ?? '').trim()
  const every = body?.every
  if (!key || key.length > 80) throw createError({ statusCode: 400, statusMessage: 'Falta el comercio' })
  if (!(every === null || ['week', 'month', 'quarter', 'year', 'auto'].includes(String(every)))) throw createError({ statusCode: 400, statusMessage: 'Frecuencia no válida' })
  const what = Object.fromEntries((['amounts', 'keys', 'from'] as const).filter(f => body[f] !== undefined).map(f => [f, body[f]]))
  await setRecurring(user.objectId, key, every as 'week' | 'month' | 'quarter' | 'year' | 'auto' | null, what)
  return recurringFor(user.objectId)
})
