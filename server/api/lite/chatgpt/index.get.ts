// Whether this container holds a ChatGPT sign-in (never the tokens).
export default defineEventHandler((event) => {
  loopback(getRequestHost(event))
  return chatgptStatus()
})
