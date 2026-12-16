// Resumen's cards: { cards } (null: the defaults, DEFAULT_CARDS in shared/utils/cards.ts).
export default defineEventHandler(async event => ({ cards: await readCards((await requireBearer(event)).objectId) }))
