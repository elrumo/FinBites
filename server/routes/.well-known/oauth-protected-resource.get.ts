// OAuth protected resource metadata (RFC 9728): /mcp's 401 points here, and here to the sign-in (oauth-authorization-server).
export default defineEventHandler((event) => {
  const base = appOrigin(event)
  return { resource: `${base}/mcp`, authorization_servers: [base], scopes_supported: ['read'], bearer_methods_supported: ['header'] }
})
