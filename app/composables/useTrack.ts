declare global {
  interface Window { plausible?: (event: string, options?: { props?: Record<string, unknown> }) => void }
}

/** Plausible custom events: `track('signup', { plan: 'pro' })`. A no-op when Plausible is off. */
export const useTrack = () => (event: string, props?: Record<string, unknown>) => {
  if (import.meta.client) window.plausible?.(event, props ? { props } : undefined)
}
