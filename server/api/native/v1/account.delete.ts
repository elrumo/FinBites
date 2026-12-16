// Delete the account and all its data, after checking its password again: { password } → { ok: true } (deleteAccount).
export default defineEventHandler(async (event) => {
  const user = await requireBearer(event)
  const { password } = await readBody<{ password?: string }>(event).catch(() => ({} as any)) || {}
  await passwordLogin(event, { email: user.username || user.email, password })
  await deleteAccount(user)
  return { ok: true }
})
