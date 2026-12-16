// The signed-in user: the app checks its token with this at launch (401: sign in again).
export default defineEventHandler(async event => ({ user: await requireBearer(event) }))
