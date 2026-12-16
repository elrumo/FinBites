// The AI writes or changes one Resumen card with the payslips, renta profiles and memories the browser sends and the user's AI
// (see cardAi). Returns the card; the browser stores it.
export default defineEventHandler(async (event) => {
  const ai = await liteAi(event)
  const body = await readBody<{ prompt?: string, card?: unknown, year?: number, model?: string, payslips?: unknown[], renta?: unknown[], memories?: unknown[] }>(event).catch(() => ({} as any))
  const ps = (Array.isArray(body?.payslips) ? body.payslips.slice(0, 1000) : []).flatMap((p: unknown, i: number) => {
    try { return [{ id: String(i), ...checked(clean(p)) }] } catch { return [] }
  })
  return cardAi(ps, cleanProfiles(body?.renta), body, ai, cleanMemories(body?.memories), requestLang(event))
})
