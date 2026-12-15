// "Probar conexión" in setup: the models an OpenAI-compatible endpoint offers (also tells whether the key works).
export default defineEventHandler(async (event) => {
  const { first, admin } = await setupAccess(event)
  if (!first && !admin) throw createError({ statusCode: 403, statusMessage: 'Solo la cuenta administradora' })
  await rateLimit(`setup-models:${clientIp(event)}`, 30, 600)
  const body = await readBody<{ url?: string, key?: string }>(event).catch(() => ({} as any))
  const url = String(body?.url || '').trim().replace(/\/+$/, '')
  if (!/^https?:\/\//i.test(url)) throw createError({ statusCode: 400, statusMessage: 'La URL debe empezar por http:// o https://' })
  // A blank key means the stored one, but only for the URL it was stored for.
  const stored = (await settings()).ai
  const key = String(body?.key || '').trim() || (admin && stored?.url === url ? stored.key : '')
  return { models: await llmModels({ provider: 'openai', url, key }) }
})
