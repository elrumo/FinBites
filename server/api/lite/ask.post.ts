// Ask about the payslips (and renta profiles) the browser sends along (see askStream), with the user's AI.
// The browser stores what guardar_renta and guardar_memoria change, from the stream's `renta` and `memories` events.
export default defineEventHandler(async (event) => {
  const ai = await liteAi(event)
  const body = await readBody<{ messages?: ChatMessage[], model?: string, payslips?: unknown[], renta?: unknown[], memories?: unknown[] }>(event).catch(() => ({} as any))
  const ps = (Array.isArray(body?.payslips) ? body.payslips.slice(0, 1000) : []).flatMap((p: unknown, i: number) => {
    try { return [{ id: String(i), ...checked(clean(p)) }] } catch { return [] }
  })
  return askStream(event, 'quien usa la app', ps, body, ai, { profiles: cleanProfiles(body?.renta) }, { list: cleanMemories(body?.memories) })
})
