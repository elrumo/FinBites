// OAuth authorization server metadata (RFC 8414): where an MCP client signs in (server/utils/oauth.ts).
export default defineEventHandler((event) => {
  const base = appOrigin(event)
  return {
    issuer: base,
    authorization_endpoint: `${base}/oauth/authorize`,
    token_endpoint: `${base}/api/oauth/token`,
    registration_endpoint: `${base}/api/oauth/register`,
    response_types_supported: ['code'],
    grant_types_supported: ['authorization_code'],
    code_challenge_methods_supported: ['S256'],
    token_endpoint_auth_methods_supported: ['none'],
    scopes_supported: ['read']
  }
})
