// Everything but the sign-in pages needs an account. Before the first account exists, everything is /setup.
export default defineNuxtRouteMiddleware((to) => {
  const { user, setup } = useAuth()
  if (setup.value) return to.path === '/setup' ? undefined : navigateTo('/setup')
  if (to.path === '/login' || to.path === '/signup') return
  if (!user.value) return navigateTo({ path: '/login', query: to.path === '/' ? {} : { next: to.fullPath } })
})
