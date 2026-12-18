// Ask about your own payslips (see askStream).
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`llm:${user.objectId}`, Number(process.env.LLM_RATE_LIMIT_PER_MINUTE) || 20, 60)
  const body = await readBody<{ messages?: ChatMessage[], model?: string }>(event).catch(() => ({} as any))
  const renta = { profiles: await listProfiles(user.objectId), save: (p: TaxProfile) => saveProfile(user.objectId, p) }
  const memories = { list: await readMemories(user.objectId), apply: (c: MemoryChange) => changeMemories(user.objectId, c) }
  return askStream(event, user.name || user.email, await listPayslips(user.objectId), body, undefined, renta, memories, await listDocs(user.objectId, true), accountTools(user.objectId))
})
