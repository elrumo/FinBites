export type AuthUser = { objectId: string, email: string, username: string, name: string }

// Session state shared by every page. The Parse session lives in an httpOnly
// cookie set by /api/auth/*; the browser only ever sees the user object.
export function useAuth() {
  const user = useState<AuthUser | null>('auth:user', () => null)
  const loaded = useState('auth:loaded', () => false)
  const request = useRequestFetch()

  async function refresh() {
    user.value = (await request<{ user: AuthUser | null }>('/api/auth/me').catch(() => ({ user: null }))).user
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

  return { user, loaded, refresh, login, signup, logout }
}

/** Message from a failed $fetch, ready to show. */
export const errorMessage = (e: any) => e?.data?.statusMessage || e?.statusMessage || e?.message || 'Something went wrong'
