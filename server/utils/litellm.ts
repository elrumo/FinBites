import { createError } from 'h3'

// LiteLLM (or any OpenAI-compatible gateway) connector. Reusable anywhere on
// the server:
//   const { text } = await llmChat([{ role: 'user', content: 'Hi' }])
//   for await (const delta of llmStream(messages, { signal })) …
// Env: LITELLM_API_BASE_URL (…/v1), LITELLM_API_KEY, LITELLM_DEFAULT_MODEL.

export type ChatMessage = { role: 'system' | 'user' | 'assistant', content: string }
export type LlmOptions = { model?: string, temperature?: number, maxTokens?: number, signal?: AbortSignal }

export const llmConfigured = () => Boolean(process.env.LITELLM_API_BASE_URL)

/** Models a caller may ask for. Empty list = only the default, so clients can't pick an expensive model. */
export function resolveModel(requested?: string): string {
  const fallback = process.env.LITELLM_DEFAULT_MODEL || 'gpt-4o-mini'
  const allowed = (process.env.LITELLM_ALLOWED_MODELS || '').split(',').map(m => m.trim()).filter(Boolean)
  return requested && allowed.includes(requested) ? requested : fallback
}

async function post(body: Record<string, unknown>, signal?: AbortSignal): Promise<Response> {
  const base = (process.env.LITELLM_API_BASE_URL || '').replace(/\/+$/, '')
  if (!base) throw createError({ statusCode: 503, statusMessage: 'LiteLLM is not configured (LITELLM_API_BASE_URL)' })
  const res = await fetch(`${base}/chat/completions`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', ...(process.env.LITELLM_API_KEY ? { Authorization: `Bearer ${process.env.LITELLM_API_KEY}` } : {}) },
    body: JSON.stringify(body),
    signal: signal ? AbortSignal.any([signal, AbortSignal.timeout(120_000)]) : AbortSignal.timeout(120_000)
  })
  if (!res.ok) {
    console.error('[litellm]', res.status, (await res.text()).slice(0, 500))
    throw createError({ statusCode: 502, statusMessage: 'The AI service rejected the request' })
  }
  return res
}

const payload = (messages: ChatMessage[], o: LlmOptions, stream: boolean) => ({
  model: resolveModel(o.model), messages, stream, temperature: o.temperature, max_tokens: o.maxTokens
})

/** One complete answer. */
export async function llmChat(messages: ChatMessage[], options: LlmOptions = {}): Promise<{ text: string, model: string }> {
  const data = await (await post(payload(messages, options, false), options.signal)).json() as any
  return { text: String(data.choices?.[0]?.message?.content ?? ''), model: String(data.model || resolveModel(options.model)) }
}

/** The answer as it is written: yields each text delta. Pass `signal` to stop the upstream request. */
export async function* llmStream(messages: ChatMessage[], options: LlmOptions = {}): AsyncGenerator<string> {
  const res = await post(payload(messages, options, true), options.signal)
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
        try {
          const delta = JSON.parse(data).choices?.[0]?.delta?.content
          if (delta) yield String(delta)
        } catch { /* a partial or keepalive line */ }
      }
    }
  } finally {
    reader.cancel().catch(() => {})
  }
}
