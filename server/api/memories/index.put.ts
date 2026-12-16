// Replace the account's memories (the page edits, adds or removes one): [Memory] → as stored.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  return saveMemories(user.objectId, await readBody(event).catch(() => []))
})
