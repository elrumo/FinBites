// Once a day, from 7:00 UTC (8:00 or 9:00 in Spain), the emails of the recurring payments due soon
// (server/utils/reminders.ts). Checked every hour, so a server that was down at 7 still sends that day; the lock keeps
// two replicas off the same run, and what was sent is kept on each user, so a second run sends nothing again.
export default defineNitroPlugin(() => {
  if (!process.env.PARSE_MASTER_KEY || !mailReady()) return
  let done = ''
  const tick = async () => {
    const now = new Date()
    const today = now.toISOString().slice(0, 10)
    if (done === today || now.getUTCHours() < 7) return
    const sent = await withLock('reminders:email', 30 * 60_000, () => sendDueReminders(today)).catch((e) => { console.error('[reminders]', e); return null })
    if (sent === null) return
    done = today
    if (sent) console.log(`[reminders] ${sent} payments reminded by email`)
  }
  setTimeout(tick, 90_000)
  setInterval(tick, 60 * 60_000).unref?.()
})
