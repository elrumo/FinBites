// Dynamic client registration (RFC 7591), which MCP clients do before signing in. Nothing is stored: a client is
// public (PKCE, no secret) and what matters, where its code may go, is checked on every authorization.
export default defineEventHandler(async (event) => {
  await rateLimit(`oauth-register:${clientIp(event)}`, 20, 3600)
  const body = await readBody(event).catch(() => ({}))
  const uris = Array.isArray(body?.redirect_uris) ? body.redirect_uris : []
  if (!uris.length || !uris.every(allowedRedirect)) return oauthError(event, 'invalid_redirect_uri', 'Only http://localhost and Claude\'s callback are allowed')
  setResponseStatus(event, 201)
  return {
    client_id: `finbites-${crypto.randomUUID()}`,
    client_name: String(body.client_name || '').slice(0, 100) || undefined,
    redirect_uris: uris,
    grant_types: ['authorization_code'],
    response_types: ['code'],
    token_endpoint_auth_method: 'none'
  }
})
