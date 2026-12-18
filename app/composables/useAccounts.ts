import type { Account, Txn } from '../../shared/utils/money'

export type Connection = {
  id: string, provider: string, status: 'active' | 'error' | 'expired', institution: { name: string, country: string, logo?: string }
  validUntil?: string, lastSyncAt?: string, nextSyncAt?: string, lastError?: string
}
type AccountsData = {
  accounts: Account[], rates: Record<string, number>, netWorth: { total: number, assets: number, debts: number, missing: string[] }
  connections: Connection[], banking: boolean
}

/** The user's accounts and net worth (server/api/accounts), shared by every page. */
export function useAccounts() {
  const { data, status, refresh } = useFetch<AccountsData>('/api/accounts', {
    key: 'accounts',
    default: () => ({ accounts: [], rates: {}, netWorth: { total: 0, assets: 0, debts: 0, missing: [] }, connections: [], banking: false })
  })
  const accounts = computed(() => data.value.accounts)
  const byId = computed(() => new Map(accounts.value.map(a => [a.id, a])))
  return { data, status, refresh, accounts, byId }
}

/** What a movement filter looks like in the URL (the movements page reads and writes it). */
export type TxnFilters = { account?: string, from?: string, to?: string, q?: string, dir?: 'in' | 'out', status?: 'pending', category?: string, import?: string }

/**
 * `eur`: in and out in euros, other currencies at each movement's day's rate (`converted`; `missing`: none to be had),
 * without the money moved between the user's own accounts, which `moved` adds up apart (out negative).
 */
export type TxnPage = {
  items: Txn[], total: number, sums: Record<string, { in: number, out: number }>
  eur?: { in: number, out: number, converted: string[], missing: string[] }
  moved?: { in: number, out: number, count: number, converted: string[], missing: string[] }
}

/** An error from $fetch → the server's message for a toast; without one, `fallback` (translated) or useAuth's. */
export const errorText = (e: any, fallback?: string) =>
  fallback && !(e?.data?.statusMessage || e?.statusMessage || e?.message) ? fallback : errorMessage(e)
