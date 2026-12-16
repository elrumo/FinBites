// The assistant's conversations: the account's, in Parse (/api/chats), or (lite) this browser's, in localStorage,
// with their attachments' contents in IndexedDB (localStorage holds ~5 MB, which a few images would fill).
/** An image as a data: URL, or a document's text. `key`: where lite keeps the contents (chatFiles). */
export type Attachment = { name: string, type: string, url?: string, text?: string, key?: string }
/** `steps`: what the assistant did before answering (useLlmStream's Step), kept so a reopened answer still shows it. */
export type Turn = { role: 'user' | 'assistant', content: string, files?: Attachment[], steps?: Step[] }
export type Chat = { id: string, title: string, messages: Turn[], updatedAt?: string }
export type ChatSummary = Omit<Chat, 'messages'>

/** What the assistant can read: images, PDFs with text, and text files. */
export const ATTACHABLE = 'image/*,application/pdf,text/*,.csv,.tsv,.json,.md,.txt'

/**
 * A file attached to a question → what is sent and kept: an image scaled down to 1568 px (the size models read
 * images at) as a JPEG, or the text of a PDF (read here) or a text file. The server checks it again (chats.ts cleanFiles).
 */
export async function readAttachment(file: File): Promise<Attachment> {
  const { t } = useI18n()
  const name = file.name.slice(0, 200)
  if (file.type.startsWith('image/')) {
    const img = await createImageBitmap(file).catch(() => { throw new Error(t('No se puede abrir la imagen {name}', { name })) })
    const scale = Math.min(1, 1568 / Math.max(img.width, img.height))
    const canvas = Object.assign(document.createElement('canvas'), { width: Math.round(img.width * scale), height: Math.round(img.height * scale) })
    const ctx = canvas.getContext('2d')!
    ctx.fillStyle = '#fff' // transparent PNGs: white behind, not black
    ctx.fillRect(0, 0, canvas.width, canvas.height)
    ctx.drawImage(img, 0, 0, canvas.width, canvas.height)
    img.close()
    return { name, type: 'image/jpeg', url: canvas.toDataURL('image/jpeg', 0.85) }
  }
  if (file.type === 'application/pdf' || /\.pdf$/i.test(name)) {
    const { extractText, getDocumentProxy } = await import('unpdf')
    const pdf = await getDocumentProxy(new Uint8Array(await file.arrayBuffer())).catch(() => { throw new Error(t('No se puede abrir {name}', { name })) })
    const { text } = await extractText(pdf, { mergePages: true })
    // ponytail: text only; a scanned PDF could go as page images if people attach those.
    if (!text.trim()) throw new Error(t('{name} no tiene texto legible (¿está escaneado?)', { name }))
    return { name, type: 'application/pdf', text: text.slice(0, 50_000) }
  }
  return { name, type: file.type || 'text/plain', text: (await file.text()).slice(0, 50_000) }
}

const KEY = 'fb:chats' // newest first
const stored = (): Chat[] => {
  try { return JSON.parse(localStorage.getItem(KEY) || '[]') } catch { return [] }
}
const summaries = () => stored().map(({ messages, ...c }) => c)
const newId = () => Date.now().toString(36) + Math.random().toString(36).slice(2, 8)
const filesOf = (c?: Chat) => c?.messages.flatMap(m => m.files || []) || []

/** `list` (shared, newest first) and the operations on one conversation; `save` → its id (a new one has none yet). */
export function useChats() {
  if (useRuntimeConfig().public.lite) {
    const list = useState<ChatSummary[]>('chats', summaries)
    const write = (cs: Chat[]) => {
      localStorage.setItem(KEY, JSON.stringify(cs))
      list.value = summaries()
    }
    return {
      list,
      async get(id: string) {
        const c = stored().find(x => x.id === id)
        for (const f of filesOf(c)) if (f.key) Object.assign(f, await chatFiles('readonly', s => s.get(f.key!)))
        return c ?? null
      },
      async save(c: Chat) {
        const id = c.id || newId()
        for (const f of filesOf(c)) {
          if (f.key) continue // stored with an earlier answer
          const key = `${id}:${newId()}`
          await chatFiles('readwrite', s => s.put({ url: f.url, text: f.text }, key))
          f.key = key
        }
        const messages = c.messages.map(m => m.files ? { ...m, files: m.files.map(({ url, text, ...f }) => f) } : m)
        write([{ ...c, id, messages, updatedAt: new Date().toISOString() }, ...stored().filter(x => x.id !== id)])
        return id
      },
      async remove(id: string) {
        for (const f of filesOf(stored().find(c => c.id === id))) if (f.key) await chatFiles('readwrite', s => s.delete(f.key!))
        write(stored().filter(c => c.id !== id))
      }
    }
  }
  const request = useRequestFetch() // the server render passes the session cookie on
  const { data: list, refresh } = useFetch<ChatSummary[]>('/api/chats', { key: 'chats', default: () => [] })
  return {
    list,
    get: (id: string) => request<Chat>(`/api/chats/${encodeURIComponent(id)}`).catch(() => null),
    async save(c: Chat) {
      const { id } = await $fetch<{ id: string }>('/api/chats', { method: 'POST', body: c })
      await refresh()
      return id
    },
    async remove(id: string) {
      await $fetch(`/api/chats/${encodeURIComponent(id)}`, { method: 'DELETE' })
      await refresh()
    }
  }
}
