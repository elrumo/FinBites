export type AuthUser = { objectId: string, email: string, username: string, name: string }

// Session state shared by every page. The Parse session lives in an httpOnly
// cookie set by /api/auth/*; the browser only ever sees the user object.
export function useAuth() {
  const user = useState<AuthUser | null>('auth:user', () => null)
  const loaded = useState('auth:loaded', () => false)
  // No account exists yet: every page leads to /setup (first run).
  const setup = useState('auth:setup', () => false)
  const request = useRequestFetch()

  async function refresh() {
    const me = await request<{ user: AuthUser | null, setup?: boolean }>('/api/auth/me').catch(() => ({ user: null, setup: false }))
    user.value = me.user
    setup.value = Boolean(me.setup)
    loaded.value = true
  }

  async function login(email: string, password: string) {
    user.value = (await $fetch<{ user: AuthUser }>('/api/auth/login', { method: 'POST', body: { email, password } })).user
  }

  async function signup(email: string, password: string, name?: string) {
    user.value = (await $fetch<{ user: AuthUser }>('/api/auth/signup', { method: 'POST', body: { email, password, name } })).user
  }

  async function logout() {
    await $fetch('/api/auth/logout', { method: 'POST' }).catch(() => {})
    user.value = null
    // A full reload also drops anything third-party scripts (the support widget) held for this user.
    await reloadNuxtApp({ path: '/', force: true })
  }

  return { user, loaded, setup, refresh, login, signup, logout }
}

/** Message from a failed $fetch, ready to show: the server's, in the person's language (called from handlers, where useI18n works on the client). */
export function errorMessage(e: any): string {
  const { t } = useI18n()
  const message = e?.data?.statusMessage || e?.statusMessage || e?.message
  return message ? serverText(message, t) : t('Algo ha fallado')
}
