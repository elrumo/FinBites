// Ask about the payslips the browser sends along (see askStream), with the user's AI.
export default defineEventHandler(async (event) => {
  const ai = await liteAi(event)
  const body = await readBody<{ messages?: ChatMessage[], model?: string, payslips?: unknown[] }>(event).catch(() => ({} as any))
  const ps = (Array.isArray(body?.payslips) ? body.payslips.slice(0, 1000) : []).flatMap((p: unknown, i: number) => {
    try { return [{ id: String(i), ...checked(clean(p)) }] } catch { return [] }
  })
  return askStream(event, 'quien usa la app', ps, body, ai)
})
