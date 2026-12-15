// The account's Resumen cards → { cards } (null: never changed, the page shows the defaults).
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  return { cards: await readCards(user.objectId) }
})
