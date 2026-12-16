// What this deployment has switched on, decided purely by env vars. The CLI
// (`bun startbites status`) reads the same env, so the two always agree.
export function features() {
  const e = process.env
  return {
    parse: Boolean(e.PARSE_URL && e.PARSE_ID && e.PARSE_MASTER_KEY),
    signup: e.AUTH_ALLOW_SIGNUP !== 'false',
    redis: Boolean(e.REDIS_URL),
    cache: cacheDriverName() !== 'none',
    litellm: Boolean(e.LITELLM_API_BASE_URL),
    traderepublic: Boolean(e.TR_SIDECAR_URL && e.TR_SIDECAR_SECRET),
    role: roleOf('APP') || 'single',
    files: e.PARSE_FILES === 's3' ? 's3' : 'gridfs',
  }
}
