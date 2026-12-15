import { createError } from 'h3'

// LiteLLM (or any OpenAI-compatible gateway) connector. Reusable anywhere on
// the server:
//   const { text } = await llmChat([{ role: 'user', content: 'Hi' }])
//   for await (const delta of llmStream(messages, { signal })) …
// Env: LITELLM_API_BASE_URL (…/v1), LITELLM_API_KEY, LITELLM_DEFAULT_MODEL.
// Pass `ai` to use someone's own endpoint and key instead (the lite image): an
// OpenAI-compatible API, or Anthropic's Messages API.

export type ChatMessage = { role: 'system' | 'user' | 'assistant', content: string }
export type UserAi = { provider: 'openai' | 'anthropic', url: string, key: string }
export type LlmOptions = { model?: string, temperature?: number, maxTokens?: number, signal?: AbortSignal, ai?: UserAi }

export const llmConfigured = () => Boolean(process.env.LITELLM_API_BASE_URL)

/** Models a caller may ask for. Empty list = only the default, so clients can't pick an expensive model. */
export function resolveModel(requested?: string): string {
  const fallback = process.env.LITELLM_DEFAULT_MODEL || 'gpt-4o-mini'
  const allowed = (process.env.LITELLM_ALLOWED_MODELS || '').split(',').map(m => m.trim()).filter(Boolean)
  return requested && allowed.includes(requested) ? requested : fallback
}

async function call(path: string, o: LlmOptions, body?: Record<string, unknown>): Promise<Response> {
  const base = (o.ai ? o.ai.url : process.env.LITELLM_API_BASE_URL || '').replace(/\/+$/, '')
  if (!base) throw createError({ statusCode: 503, statusMessage: 'LiteLLM is not configured (LITELLM_API_BASE_URL)' })
  const key = o.ai ? o.ai.key : process.env.LITELLM_API_KEY
  const auth = o.ai?.provider === 'anthropic'
    ? { 'anthropic-version': '2023-06-01', ...(key && { 'x-api-key': key }) }
    : key ? { Authorization: `Bearer ${key}` } : {}
  const res = await fetch(`${base}${path}`, {
    method: body ? 'POST' : 'GET',
    headers: { 'Content-Type': 'application/json', ...auth },
    body: body && JSON.stringify(body),
    signal: o.signal ? AbortSignal.any([o.signal, AbortSignal.timeout(300_000)]) : AbortSignal.timeout(300_000)
  }).catch((e) => {
    if (o.signal?.aborted || !o.ai) throw e
    throw createError({ statusCode: 502, statusMessage: `No se pudo conectar con ${base}` })
  })
  if (!res.ok) {
    const detail = (await res.text()).slice(0, 500)
    console.error('[litellm]', res.status, detail)
    // Someone's own endpoint and key: say why it refused (bad key, unknown model…), from its JSON error only.
    let why = ''
    try { why = String(JSON.parse(detail).error?.message || '').slice(0, 200) } catch { /* not JSON */ }
    throw createError({ statusCode: 502, statusMessage: o.ai ? `Tu IA respondió ${res.status}${why ? `: ${why}` : ''}` : 'The AI service rejected the request' })
  }
  return res
}

function post(messages: ChatMessage[], o: LlmOptions, stream: boolean): Promise<Response> {
  if (!o.ai) return call('/chat/completions', o, { model: resolveModel(o.model), messages, stream, temperature: o.temperature, max_tokens: o.maxTokens })
  if (!o.model) throw createError({ statusCode: 400, statusMessage: 'Elige un modelo en Ajustes' })
  if (o.ai.provider === 'anthropic') {
    const system = messages.filter(m => m.role === 'system').map(m => m.content).join('\n\n')
    return call('/messages', o, { model: o.model, system: system || undefined, messages: messages.filter(m => m.role !== 'system'), stream, max_tokens: o.maxTokens || 8192 })
  }
  // ponytail: no temperature or max_tokens for someone's own OpenAI-compatible endpoint; reasoning models
  // reject both (they want max_completion_tokens), and the defaults are fine. Map per model if one needs a cap.
  return call('/chat/completions', o, { model: o.model, messages, stream })
}

/** Model ids the user's own endpoint offers (also tells whether the key works). */
export async function llmModels(ai: UserAi): Promise<string[]> {
  const data = await (await call(ai.provider === 'anthropic' ? '/models?limit=1000' : '/models', { ai })).json() as any
  return (Array.isArray(data?.data) ? data.data : []).map((m: any) => String(m.id)).filter(Boolean).sort()
}

/** One complete answer. */
export async function llmChat(messages: ChatMessage[], options: LlmOptions = {}): Promise<{ text: string, model: string }> {
  const data = await (await post(messages, options, false)).json() as any
  // OpenAI shape, else Anthropic's content blocks.
  const text = data.choices?.[0]?.message?.content ?? (data.content || []).filter((c: any) => c.type === 'text').map((c: any) => c.text).join('')
  return { text: String(text ?? ''), model: String(data.model || resolveModel(options.model)) }
}

/** The answer as it is written: yields each text delta. Pass `signal` to stop the upstream request. */
export async function* llmStream(messages: ChatMessage[], options: LlmOptions = {}): AsyncGenerator<string> {
  const res = await post(messages, options, true)
  const reader = res.body!.pipeThrough(new TextDecoderStream()).getReader()
  let buffer = ''
  try {
    for (;;) {
      const { done, value } = await reader.read()
      if (done) break
      buffer += value
      let newline: number
      while ((newline = buffer.indexOf('\n')) >= 0) {
        const line = buffer.slice(0, newline).trim()
        buffer = buffer.slice(newline + 1)
        if (!line.startsWith('data:')) continue
        const data = line.slice(5).trim()
        if (data === '[DONE]') return
        let event: any
        try { event = JSON.parse(data) } catch { continue } // a partial or keepalive line
        if (event.error) throw createError({ statusCode: 502, statusMessage: String(event.error.message || 'The AI service failed').slice(0, 200) })
        // OpenAI chunks, else Anthropic's content_block_delta events.
        const delta = event.choices?.[0]?.delta?.content ?? (event.delta?.type === 'text_delta' ? event.delta.text : undefined)
        if (delta) yield String(delta)
      }
    }
  } finally {
    reader.cancel().catch(() => {})
  }
}
