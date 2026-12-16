// The company's shares bought (ESPP) or received (RSU) through the payslips, valued at live prices (shared/utils/shares.ts).
// The ticker is a cookie, so the server renders the figures and the assistant (server/utils/ask.ts) knows it too.
// ESPP lots are bought at the plan's discount when the memories have it (esppDiscount).
export function useShares() {
  const { data } = usePayslips()
  const { memories } = useMemories()
  const discount = computed(() => memoryValue(memories.value, 'esppDiscount'))
  const ticker = useCookie<string>('ticker', { default: () => '', maxAge: 60 * 60 * 24 * 365, encode: encodeURIComponent, decode: decodeURIComponent })
  const { data: quote, error, status } = useFetch<Quote | null>('/api/market/quote', { key: 'quote', query: { symbol: ticker }, default: () => null })
  return { ticker, quote, error, status, discount, lots: computed(() => lots(data.value, quote.value, discount.value)) }
}
