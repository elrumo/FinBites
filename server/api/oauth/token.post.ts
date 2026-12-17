// The token endpoint: grant_type=authorization_code with its code, redirect_uri and PKCE code_verifier (form or JSON)
// → the access token, a Parse session token (server/utils/oauth.ts).
export default defineEventHandler(async (event) => {
  await rateLimit(`oauth-token:${clientIp(event)}`, 30, 300)
  setResponseHeader(event, 'cache-control', 'no-store')
  const body = await readBody(event).catch(() => ({}))
  if (body?.grant_type !== 'authorization_code') return oauthError(event, 'unsupported_grant_type')
  const grant = openCode(body.code)
  if (!grant || grant.redirect !== body.redirect_uri || !pkceMatches(body.code_verifier, grant.challenge)) return oauthError(event, 'invalid_grant')
  const seconds = grant.expiresAt ? Math.floor((Date.parse(grant.expiresAt) - Date.now()) / 1000) : NaN
  return { access_token: grant.token, token_type: 'Bearer', scope: 'read', ...(seconds > 0 && { expires_in: seconds }) }
})
