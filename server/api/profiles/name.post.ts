// The server's AI names the payees nobody named yet (120 at a time): { model? } → { named } and GET /api/profiles's answer.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  if (!llmConfigured()) throw createError({ statusCode: 400, statusMessage: 'Este servidor no tiene IA' })
  await rateLimit(`profiles-ai:${user.objectId}`, 20, 3600)
  const body = await readBody<{ model?: unknown }>(event).catch(() => ({} as { model?: unknown }))
  const named = await nameWithAi(user.objectId, typeof body?.model === 'string' ? body.model : undefined)
  return { named, ...await profilesFor(user.objectId) }
})
