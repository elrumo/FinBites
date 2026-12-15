import { createError, getCookie, type H3Event } from 'h3'
import { recentFiles } from '../../shared/utils/chat'
import { withFiles } from './chats'
import type { ChatMessage } from './litellm'

// Ask about payslips: every payslip and yearly summary goes into the system prompt (askPrompt.ts, written to cost
// few tokens and to be cached), the answer streams back (SSE). Used by /api/ask (an account's payslips) and
// /api/lite/ask (the ones the browser sends). With the company's ticker (the `ticker` cookie, set in Resumen › Tus
// acciones) its ESPP and RSU lots go in too, valued today, and the model can look up live and past prices and
// exchange rates itself (marketTools). The renta profiles go in too (rentaProfiles): the assistant asks what the
// return needs and keeps it with guardar_renta, which `renta.save` stores (an account's, in Parse) and a `renta`
// event tells the page (lite: the browser stores it).
const MAX_MESSAGES = 20
const MAX_CHARS = 8000
// Past MAX_MESSAGES the oldest go this many at a time, so the conversation's start, which the provider caches,
// stays the same for a few questions instead of changing at every one.
const DROP_STEP = 6

/** An earlier answer as it goes back to the model: without the code of its Vue components, shown already and most of its length. */
export const pastAnswer = (text: string) => text.replace(/```vue\n[\s\S]*?```/g, '[componente Vue que ya se mostró; su código no se repite aquí]')

/** The conversation as the model gets it: bounded, older answers without component code, older attachments by name (shared/utils/chat.ts). */
export function askTurns(messages: unknown): ChatMessage[] {
  const valid = (Array.isArray(messages) ? messages : []).filter((m: any) => (m?.role === 'user' || m?.role === 'assistant') && typeof m.content === 'string')
  let kept = valid.slice(valid.length > MAX_MESSAGES ? Math.ceil((valid.length - MAX_MESSAGES) / DROP_STEP) * DROP_STEP : 0)
  while (kept[0]?.role === 'assistant') kept = kept.slice(1)
  const latest = kept.findLastIndex((m: any) => m.role === 'assistant')
  return recentFiles(kept).map((m: any, i) => ({
    role: m.role,
    content: withFiles((m.role === 'assistant' && i !== latest ? pastAnswer(m.content) : m.content).slice(0, MAX_CHARS), m.files) // attachments: server/utils/chats.ts
  }) as ChatMessage)
}

type Renta = { profiles: TaxProfile[], save?: (p: TaxProfile) => Promise<unknown> }

export function askStream(event: H3Event, who: string, ps: Payslip[], body: { messages?: unknown, model?: string, mode?: string }, ai?: UserAi, renta: Renta = { profiles: [] }) {
  const turns = askTurns(body?.messages)
  if (turns.at(-1)?.role !== 'user') throw createError({ statusCode: 400, statusMessage: 'Escribe una pregunta' })
  const ticker = getCookie(event, 'ticker')

  return sseStream(event, async (send, signal) => {
    const company = ticker ? await quote(ticker).catch(() => undefined) : undefined
    // ponytail: whole history in the prompt (~250 tokens per payslip, cached); switch to tools/retrieval past a few hundred payslips.
    const system = askPrompt({ who, payslips: ps, profiles: renta.profiles, company, lots: company && lots(ps, company), mode: typeof body?.mode === 'string' ? body.mode : undefined })

    // Each tool call and the model's reasoning go to the page too, so the chat shows what it looked up and where from.
    // Long lists (a price history) and texts (the law) go as their length: the page shows the call, not the data.
    const brief = (v: unknown) => JSON.parse(JSON.stringify(v ?? null, (_, x) => Array.isArray(x) && x.length > 20 ? `${x.length} elementos` : typeof x === 'string' && x.length > 2000 ? `${x.length} caracteres` : x))
    const onTool = (call: ToolEvent) => send('tool', { ...call, result: call.result === undefined ? undefined : brief(call.result) })
    const onReasoning = (delta: string) => send('reasoning', { delta })
    for await (const delta of llmStream([{ role: 'system', content: system }, ...turns], { model: body.model, signal, ai, tools: [...marketTools, normativaTool, rentaTool(renta.profiles, async (p) => { await renta.save?.(p); send('renta', p) })], onTool, onReasoning })) send('token', { delta })
    send('done', { model: ai ? body.model : resolveModel(body.model) })
  })
}
