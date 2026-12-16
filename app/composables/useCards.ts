// Resumen's top cards (shared/utils/cards.ts): the account's, on its Parse user (/api/cards), or (lite) this browser's.
// Never changed (null) = DEFAULT_CARDS, so a user who never touched them gets the defaults of each new version.
const KEY = 'fb:cards'

function stored(lite: boolean): Ref<Card[] | null> {
  if (lite) {
    return useState<Card[] | null>('cards', () => {
      try { return JSON.parse(localStorage.getItem(KEY) || 'null') } catch { return null }
    })
  }
  const { data } = useFetch<{ cards: Card[] | null }>('/api/cards', { key: 'cards', default: () => ({ cards: null }) })
  return computed({ get: () => data.value.cards, set: (cards) => { data.value = { cards } } })
}

export function useCards() {
  const { lite } = useRuntimeConfig().public
  const list = stored(lite)
  const cards = computed(() => list.value ?? DEFAULT_CARDS)

  /** null puts the defaults back. */
  async function save(next: Card[] | null) {
    if (!lite) {
      list.value = (await $fetch<{ cards: Card[] | null }>('/api/cards', { method: 'PUT', body: { cards: next } })).cards
      return
    }
    const clean = next && cleanCards(next)
    if (clean) localStorage.setItem(KEY, JSON.stringify(clean))
    else localStorage.removeItem(KEY)
    list.value = clean
  }

  const { data: payslips } = usePayslips()
  const { profiles } = useRenta()
  const { memories } = useMemories()
  /** The AI's card for `prompt` (a change to `card`, if given), worked out on `year`'s data. Not saved. */
  const ask = (body: { prompt: string, card?: Card, year: number, model?: string }) => lite
    ? $fetch<Card>('/api/lite/card', { method: 'POST', headers: aiHeaders(), body: { ...body, payslips: payslips.value, renta: profiles.value, memories: memories.value } })
    : $fetch<Card>('/api/cards/ai', { method: 'POST', body })

  return { cards, save, ask }
}
