// "Continuar con ChatGPT": off to OpenAI's sign-in, back at /auth/callback. ?new=1 signs in with another account.
export default defineEventHandler(async (event) => {
  try {
    return sendRedirect(event, await chatgptLoginUrl(getRequestHost(event), getQuery(event).new === '1'))
  } catch (e) {
    return sendRedirect(event, `/ajustes?chatgpt=error&why=${encodeURIComponent((e as any)?.statusMessage || (e as any)?.message || "")}`)
  }
})
