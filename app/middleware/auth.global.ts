// Everything but the sign-in pages needs an account.
export default defineNuxtRouteMiddleware((to) => {
  if (to.path === '/login' || to.path === '/signup') return
  if (!useAuth().user.value) return navigateTo({ path: '/login', query: to.path === '/' ? {} : { next: to.fullPath } })
})
