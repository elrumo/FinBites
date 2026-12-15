// Replace the account's Resumen cards: { cards } (null: back to the defaults) → { cards } as stored.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  const body = await readBody<{ cards?: unknown }>(event).catch(() => ({} as any))
  return { cards: await saveCards(user.objectId, body?.cards ?? null) }
})
