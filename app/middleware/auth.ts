// Protect a page: definePageMeta({ middleware: 'auth' })
export default defineNuxtRouteMiddleware((to) => {
  if (!useAuth().user.value) return navigateTo({ path: '/login', query: { next: to.fullPath } })
})
