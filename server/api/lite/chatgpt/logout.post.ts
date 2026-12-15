export default defineEventHandler((event) => {
  loopback(getRequestHost(event))
  return chatgptLogout()
})
