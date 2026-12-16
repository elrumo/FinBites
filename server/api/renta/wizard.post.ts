// The renta wizard's next step for one year: { year, answer?, model? } → the profile, stored (see rentaStep).
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`llm:${user.objectId}`, Number(process.env.LLM_RATE_LIMIT_PER_MINUTE) || 20, 60)
  const body = await readBody(event).catch(() => ({}))
  const p = await rentaStep(await listPayslips(user.objectId), await listProfiles(user.objectId), body, undefined, await readMemories(user.objectId), requestLang(event))
  return saveProfile(user.objectId, p)
})
