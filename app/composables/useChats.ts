// The assistant's conversations: the account's, in Parse (/api/chats), or (lite) this browser's, in localStorage.
export type Turn = { role: 'user' | 'assistant', content: string }
export type Chat = { id: string, title: string, messages: Turn[], updatedAt?: string }
export type ChatSummary = Omit<Chat, 'messages'>

const KEY = 'fb:chats' // newest first
const stored = (): Chat[] => {
  try { return JSON.parse(localStorage.getItem(KEY) || '[]') } catch { return [] }
}
const summaries = () => stored().map(({ messages, ...c }) => c)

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
      get: async (id: string) => stored().find(c => c.id === id) ?? null,
      async save(c: Chat) {
        const saved = { ...c, id: c.id || Date.now().toString(36) + Math.random().toString(36).slice(2, 8), updatedAt: new Date().toISOString() }
        write([saved, ...stored().filter(x => x.id !== saved.id)])
        return saved.id
      },
      remove: async (id: string) => write(stored().filter(c => c.id !== id))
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
