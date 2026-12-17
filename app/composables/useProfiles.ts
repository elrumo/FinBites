import { payeeKey, payeeOf } from '../../shared/utils/analysis'
import type { Txn } from '../../shared/utils/money'
import type { PayeeEdit, PayeeProfile } from '../../shared/utils/profiles'

export type ShownProfile = PayeeProfile & { logo?: string }
type Profiles = { profiles: ShownProfile[], pending: number, ai: boolean, logoKey: string, search: boolean }

/**
 * Who each payee is (shared/utils/profiles.ts), shared by every page: its clean name, its logo, a contact's photo (from
 * the iPhone or Mac app). The first time a page asks, the server's AI names the payees nobody named.
 */
export function useProfiles() {
  const { data } = useFetch<Profiles>('/api/profiles', { key: 'profiles', default: () => ({ profiles: [], pending: 0, ai: false, logoKey: '', search: false }) })
  const byKey = computed(() => new Map(data.value.profiles.map(p => [p.key, p])))
  const of = (key?: string) => key ? byKey.value.get(key) : undefined
  const name = (t: Pick<Txn, 'counterparty' | 'description'>) => of(payeeKey(t))?.name || payeeOf(t)

  /** → how many movements it filed, when its categories now go to its movements (`applyAll`). */
  async function edit(key: string, e: PayeeEdit) {
    const { filed, ...rest } = await $fetch<Profiles & { filed?: number }>('/api/profiles', { method: 'PUT', body: { key, ...e } })
    data.value = rest
    return filed
  }

  // Once a session, up to three rounds of 120: what the AI can't name stays as the bank writes it.
  const named = useState('profiles-named', () => false)
  watch(data, async (d) => {
    if (!import.meta.client || named.value || !d.ai || !d.pending) return
    named.value = true
    for (let i = 0; i < 3 && data.value.pending; i++) {
      const r = await $fetch<Profiles & { named: number }>('/api/profiles/name', { method: 'POST', body: {} }).catch(() => null)
      if (!r) return
      data.value = r
      if (!r.named) return
    }
  }, { immediate: true })

  return { data, of, name, edit }
}
