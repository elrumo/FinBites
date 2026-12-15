// Replace a conversation: { title?, messages, baseUpdatedAt? } → { id, updatedAt } (409 with the current one when it changed since).
export default defineEventHandler(async (event) => {
  const user = await requireBearer(event)
  const id = getRouterParam(event, 'id')!
  const body = await readBody<any>(event).catch(() => null)
  assertUnchanged(await getChat(user.objectId, id), body?.baseUpdatedAt)
  return saveChat(user.objectId, { ...body, id })
})
