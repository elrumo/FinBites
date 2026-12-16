// { email, password, name? } → { user, token }, when this server takes sign-ups (GET /api/native/info says how).
export default defineEventHandler(async event => createAccount(event, await readBody(event).catch(() => ({}))))
