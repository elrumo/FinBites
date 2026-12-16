// Everything but the public pages needs an account. Before the first account exists, everything is /setup.
// Signed out, / is the landing page (welcome.vue); any other page asks to sign in and comes back.
const PUBLIC = ['/login', '/signup', '/welcome', '/self-hosting']

export default defineNuxtRouteMiddleware((to) => {
  const { user, setup } = useAuth()
  if (setup.value) return to.path === '/setup' ? undefined : navigateTo('/setup')
  if (PUBLIC.includes(to.path) || to.path.startsWith('/legal/') || user.value) return
  return navigateTo(to.path === '/' ? '/welcome' : { path: '/login', query: { next: to.fullPath } })
})
