// Ask about your own payslips (see askStream).
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`llm:${user.objectId}`, Number(process.env.LLM_RATE_LIMIT_PER_MINUTE) || 20, 60)
  const body = await readBody<{ messages?: ChatMessage[], model?: string }>(event).catch(() => ({} as any))
  return askStream(event, user.name || user.email, await listPayslips(user.objectId), body)
})
