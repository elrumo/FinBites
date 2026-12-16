// The memories (shared/utils/memories.ts): the account's, on its Parse user (/api/memories), or (lite) this browser's,
// in localStorage (the demo's under their own key, like its payslips and renta). `keep` takes a list the server already
// stored (the assistant's `memories` events); `change` applies one edit and stores it.
const key = (demo: boolean) => demo ? 'fb:demo:memories' : 'fb:memories'
const read = (demo: boolean) => {
  try { return cleanMemories(JSON.parse(localStorage.getItem(key(demo)) || '[]')) } catch { return [] }
}

export function useMemories(): { memories: Ref<Memory[]>, keep: (ms: Memory[]) => void, change: (c: MemoryChange) => Promise<void> } {
  if (useRuntimeConfig().public.lite) {
    const { demo } = useLocalPayslips()
    const written = useState('memories-written', () => 0) // bumped on each write, so `memories` reads again
    const memories = computed(() => { void written.value; return read(demo.value) })
    const keep = (ms: Memory[]) => {
      localStorage.setItem(key(demo.value), JSON.stringify(cleanMemories(ms)))
      written.value++
    }
    return { memories, keep, change: async c => keep(mergeMemory(memories.value, c)) }
  }
  const { data: memories } = useFetch<Memory[]>('/api/memories', { key: 'memories', default: () => [] })
  const keep = (ms: Memory[]) => { memories.value = ms }
  return {
    memories, keep,
    change: async c => keep(await $fetch<Memory[]>('/api/memories', { method: 'PUT', body: mergeMemory(memories.value, c) }))
  }
}
