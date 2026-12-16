// The renta wizard's next step with the payslips, profiles and memories the browser sends and the user's AI (see rentaStep).
// Returns the new profile; the browser stores it.
export default defineEventHandler(async (event) => {
  const ai = await liteAi(event)
  const body = await readBody<{ year?: number, answer?: string, model?: string, payslips?: unknown[], profiles?: unknown[], memories?: unknown[] }>(event).catch(() => ({} as any))
  const ps = (Array.isArray(body?.payslips) ? body.payslips.slice(0, 1000) : []).flatMap((p: unknown, i: number) => {
    try { return [{ id: String(i), ...checked(clean(p)) }] } catch { return [] }
  })
  return rentaStep(ps, cleanProfiles(body?.profiles), body, ai, cleanMemories(body?.memories), requestLang(event))
})
