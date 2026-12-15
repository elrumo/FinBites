type Turn = { role: 'user' | 'assistant', content: string }

/**
 * Stream an answer from a server-sent-events endpoint (default: the LiteLLM
 * example, /api/llm/chat). POST, so it can't use EventSource; reads the body.
 *   const { text, streaming, error, send, stop } = useLlmStream()
 *   await send({ prompt: 'Hello' })      // `text` fills in as tokens arrive
 */
export function useLlmStream(endpoint = '/api/llm/chat', headers: () => Record<string, string> = () => ({})) {
  const text = ref('')
  const streaming = ref(false)
  const error = ref('')
  let controller: AbortController | null = null

  async function send(payload: { prompt?: string, messages?: Turn[], system?: string, model?: string, payslips?: Payslip[] }): Promise<string> {
    stop()
    text.value = ''
    error.value = ''
    streaming.value = true
    controller = new AbortController()
    try {
      const res = await fetch(endpoint, { method: 'POST', headers: { 'Content-Type': 'application/json', ...headers() }, body: JSON.stringify(payload), signal: controller.signal })
      if (!res.ok || !res.body) throw new Error((await res.json().catch(() => ({}))).statusMessage || `Request failed (${res.status})`)

      const reader = res.body.pipeThrough(new TextDecoderStream()).getReader()
      let buffer = ''
      for (;;) {
        const { done, value } = await reader.read()
        if (done) break
        buffer += value
        let end: number
        while ((end = buffer.indexOf('\n\n')) >= 0) {
          const block = buffer.slice(0, end)
          buffer = buffer.slice(end + 2)
          const type = /^event: (.+)$/m.exec(block)?.[1]
          const data = /^data: (.+)$/m.exec(block)?.[1]
          if (!type || !data) continue // a heartbeat comment
          const parsed = JSON.parse(data)
          if (type === 'token') text.value += parsed.delta
          else if (type === 'error') throw new Error(parsed.message)
        }
      }
    } catch (e: any) {
      if (e?.name !== 'AbortError') error.value = e?.message || 'Something went wrong'
    } finally {
      streaming.value = false
    }
    return text.value
  }

  const stop = () => controller?.abort()
  onScopeDispose(stop)
  return { text, streaming, error, send, stop }
}
