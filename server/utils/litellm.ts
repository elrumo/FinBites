import { createError } from 'h3'

// LiteLLM (or any OpenAI-compatible gateway) connector. Reusable anywhere on
// the server:
//   const { text } = await llmChat([{ role: 'user', content: 'Hi' }])
//   for await (const delta of llmStream(messages, { signal })) …
// Env: LITELLM_API_BASE_URL (…/v1), LITELLM_API_KEY, LITELLM_DEFAULT_MODEL (LITELLM_PAYSLIP_MODEL for payslips).
// Pass `ai` to use someone's own endpoint and key instead (the lite image): an
// OpenAI-compatible API, Anthropic's Messages API, or their ChatGPT plan (see chatgpt.ts).
// Pass `tools` to llmStream to let the model call functions (on every provider); it streams the final answer.

/** Text, or (a user's turn with images or a PDF attached) text and files, as data: URLs. */
export type ChatPart = { type: 'text', text: string } | { type: 'image', url: string } | { type: 'pdf', url: string, name: string }
export type ChatMessage = { role: 'system' | 'user' | 'assistant', content: string | ChatPart[] }
export type UserAi = { provider: 'openai' | 'anthropic' | 'chatgpt', url: string, key: string }
/** A function the model may call: JSON-schema `parameters`; whatever `run` returns goes back to it as JSON. */
export type Tool = { name: string, description: string, parameters: Record<string, unknown>, run: (args: any) => Promise<unknown> }
export type LlmOptions = {
  model?: string, temperature?: number, maxTokens?: number, signal?: AbortSignal, ai?: UserAi
  /** reasoning_effort, sent to the gateway only (its models take it; mimo thinks ~3× less on low). */
  reasoning?: 'low' | 'medium' | 'high'
  tools?: Tool[]
  /** Told of each tool call twice: before it runs, then with its `result` (`{ error }` when it failed). */
  onTool?: (call: ToolEvent) => void
  /** The model's reasoning as it streams, when it sends it (reasoning_content, Anthropic thinking, Responses summaries). */
  onReasoning?: (delta: string) => void
}
export type ToolEvent = { id: string, name: string, args: Record<string, any>, result?: unknown }

export const llmConfigured = () => Boolean(process.env.LITELLM_API_BASE_URL)

// ChatGPT plan usage errors: send the user to where they manage their limits. Else the provider's message.
const PLAN_LIMIT = 'Has llegado al límite de uso de tu plan de ChatGPT: revísalo en chatgpt.com/settings/usage'
const reason = (e: any): string => e?.code === 'subscription_sharing_usage_limit_exceeded' ? PLAN_LIMIT : String(e?.message || e?.code || '').slice(0, 200)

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
    try { const j = JSON.parse(detail); why = reason(j.error) || String(j.detail || '').slice(0, 200) } catch { /* not JSON */ }
    throw createError({ statusCode: 502, statusMessage: o.ai ? `Tu IA respondió ${res.status}${why ? `: ${why}` : ''}` : 'The AI service rejected the request', data: { status: res.status } })
  }
  return res
}

/** `after`: this provider's own items that follow the conversation (tool calls and their results, see `toolTurn`). */
/** Images and PDFs in the shape this provider takes them; text-only messages pass as they are. */
export function withImages(messages: ChatMessage[], provider: UserAi['provider']): ChatMessage[] {
  return messages.map(m => typeof m.content === 'string' ? m : {
    ...m,
    content: m.content.map((p) => {
      if (p.type === 'text') return provider === 'chatgpt' ? { type: 'input_text', text: p.text } : p
      if (p.type === 'pdf') {
        if (provider === 'anthropic') return { type: 'document', source: { type: 'base64', media_type: 'application/pdf', data: p.url.slice(p.url.indexOf(',') + 1) } }
        return provider === 'chatgpt' ? { type: 'input_file', filename: p.name, file_data: p.url } : { type: 'file', file: { filename: p.name, file_data: p.url } }
      }
      if (provider === 'anthropic') return { type: 'image', source: { type: 'base64', media_type: p.url.slice(5, p.url.indexOf(';')), data: p.url.slice(p.url.indexOf(',') + 1) } }
      return provider === 'chatgpt' ? { type: 'input_image', image_url: p.url } : { type: 'image_url', image_url: { url: p.url } }
    }) as any
  })
}

