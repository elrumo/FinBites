// Sign in with ChatGPT lands here (the lite image; registered as http://127.0.0.1:<port>/auth/callback).
export default defineEventHandler(async (event) => {
  try {
    return sendRedirect(event, await chatgptCallback(getQuery(event)))
  } catch (e) {
    return sendRedirect(event, `/ajustes?chatgpt=error&why=${encodeURIComponent((e as any)?.statusMessage || (e as any)?.message || "")}`)
  }
})
