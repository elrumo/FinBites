type Turn = { role: 'user' | 'assistant', content: string }
/**
 * What the assistant did before (and while) answering, in order: its reasoning, when the model sends it, and each
 * tool call with its arguments and, once it ran, its result. `context` = the data it was given (added by the page).
 */
export type Step =
  | { type: 'reasoning', text: string }
  | { type: 'tool', id: string, name: string, args: Record<string, any>, result?: any }
  | { type: 'context', payslips: { id: string, label: string, file?: string }[], company?: Pick<Quote, 'symbol' | 'name' | 'price' | 'currency' | 'eur' | 'time'> }

/**
 * Stream an answer from a server-sent-events endpoint (default: the LiteLLM
 * example, /api/llm/chat). POST, so it can't use EventSource; reads the body.
 *   const { text, streaming, error, send, stop } = useLlmStream()
 *   await send({ prompt: 'Hello' })      // `text` fills in as tokens arrive
 * `on`: handlers for the endpoint's other events, by name (the assistant's `renta` and `memories`).
 */
export function useLlmStream(endpoint = '/api/llm/chat', headers: () => Record<string, string> = () => ({}), on: Record<string, (data: any) => void> = {}) {
  const { t } = useI18n()
  const text = ref('')
  const streaming = ref(false)
  const error = ref('')
  /** The tool the model is using right now (`tool` events), until its answer goes on. */
  const tool = ref<{ name: string, args: Record<string, any> } | null>(null)
  /** This answer's reasoning and tool calls (`reasoning` and `tool` events), in the order they came. */
  const steps = ref<Step[]>([])
  let controller: AbortController | null = null

  async function send(payload: { prompt?: string, messages?: Turn[], system?: string, model?: string, payslips?: Payslip[], renta?: TaxProfile[], memories?: Memory[], mode?: string }): Promise<string> {
    stop()
    text.value = ''
    error.value = ''
    tool.value = null
    steps.value = []
    streaming.value = true
    controller = new AbortController()
    try {
      const res = await fetch(endpoint, { method: 'POST', headers: { 'Content-Type': 'application/json', ...headers() }, body: JSON.stringify(payload), signal: controller.signal })
      if (!res.ok || !res.body) {
        const message = (await res.json().catch(() => ({}))).statusMessage
        throw new Error(message ? serverText(message, t) : t('Error {status}', { status: res.status }))
      }

      for await (const { type, data: parsed } of sseEvents(res.body)) {
        if (type === 'token') { text.value += parsed.delta; tool.value = null }
        else if (type === 'tool') {
          const known = steps.value.find(x => x.type === 'tool' && x.id === parsed.id)
          if (known) Object.assign(known, { result: parsed.result }) // done: its result
          else steps.value.push({ type: 'tool', ...parsed })
          tool.value = parsed.result === undefined ? parsed : null
        } else if (type === 'reasoning') {
          const last = steps.value.at(-1)
          if (last?.type === 'reasoning') last.text += parsed.delta
          else steps.value.push({ type: 'reasoning', text: parsed.delta })
        }
        else if (type === 'error') throw new Error(serverText(parsed.message || '', t))
        else on[type]?.(parsed)
      }
    } catch (e: any) {
      if (e?.name !== 'AbortError') error.value = e?.message || t('Algo ha fallado')
    } finally {
      streaming.value = false
    }
    return text.value
  }

  const stop = () => controller?.abort()
  onScopeDispose(stop)
  return { text, streaming, error, tool, steps, send, stop }
}

/** The events in a server-sent-events body (server/utils/sse.ts), as they arrive; heartbeat comments are skipped. */
export async function* sseEvents(body: NonNullable<Response['body']>): AsyncGenerator<{ type: string, data: any }> {
  const reader = body.pipeThrough(new TextDecoderStream()).getReader()
  let buffer = ''
  for (;;) {
    const { done, value } = await reader.read()
    if (done) return
    buffer += value
    let end: number
    while ((end = buffer.indexOf('\n\n')) >= 0) {
      const block = buffer.slice(0, end)
      buffer = buffer.slice(end + 2)
      const type = /^event: (.+)$/m.exec(block)?.[1]
      const data = /^data: (.+)$/m.exec(block)?.[1]
      if (type && data) yield { type, data: JSON.parse(data) }
    }
  }
}
