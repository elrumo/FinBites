import { getHeader, setResponseHeaders, type H3Event } from 'h3'

// Server-sent events from a handler: `return sseStream(event, async (send, signal) => { send('token', {…}) })`.
//
// Built on a plain ReadableStream, not h3's createEventStream: when a client
// walks away h3 leaves a rejected promise unhandled, which exits the process
// under Bun. Bun also closes a connection that sends nothing for 10 s, so a
// heartbeat comment goes out every 8 s (it doubles as the proxy keepalive).
const HEARTBEAT_MS = 8_000

export type SseSend = (type: string, data?: unknown) => void

export function sseStream(event: H3Event, run: (send: SseSend, signal: AbortSignal) => Promise<void>): ReadableStream {
  setResponseHeaders(event, {
    'Content-Type': 'text/event-stream',
    'Cache-Control': 'private, no-cache, no-store, no-transform, must-revalidate',
    Connection: 'keep-alive',
    'X-Accel-Buffering': 'no'
  })
  const encoder = new TextEncoder()
  const abort = new AbortController()
  let heartbeat: ReturnType<typeof setInterval>

  return new ReadableStream({
    async start(controller) {
      const write = (chunk: string) => { try { controller.enqueue(encoder.encode(chunk)) } catch { /* client gone; cancel() cleans up */ } }
      const send: SseSend = (type, data = {}) => write(`event: ${type}\ndata: ${JSON.stringify(data)}\n\n`)
      heartbeat = setInterval(() => write(': ping\n\n'), HEARTBEAT_MS)
      try {
        await run(send, abort.signal)
      } catch (error) {
        if (!abort.signal.aborted) {
          console.error('[sse]', (error as Error).message)
          const { statusMessage, statusCode, data } = error as any
          send('error', { message: statusMessage || 'Something went wrong', statusCode, data })
        }
      } finally {
        clearInterval(heartbeat)
        try { controller.close() } catch { /* already closed */ }
      }
    },
    cancel() {
      clearInterval(heartbeat)
      abort.abort()
    }
  })
}

/**
 * `work`'s result, as JSON; or, when the client accepts text/event-stream, a `step` event for each update of its
 * progress (a minutes-long AI reading, say) and then a `result` event. The client: `postWithProgress` (usePayslips.ts).
 */
export function withProgress<T>(event: H3Event, work: (step: (p: Partial<Progress>) => void) => Promise<T>) {
  if (!getHeader(event, 'accept')?.includes('text/event-stream')) return work(() => {})
  // A client that hangs up (an upload's «Cancelar») stops it at its 'save' step, which every caller sends right
  // before storing: nothing it read is kept. ponytail: the AI reads on until then; pass `signal` to it to stop sooner.
  return sseStream(event, async (send, signal) => send('result', await work((p) => {
    if (p.stage === 'save') signal.throwIfAborted()
    send('step', p)
  })))
}
