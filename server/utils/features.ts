// What this deployment has switched on, decided purely by env vars. The CLI
// (`bun startbites status`) reads the same env, so the two always agree.
export function features() {
  const e = process.env
  return {
    parse: Boolean(e.PARSE_URL && e.PARSE_ID && e.PARSE_MASTER_KEY),
    signup: e.AUTH_ALLOW_SIGNUP !== 'false',
    redis: Boolean(e.REDIS_URL),
    cache: cacheDriverName() !== 'none',
    meilisearch: meiliConfigured(),
    litellm: Boolean(e.LITELLM_API_BASE_URL),
    helpbites: Boolean(e.HELPBITES_URL && e.HELPBITES_PROJECT_KEY),
    plausible: Boolean(e.PLAUSIBLE_DOMAIN || e.NUXT_PUBLIC_PLAUSIBLE_DOMAIN),
    sentry: Boolean(e.SENTRY_DSN),
    semantic: embeddingProvider(),
    role: roleOf('APP') || 'single',
    files: e.PARSE_FILES === 's3' ? 's3' : 'gridfs',
  }
}
