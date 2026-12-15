// The Bob bridge (public/bob-bridge.mjs) for Ajustes: where it answers and how Bob is doing, with its log.
// Tried at the URL in Ajustes, then where it usually is: this container's host (Docker), then this machine.
type Bridge = { url: string, status: 'offline' | 'starting' | 'signing-in' | 'ready' | 'error', error: string, log: { at: string, text: string, error: boolean }[] }
const PLACES = ['http://host.docker.internal:4001', 'http://127.0.0.1:4001']

export default defineEventHandler(async (event): Promise<Bridge> => {
  const set = (getHeader(event, 'x-ai-url') || '').trim().replace(/\/+$/, '')
  const key = getHeader(event, 'x-ai-key') || ''
  const urls = [...new Set([...(/^https?:\/\/[^/]/i.test(set) ? [set] : []), ...PLACES])]
  const found = await Promise.all(urls.map(url => $fetch<Omit<Bridge, 'url'>>(`${url}/status`, { headers: key ? { authorization: `Bearer ${key}` } : {}, timeout: 2000 }).then(
    s => ({ ...s, url }),
    // It answered, but no: a wrong KEY, or a bridge from before /status.
    (e): Bridge | undefined => e.response && { url, status: 'error', log: [], error: e.response.status === 404 ? 'Este puente es de una versión anterior: descárgalo de nuevo (paso 2).' : e.data?.error?.message || e.message }
  )))
  return found.find(b => b && b.status !== 'error') || found.find(b => b) || { url: '', status: 'offline', error: '', log: [] }
})
