// The MCP endpoint (server/utils/mcp.ts): Streamable HTTP without streams, a JSON-RPC message in and its answer out.
// Bearer only, never the browser's cookie: a token from the OAuth flow (server/utils/oauth.ts) or a native login.
// Without one, a 401 pointing at the OAuth metadata, which is how a client starts signing in. Its 405 and 401 are
// answered here, not thrown: outside /api/, Nitro renders a thrown error as the app's page (a redirect to /login)
// unless the client asks for JSON.
export default defineEventHandler(async (event) => {
  if (event.method !== 'POST') {
    setResponseHeader(event, 'allow', 'POST')
    setResponseStatus(event, 405)
    return { error: 'method_not_allowed' }
  }
  const user = await userFor(bearerToken(event))
  if (!user) {
    setResponseHeader(event, 'www-authenticate', `Bearer resource_metadata="${appOrigin(event)}/.well-known/oauth-protected-resource"`)
    setResponseStatus(event, 401)
    return { error: 'invalid_token' }
  }
  await rateLimit(`mcp:${user.objectId}`, 120, 60)
  const answer = await mcpAnswer(user.objectId, await readBody(event).catch(() => null))
  if (answer) return answer
  setResponseStatus(event, 202)
  return ''
})
