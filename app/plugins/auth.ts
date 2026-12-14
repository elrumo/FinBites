// Know who is signed in before the first page renders (server and client).
export default defineNuxtPlugin(async () => {
  const { loaded, refresh } = useAuth()
  if (!loaded.value) await refresh()
})