function post(messages: ChatMessage[], o: LlmOptions, stream: boolean, after: unknown[] = []): Promise<Response> {
  messages = withImages(messages, o.ai?.provider || 'openai') // the LiteLLM gateway speaks OpenAI
  const fn = (t: Tool) => ({ name: t.name, description: t.description, parameters: t.parameters })
  const tools = o.tools?.length ? o.tools : undefined
  const openaiTools = tools?.map(t => ({ type: 'function', function: fn(t) }))
  if (!o.ai) return call('/chat/completions', o, { model: resolveModel(o.model), messages: [...messages, ...after], stream, temperature: o.temperature, max_tokens: o.maxTokens, reasoning_effort: o.reasoning, tools: openaiTools })
  if (!o.model) throw createError({ statusCode: 400, statusMessage: 'Elige un modelo en Ajustes' })
  if (o.ai.provider === 'anthropic') {
    const system = messages.filter(m => m.role === 'system').map(m => m.content).join('\n\n')
    return call('/messages', o, {
      model: o.model, system: system || undefined, messages: [...messages.filter(m => m.role !== 'system'), ...after], stream, max_tokens: o.maxTokens || 8192,
      tools: tools?.map(t => ({ name: t.name, description: t.description, input_schema: t.parameters }))
    })
  }
  if (o.ai.provider === 'chatgpt') {
    // The Responses API, as ChatGPT plan usage requires: always streamed, never stored, system text in
    // `instructions` (system items are refused), and no temperature or token cap.
    const instructions = messages.filter(m => m.role === 'system').map(m => m.content).join('\n\n')
    const input = messages.filter(m => m.role !== 'system').map(({ role, content }) => ({ role, content }))
    return call('/responses', o, { model: o.model, instructions: instructions || undefined, input: [...input, ...after], store: false, stream: true, tools: tools?.map(t => ({ type: 'function', ...fn(t) })) })
  }
  // ponytail: no temperature or max_tokens for someone's own OpenAI-compatible endpoint; reasoning models
  // reject both (they want max_completion_tokens), and the defaults are fine. Map per model if one needs a cap.
  return call('/chat/completions', o, { model: o.model, messages: [...messages, ...after], stream, tools: openaiTools })
}

/** Model ids the user's own endpoint offers (also tells whether the key works). */
export async function llmModels(ai: UserAi): Promise<string[]> {
  const data = await (await call(ai.provider === 'anthropic' ? '/models?limit=1000' : '/models', { ai })).json() as any
  // ChatGPT plan: { models: [{ slug, visibility }] }, kept in the order given.
  if (Array.isArray(data?.models)) return data.models.filter((m: any) => m.visibility === 'list').map((m: any) => String(m.slug))
  return (Array.isArray(data?.data) ? data.data : []).map((m: any) => String(m.id)).filter(Boolean).sort()
}

/** One complete answer. */
export async function llmChat(messages: ChatMessage[], options: LlmOptions = {}): Promise<{ text: string, model: string }> {
  if (options.ai?.provider === 'chatgpt') { // only streams
    let text = ''
    for await (const delta of llmStream(messages, options)) text += delta
    return { text, model: options.model! }
  }
  const data = await (await post(messages, options, false)).json() as any
  // OpenAI shape, else Anthropic's content blocks.
  const text = data.choices?.[0]?.message?.content ?? (data.content || []).filter((c: any) => c.type === 'text').map((c: any) => c.text).join('')
  return { text: String(text ?? ''), model: String(data.model || resolveModel(options.model)) }
}

type ToolCall = { id: string, name: string, args: string }

/** The JSON events of a streamed response, until [DONE] or its end. */
async function* events(res: Response): AsyncGenerator<any> {
  const reader = res.body!.pipeThrough(new TextDecoderStream()).getReader()
  let buffer = ''
  try {
    for (;;) {
      const { done, value } = await reader.read()
      if (done) return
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
        yield event
      }
    }
  } finally {
    reader.cancel().catch(() => {})
  }
}

/** The model's tool calls and their results, as this provider wants them in the next request. */
function toolTurn(provider: UserAi['provider'], text: string, calls: (ToolCall & { input: unknown })[], results: string[]): unknown[] {
  if (provider === 'anthropic') return [
    { role: 'assistant', content: [...(text ? [{ type: 'text', text }] : []), ...calls.map(c => ({ type: 'tool_use', id: c.id, name: c.name, input: c.input }))] },
    { role: 'user', content: calls.map((c, i) => ({ type: 'tool_result', tool_use_id: c.id, content: results[i] })) }
  ]
  if (provider === 'chatgpt') return [
    ...(text ? [{ role: 'assistant', content: text }] : []),
    ...calls.flatMap((c, i) => [{ type: 'function_call', call_id: c.id, name: c.name, arguments: c.args }, { type: 'function_call_output', call_id: c.id, output: results[i] }])
  ]
  return [
    { role: 'assistant', content: text || null, tool_calls: calls.map(c => ({ id: c.id, type: 'function', function: { name: c.name, arguments: c.args } })) },
    ...calls.map((c, i) => ({ role: 'tool', tool_call_id: c.id, content: results[i] }))
  ]
}

