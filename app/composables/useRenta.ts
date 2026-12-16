// The renta profiles (shared/utils/renta.ts), one per fiscal year: the account's, in Parse (/api/renta), or (lite)
// this browser's, in localStorage (the demo's under their own key, like its payslips).
const key = (demo: boolean) => demo ? 'fb:demo:renta' : 'fb:renta'
const read = (demo: boolean) => {
  try { return cleanProfiles(JSON.parse(localStorage.getItem(key(demo)) || '[]')) } catch { return [] }
}
const put = (list: TaxProfile[], p: TaxProfile) => [...list.filter(x => x.year !== p.year), p].sort((a, b) => a.year - b.year)

type Step = (year: number, answer?: string, model?: string) => Promise<TaxProfile>

export function useRenta(): { profiles: Ref<TaxProfile[]>, keep: (p: TaxProfile) => TaxProfile, save: (p: TaxProfile) => Promise<TaxProfile>, step: Step } {
  if (useRuntimeConfig().public.lite) {
    const { data: payslips, demo } = useLocalPayslips()
    const { memories } = useMemories()
    const written = useState('renta-written', () => 0) // bumped on each write, so `profiles` reads again
    const profiles = computed(() => { void written.value; return read(demo.value) })
    const keep = (p: TaxProfile) => {
      localStorage.setItem(key(demo.value), JSON.stringify(put(profiles.value, p)))
      written.value++
      return p
    }
    return {
      profiles, keep, save: async p => keep(p),
      // The server reads with the user's AI and keeps nothing; the payslips, profiles and memories go along.
      step: (year, answer, model) => $fetch<TaxProfile>('/api/lite/renta', {
        method: 'POST', headers: aiHeaders(), body: { year, answer, model, payslips: payslips.value, profiles: profiles.value, memories: memories.value }
      }).then(keep)
    }
  }
  const { data: profiles } = useFetch<TaxProfile[]>('/api/renta', { key: 'renta', default: () => [] })
  /** A profile the server already stored (the wizard's, the assistant's): only the page's copy changes. */
  const keep = (p: TaxProfile) => { profiles.value = put(profiles.value, p); return p }
  return {
    profiles, keep,
    save: p => $fetch<TaxProfile>('/api/renta', { method: 'PUT', body: p }).then(keep),
    step: (year, answer, model) => $fetch<TaxProfile>('/api/renta/wizard', { method: 'POST', body: { year, answer, model } }).then(keep)
  }
}
