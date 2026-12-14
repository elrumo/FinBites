// Optional Plausible analytics: on when NUXT_PUBLIC_PLAUSIBLE_DOMAIN is set (cloud or self-hosted).
export default defineNuxtPlugin(() => {
  const { plausibleDomain, plausibleScriptUrl } = useRuntimeConfig().public
  if (!plausibleDomain) return
  useHead({ script: [{ src: plausibleScriptUrl, defer: true, 'data-domain': plausibleDomain }] })
  if (import.meta.client) {
    const w = window as any
    w.plausible = w.plausible || function (...args: unknown[]) { (w.plausible.q = w.plausible.q || []).push(args) }
  }
})
