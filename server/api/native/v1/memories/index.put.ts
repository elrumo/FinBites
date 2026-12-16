// Replace the memories (one edited, added or removed in the app): [Memory] → as stored. Last write wins.
export default defineEventHandler(async (event) => {
  const user = await requireBearer(event)
  return saveMemories(user.objectId, await readBody(event).catch(() => []))
})
