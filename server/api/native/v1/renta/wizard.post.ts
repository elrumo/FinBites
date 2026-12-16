// The renta wizard's next step with this server's AI: { year, answer?, model? } → the profile, stored (rentaStep).
export default defineEventHandler(async (event) => {
  const user = await requireBearer(event)
  requireServerAi()
  await aiRateLimit(user.objectId)
  const body = await readBody(event).catch(() => ({}))
  return saveProfile(user.objectId, await rentaStep(await listPayslips(user.objectId), await listProfiles(user.objectId), body, undefined, await readMemories(user.objectId), requestLang(event)))
})
