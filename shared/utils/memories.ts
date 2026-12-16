// Memories: what the user tells the assistant (or writes in Resumen › Memoria) that is worth knowing everywhere: their
// company's plans, their situation, goals, how they like answers. Every AI in the app reads them (the assistant, the
// dashboards, the renta wizard) and the ones with a key (MEMORY_KEYS) feed the app's own figures too: the ESPP
// discount values the shares (shares.ts lots). Stored on the Parse user (field `memories`, server/utils/memories.ts)
// or, in lite, in this browser (app/composables/useMemories.ts).

/** Memories the app's figures use, by key, with what their `value` is. */
export const MEMORY_KEYS = { esppDiscount: 'Descuento del plan ESPP (%)' } as const
export type MemoryKey = keyof typeof MEMORY_KEYS
/** Oldest first. `key` and `value`: one the figures use (MEMORY_KEYS), e.g. { key: 'esppDiscount', value: 15 }. */
export type Memory = { id: string, text: string, key?: MemoryKey, value?: number, updatedAt: string }
/** What the assistant's tool or the page asks for: no `id` adds one (or replaces the one with its `key`); `remove` drops it. */
export type MemoryChange = { id?: string, text?: string, key?: string, value?: number, remove?: boolean }

export const MAX_MEMORIES = 100
const str = (v: unknown, max: number) => String(v ?? '').trim().slice(0, max)
const memoryId = () => Date.now().toString(36) + Math.random().toString(36).slice(2, 8)
const keyOf = (v: unknown): MemoryKey | undefined => typeof v === 'string' && Object.hasOwn(MEMORY_KEYS, v) ? v as MemoryKey : undefined
// ponytail: one range for every key while there's only the ESPP discount; give each key its own when another comes.
const valueOf = (v: unknown) => {
  const n = Math.round(Number(v) * 100) / 100
  return v !== null && v !== '' && Number.isFinite(n) && n >= 0 && n <= 90 ? n : undefined
}

/** Untrusted list (the browser, Parse) → the memories to keep: text required, one per key (the latest), at most MAX_MEMORIES. */
export function cleanMemories(v: unknown): Memory[] {
  const out: Memory[] = []
  for (const m of (Array.isArray(v) ? v : []) as any[]) {
    const text = str(m?.text, 500)
    if (!text) continue
    let key = keyOf(m.key)
    const value = key && valueOf(m.value)
    if (value === undefined) key = undefined
    const id = /^[\w-]{1,32}$/.test(m.id) ? m.id as string : memoryId()
    const updatedAt = typeof m.updatedAt === 'string' && Number.isFinite(Date.parse(m.updatedAt)) ? m.updatedAt : new Date().toISOString()
    const i = out.findIndex(x => x.id === id || (key && x.key === key))
    if (i >= 0) out.splice(i, 1)
    out.push({ id, text, ...(key && { key, value }), updatedAt })
  }
  return out.slice(-MAX_MEMORIES)
}

/** One change applied: `remove` drops `id`; else the one with its `id` (or `key`) is replaced, or it's added at the end. */
export function mergeMemory(ms: Memory[], c: MemoryChange): Memory[] {
  const old = ms.find(m => m.id === c.id) ?? (keyOf(c.key) ? ms.find(m => m.key === c.key) : undefined)
  if (c.remove) return ms.filter(m => m !== old)
  const key = keyOf(c.key) ?? old?.key
  const value = c.value ?? old?.value
  const text = str(c.text, 500) || old?.text || (key && valueOf(value) !== undefined ? `${MEMORY_KEYS[key]}: ${value}` : '')
  const next = { id: old?.id ?? memoryId(), text, key, value, updatedAt: new Date().toISOString() }
  return cleanMemories(old ? ms.map(m => m === old ? next : m) : [...ms, next])
}

/** The value of the memory with `key`, if there is one. */
export const memoryValue = (ms: Memory[], key: MemoryKey) => ms.find(m => m.key === key)?.value
