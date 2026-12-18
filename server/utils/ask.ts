import type { WorkDoc } from '../../shared/utils/workdocs'
import { createError, getCookie, getHeader, type H3Event } from 'h3'
import { recentFiles } from '../../shared/utils/chat'
import { langOf, languageRule } from '../../shared/utils/i18n'
import { withFiles } from './chats'
import type { ChatMessage, Tool } from './litellm'

// Ask about payslips: every payslip and yearly summary goes into the system prompt (askPrompt.ts, written to cost
// few tokens and to be cached), the answer streams back (SSE). Used by /api/ask (an account's payslips) and
// /api/lite/ask (the ones the browser sends). With the company's ticker (the `ticker` cookie, set in Resumen › Tus
// acciones) its ESPP and RSU lots go in too, valued today, and the model can look up live and past prices and
// exchange rates itself (marketTools). The renta profiles go in too (rentaProfiles): the assistant asks what the
// return needs and keeps it with guardar_renta, which `renta.save` stores (an account's, in Parse) and a `renta`
// event tells the page (lite: the browser stores it). The memories go in too (memoryList): it keeps what it learns
// with guardar_memoria, and a `memories` event sends the page the new list.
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
/** The memories, and how one change is stored (an account's: changeMemories); without `apply`, the list here only (lite). */
type Memories = { list: Memory[], apply?: (c: MemoryChange) => Promise<Memory[]> }

/** The language the AI writes in for this request (shared/utils/i18n.ts). */
export const requestLang = (event: H3Event) => langOf(getCookie(event, 'lang'), getHeader(event, 'accept-language'))

/** What the assistant is told when it can read the user's accounts (mcp.ts accountTools). */
export const ACCOUNTS_RULE = 'CUENTAS Y MOVIMIENTOS: con accounts, transactions, analysis, recurring e investments consultas sus cuentas y saldos, todos sus movimientos (transactions con q busca un comercio o persona por su nombre, aunque el banco lo escriba cortado), lo que gasta e ingresa por categoría y comercio, sus pagos recurrentes y sus inversiones. Úsalas siempre que pregunte por gastos, compras, comercios, ingresos, saldos o suscripciones, de cualquier fecha (from y to): tienes acceso a ellos, nunca digas que no. Enlaza cada movimiento o cuenta que muestres con el id que te dieron: [Mercadona](/movimiento/ID) o [Cuenta nómina](/movimientos?account=ID), en una tabla en el texto (comercio, concepto o cuenta) y nunca en la cifra; sin id, sin enlace.'

/** `docs`: the user's work documents, with their text (workdocs.ts), for buscar_documentos. `accounts`: the tools that read their accounts and movements (an account's: accountTools). */
export function askStream(event: H3Event, who: string, ps: Payslip[], body: { messages?: unknown, model?: string, mode?: string, ticker?: unknown }, ai?: UserAi, renta: Renta = { profiles: [] }, memories: Memories = { list: [] }, docs: WorkDoc[] = [], accounts: Tool[] = []) {
  const turns = askTurns(body?.messages)
  if (turns.at(-1)?.role !== 'user') throw createError({ statusCode: 400, statusMessage: 'Escribe una pregunta' })
  // The web app keeps the ticker in a cookie; the native app sends it with the question.
  const ticker = typeof body?.ticker === 'string' ? body.ticker.slice(0, 20) : getCookie(event, 'ticker')

  return sseStream(event, async (send, signal) => {
    const company = ticker ? await quote(ticker).catch(() => undefined) : undefined
    const system = askSystem({ who, payslips: ps, company, profiles: renta.profiles, memories: memories.list, docs, mode: body?.mode })
    const rule = languageRule(requestLang(event))
    if (rule) system.push({ type: 'text', text: rule.trim() })
    if (accounts.length) system.push({ type: 'text', text: ACCOUNTS_RULE })
    let kept = memories.list
    const remember = memoryTool(async (c) => {
      kept = memories.apply ? await memories.apply(c) : mergeMemory(kept, c)
      send('memories', kept)
      return kept
    })

    // Each tool call and the model's reasoning go to the page too, so the chat shows what it looked up and where from.
    // Long lists (a price history) and texts (the law) go as their length: the page shows the call, not the data.
    const brief = (v: unknown) => JSON.parse(JSON.stringify(v ?? null, (_, x) => Array.isArray(x) && x.length > 20 ? `${x.length} elementos` : typeof x === 'string' && x.length > 2000 ? `${x.length} caracteres` : x))
    const onTool = (call: ToolEvent) => send('tool', { ...call, result: call.result === undefined ? undefined : brief(call.result) })
    const onReasoning = (delta: string) => send('reasoning', { delta })
    for await (const delta of llmStream([{ role: 'system', content: system }, ...turns], { model: body.model, signal, ai, tools: [...marketTools, normativaTool, rentaTool(renta.profiles, async (p) => { await renta.save?.(p); send('renta', p) }), remember, ...(docs.length ? [docsTool(docs)] : []), ...accounts], onTool, onReasoning })) send('token', { delta })
    send('done', { model: ai ? body.model : resolveModel(body.model) })
  })
}
