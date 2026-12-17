// The consent page (pages/oauth/authorize.vue) once the person answers: { redirect_uri, state, code_challenge,
// code_challenge_method, deny? } → { redirect }, where the browser goes with the code (or access_denied). Allowing
// makes a session of its own for the client (server/utils/oauth.ts).
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  const body = await readBody(event).catch(() => ({}))
  if (!allowedRedirect(body?.redirect_uri)) return oauthError(event, 'invalid_request', 'redirect_uri is not allowed')
  const back = new URL(body.redirect_uri)
  if (typeof body.state === 'string' && body.state) back.searchParams.set('state', body.state)
  if (body.deny) {
    back.searchParams.set('error', 'access_denied')
    return { redirect: back.href }
  }
  if (body.code_challenge_method !== 'S256' || !/^[\w-]{43}$/.test(String(body.code_challenge))) return oauthError(event, 'invalid_request', 'PKCE with S256 is required')
  await rateLimit(`oauth-authorize:${user.objectId}`, 20, 3600)
  const session = await parseRequest<{ sessionToken: string, expiresAt?: { iso: string } }>('/sessions', { method: 'POST', body: {}, sessionToken: sessionToken(event) })
  back.searchParams.set('code', sealCode({ token: session.sessionToken, challenge: body.code_challenge, redirect: body.redirect_uri, expiresAt: session.expiresAt?.iso }))
  return { redirect: back.href }
})
