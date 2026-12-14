// Ask about your own payslips: every payslip and yearly summary goes into the system prompt, the answer streams back (SSE).
const MAX_MESSAGES = 20
const MAX_CHARS = 8000

export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`llm:${user.objectId}`, Number(process.env.LLM_RATE_LIMIT_PER_MINUTE) || 20, 60)
  const body = await readBody<{ messages?: ChatMessage[], model?: string }>(event).catch(() => ({} as any))
  const turns = (Array.isArray(body?.messages) ? body.messages.slice(-MAX_MESSAGES) : [])
    .filter((m: any) => (m?.role === 'user' || m?.role === 'assistant') && typeof m.content === 'string')
    .map((m: any) => ({ role: m.role, content: m.content.slice(0, MAX_CHARS) }) as ChatMessage)
  if (turns.at(-1)?.role !== 'user') throw createError({ statusCode: 400, statusMessage: 'Escribe una pregunta' })

  const ps = await listPayslips(user.objectId)
  const years = byYear(ps)
  const summaries = [...years].map(([y, list]) => {
    const { last, taxIn, ...a } = annual(y, list, years.get(y + 1))
    return a
  })
  // ponytail: whole history in the prompt (~1k tokens per payslip); switch to tools/retrieval past a few hundred payslips.
  const system = `Eres el asistente financiero de ${user.name || user.email} en financeBites. Respondes en el idioma de la pregunta, con precisión y brevedad, usando markdown (tablas cuando ayuden). Importes en euros con formato español.
Usa solo estos datos; si algo no está en ellos, dilo. Calcula con cuidado y muestra la operación cuando hagas cuentas. No eres asesor fiscal: las estimaciones de IRPF son orientativas.
Hoy es ${new Date().toISOString().slice(0, 10)}.

Campos de cada nómina: items = [concepto, devengo, deducción]; gross = bruto devengado; ded = deducciones; net = líquido; rate = % retención IRPF; ssacc/taxbaseacc/taxacc = acumulados del año (cotización trabajador, base IRPF, retención IRPF); employer = cotizaciones de la empresa (informativas); pensionMonthly = aportación de la empresa al plan de pensiones.
Resúmenes anuales: salary = bruto salarial dinerario; earned = atribuido al año trabajado (incentivos cobrados el año siguiente incluidos); cats = reparto del bruto (net líquido, tax IRPF, ss Seguridad Social, espp, cps anticipos, kind especie, benefit otros); estimate = estimación de la renta (refund > 0 a devolver, < 0 a pagar).

RESÚMENES ANUALES:
${JSON.stringify(summaries)}

NÓMINAS:
${JSON.stringify(ps.map(({ id, hasPdf, createdAt, fileName, ...p }) => p))}`

  return sseStream(event, async (send, signal) => {
    for await (const delta of llmStream([{ role: 'system', content: system }, ...turns], { model: body.model, signal })) send('token', { delta })
    send('done', { model: resolveModel(body.model) })
  })
})