const MAX_TOOL_ROUNDS = 6

/**
 * The answer as it is written: yields each text delta. Pass `signal` to stop the upstream request. With `tools`,
 * the model's calls run here and their results go back to it, round after round, until it answers.
 */
export async function* llmStream(messages: ChatMessage[], options: LlmOptions = {}): AsyncGenerator<string> {
  const provider = options.ai?.provider || 'openai' // the LiteLLM gateway speaks OpenAI
  const after: unknown[] = []
  for (let round = 0; ; round++) {
    let res: Response
    try {
      res = await post(messages, options, true, after)
    } catch (e) {
      // An endpoint or model without tool support refuses them: ask again without.
      if (round || !options.tools?.length || options.signal?.aborted) throw e
      options = { ...options, tools: undefined }
      res = await post(messages, options, true)
    }
    const calls: ToolCall[] = []
    let text = ''
    let completed = false
    for await (const event of events(res)) {
      // Responses API events (ChatGPT plan): done only at response.completed.
      if (event.type === 'response.completed') { completed = true; break }
      const failed = event.error || (event.type === 'error' && event) || event.response?.error
        || (event.type === 'response.incomplete' && { message: `Respuesta incompleta (${event.response?.incomplete_details?.reason || '?'})` })
      if (failed) throw createError({ statusCode: 502, statusMessage: reason(failed) || 'The AI service failed' })
      // OpenAI chunks, Anthropic's content_block_delta events, or Responses text deltas.
      const delta = event.choices?.[0]?.delta?.content ?? (event.delta?.type === 'text_delta' ? event.delta.text : undefined)
        ?? (event.type === 'response.output_text.delta' ? event.delta : undefined)
      if (delta) {
        text += delta
        yield String(delta)
      }
      const d = event.choices?.[0]?.delta
      const thought = d?.reasoning_content ?? d?.reasoning ?? (event.delta?.type === 'thinking_delta' ? event.delta.thinking : undefined)
        ?? (event.type === 'response.reasoning_summary_text.delta' ? event.delta : undefined)
      if (typeof thought === 'string' && thought) options.onReasoning?.(thought)
      // Tool calls: OpenAI's come in pieces by index, Anthropic's as tool_use blocks, the Responses API's as whole items.
      for (const c of event.choices?.[0]?.delta?.tool_calls || []) {
        const call = calls[c.index ?? 0] ??= { id: '', name: '', args: '' }
        call.id ||= c.id || ''
        call.name ||= c.function?.name || ''
        call.args += c.function?.arguments || ''
      }
      if (event.type === 'content_block_start' && event.content_block?.type === 'tool_use') calls[event.index] = { id: event.content_block.id, name: event.content_block.name, args: '' }
      if (event.delta?.type === 'input_json_delta' && calls[event.index]) calls[event.index]!.args += event.delta.partial_json || ''
      if (event.type === 'response.output_item.done' && event.item?.type === 'function_call') calls.push({ id: event.item.call_id, name: event.item.name, args: event.item.arguments || '' })
    }
    if (provider === 'chatgpt' && !completed) throw createError({ statusCode: 502, statusMessage: 'La respuesta de ChatGPT se cortó' })

    const todo = calls.filter(Boolean).map((c, i) => {
      let input: Record<string, any> = {}
      try { input = JSON.parse(c.args || '{}') } catch { /* the model wrote broken JSON: run with no arguments */ }
      return { ...c, id: c.id || `call_${round}_${i}`, args: c.args || '{}', input }
    })
    if (!todo.length) return
    if (round + 1 >= MAX_TOOL_ROUNDS) {
      yield '\n\n_(Demasiadas consultas seguidas; prueba con una pregunta más concreta.)_'
      return
    }
    const results = await Promise.all(todo.map(async (c) => {
      const tool = options.tools?.find(t => t.name === c.name)
      const call = { id: c.id, name: c.name, args: c.input }
      options.onTool?.(call)
      const out = tool ? await tool.run(c.input).catch((e: any) => ({ error: String(e?.statusMessage || e?.message || e) })) : { error: `No existe la herramienta ${c.name}` }
      options.onTool?.({ ...call, result: out ?? null })
      return JSON.stringify(out)
    }))
    after.push(...toolTurn(provider, text, todo, results))
    if (text) yield '\n\n'
  }
}
