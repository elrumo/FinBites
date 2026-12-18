// Reminders of the recurring payments to come (shared/utils/reminders.ts): { app?, email?, all?, days?, keys? }, or one
// payment on or off { key, on } → the recurring payments again, with `reminders`. Emails go in the language of this
// request.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`recurring:${user.objectId}`, 120, 3600)
  return saveReminders(user.objectId, await readBody(event).catch(() => ({})), requestLang(event))
})
