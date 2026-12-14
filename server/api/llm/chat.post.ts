import type { ChatMessage } from '../../utils/litellm'

// The reference LiteLLM endpoint: POST { prompt } or { messages }, get the
// answer as server-sent events.
//   event: token  data: {"delta":"Hel"}     (many)
//   event: done   data: {"model":"…"}
//   event: error  data: {"message":"…"}
// Signed-in users only unless LLM_PUBLIC=true. Copy this file as the starting
// point for your own AI endpoints; the connector (utils/litellm.ts) is shared.
const MAX_MESSAGES = 20
const MAX_CHARS = 8000

export default defineEventHandler(async (event) => {
  if (!llmConfigured()) throw createError({ statusCode: 503, statusMessage: 'LiteLLM is not configured' })
  let user: { objectId?: string } | null = null
  if (process.env.LLM_PUBLIC !== 'true') user = await requireUser(event)
  await rateLimit(`llm:${user?.objectId || clientIp(event)}`, Number(process.env.LLM_RATE_LIMIT_PER_MINUTE) || 20, 60)

  const body = await readBody<{ prompt?: string, messages?: ChatMessage[], system?: string, model?: string }>(event).catch(() => ({} as any))
  const messages: ChatMessage[] = []
  if (body?.system) messages.push({ role: 'system', content: String(body.system).slice(0, MAX_CHARS) })
  // Clients may send only user/assistant turns; a `system` role from the browser is dropped.
  for (const m of Array.isArray(body?.messages) ? body.messages.slice(-MAX_MESSAGES) : []) {
    if ((m?.role === 'user' || m?.role === 'assistant') && typeof m.content === 'string') messages.push({ role: m.role, content: m.content.slice(0, MAX_CHARS) })
  }
  if (body?.prompt) messages.push({ role: 'user', content: String(body.prompt).slice(0, MAX_CHARS) })
  if (!messages.some(m => m.role === 'user')) throw createError({ statusCode: 400, statusMessage: 'prompt or messages is required' })

  return sseStream(event, async (send, signal) => {
    for await (const delta of llmStream(messages, { model: body.model, signal })) send('token', { delta })
    send('done', { model: resolveModel(body.model) })
  })
})
