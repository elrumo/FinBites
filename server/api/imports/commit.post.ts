// Store a statement's movements: multipart `file`, `account` (an id, or 'new' with `name`, `type`, `currency` and
// optionally `institution`, its bank's name),
// `mapping` (JSON, CSV only: the columns chosen in the preview), `pick` (Norma 43 with several accounts: its last 4
// digits). Importing the same statement twice adds nothing the second time.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`import:${user.objectId}`, 120, 3600)
  return commitStatement(user.objectId, await readStatement(event, user.objectId))
})
