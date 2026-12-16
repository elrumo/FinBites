// Which Enable Banking application this user's connections use: their own (no key shown) and/or the server's.
export default defineEventHandler(async (event) => bankingAppInfo((await requireUser(event)).objectId))
