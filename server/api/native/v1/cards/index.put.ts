// Replace Resumen's cards: { cards } (null: back to the defaults) → { cards } as stored.
export default defineEventHandler(async (event) => {
  const user = await requireBearer(event)
  const body = await readBody<{ cards?: unknown }>(event).catch(() => ({} as any))
  return { cards: await saveCards(user.objectId, body?.cards ?? null) }
})
