// Load the HelpBites support widget for signed-in users, when HelpBites is configured.
export default defineNuxtPlugin(async () => {
  const cfg = await $fetch<{ enabled: boolean, widget?: boolean, url?: string, projectKey?: string }>('/api/helpbites/config').catch(() => null)
  if (!cfg?.enabled || !cfg.widget) return

  const { user } = useAuth()
  let loaded = false
  watch(user, (u) => {
    if (!u || loaded) return
    loaded = true
    const w = window as any
    w.HelpBites = w.HelpBites || []
    w.HelpBites.push(['init', { getToken: () => $fetch<{ token: string }>('/api/helpbites/token').then(r => r.token) }])
    const script = document.createElement('script')
    script.src = `${cfg.url}/widget.js`
    script.defer = true
    script.dataset.project = cfg.projectKey
    document.head.appendChild(script)
  }, { immediate: true })
})
