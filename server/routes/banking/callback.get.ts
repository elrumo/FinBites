// The bank sends the user back here (register `${APP_URL}/banking/callback` in the Enable Banking app). The first
// read runs in the background; Cuentas shows it arriving.
export default defineEventHandler(async (event) => {
  const user = await currentUser(event)
  // Signed out on the way (another browser?): the consent waits 15 min for a retry from Cuentas.
  if (!user) return sendRedirect(event, '/login?next=%2Fcuentas')
  try {
    const id = await finishConnect(user.objectId, getQuery(event) as Record<string, string>)
    sync(user.objectId, id, psuOf(event)).catch(e => console.error('[banking] first sync', e))
    return sendRedirect(event, '/cuentas?bank=connected')
  } catch (e) {
    return sendRedirect(event, `/cuentas?bank=error&why=${encodeURIComponent((e as any)?.statusMessage || (e as any)?.message || '')}`)
  }
})
