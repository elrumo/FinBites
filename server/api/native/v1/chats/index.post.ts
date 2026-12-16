// A new conversation: { title?, messages } → { id, updatedAt }.
export default defineEventHandler(async (event) => {
  const user = await requireBearer(event)
  const body = await readBody<any>(event).catch(() => null)
  return saveChat(user.objectId, { ...body, id: undefined })
})
