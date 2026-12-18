// Ask this server's AI about the account's payslips, streamed (server-sent events, see askStream):
// { messages: [{ role, content, files? }], model?, mode?: 'dashboard' | 'widget', ticker? } → events token, reasoning,
// tool, renta (a renta profile it stored), memories (the memories, after it stored one), done, error. `ticker`: the company's shares (the web keeps it in a cookie).
export default defineEventHandler(async (event) => {
  const user = await requireBearer(event)
  requireServerAi()
  await aiRateLimit(user.objectId)
  const body = await readBody<{ messages?: ChatMessage[], model?: string, mode?: string, ticker?: string }>(event).catch(() => ({} as any))
  const renta = { profiles: await listProfiles(user.objectId), save: (p: TaxProfile) => saveProfile(user.objectId, p) }
  const memories = { list: await readMemories(user.objectId), apply: (c: MemoryChange) => changeMemories(user.objectId, c) }
  return askStream(event, user.name || user.email, await listPayslips(user.objectId), body, undefined, renta, memories, await listDocs(user.objectId, true), accountTools(user.objectId))
})
