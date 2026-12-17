// Undo statement imports: `{ account, ids }`, the account they went into and the `importId`s commit.post.ts gave.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  const body = await readBody<{ account?: unknown, ids?: unknown }>(event)
  const ids = Array.isArray(body?.ids) ? body.ids.filter((x): x is string => typeof x === 'string').slice(0, 50) : []
  return undoImports(user.objectId, String(body?.account ?? ''), ids)
})
