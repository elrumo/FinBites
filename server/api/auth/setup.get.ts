// What the setup page needs: whether this is the first run, and (for the admin) the stored settings, secrets left out.
export default defineEventHandler(async (event) => {
  const { first, admin } = await setupAccess(event)
  return { first, admin, settings: admin ? publicSettings(await settings()) : null }
})
