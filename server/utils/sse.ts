import { setResponseHeaders, type H3Event } from 'h3'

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
          send('error', { message: (error as any).statusMessage || 'Something went wrong' })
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
