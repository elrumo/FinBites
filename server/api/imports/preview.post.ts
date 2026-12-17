// A statement read, not stored: its format, the columns found (CSV) or its accounts (Norma 43), the first movements,
// what's wrong with any, and how many the account already has. Same multipart as commit.post.ts.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`import:${user.objectId}`, 120, 3600)
  const s = await readStatement(event, user.objectId)
  return {
    format: s.format, fileName: s.fileName, header: s.header, mapping: s.mapping, accounts: s.accounts, statement: s.statement,
    count: s.rows.length, from: s.from, to: s.to, problems: s.problems, broker: s.broker,
    duplicates: await alreadyThere(user.objectId, s),
    rows: s.rows.slice(0, 50)
  }
})
