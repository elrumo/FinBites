// Every 15 minutes, read the bank connections that are due (each every 6 h, or sooner after a failure). The lock in
// sync() keeps two replicas off the same connection, so every app container can run this.
export default defineNitroPlugin(() => {
  if (!process.env.PARSE_MASTER_KEY || process.env.BANK_SYNC === 'off') return
  let busy = false
  const tick = async () => {
    if (busy) return
    busy = true
    try {
      for (const c of await dueConnections()) await sync(c.userId, c.id).catch(e => console.error('[banking] sync', c.id, e))
    } catch (e) {
      console.error('[banking] scheduler', e)
    } finally {
      busy = false
    }
  }
  setTimeout(tick, 60_000)
  setInterval(tick, 15 * 60_000).unref?.()
})
