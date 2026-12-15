import { createError, getHeader, type H3Event } from 'h3'

// The lite image (LITE=1 build): no accounts and no storage. The browser keeps the payslips and sends,
// with each request, its own AI endpoint and key (x-ai-provider, x-ai-url, x-ai-key). These endpoints
// use them for that one request and keep nothing. The image is meant for your own machine: anyone who
// reaches it can make it call any URL, so don't publish it on the internet.
const DEFAULT_URL = { openai: 'https://api.openai.com/v1', anthropic: 'https://api.anthropic.com/v1' }

export function liteAi(event: H3Event): UserAi {
  const provider = getHeader(event, 'x-ai-provider') === 'anthropic' ? 'anthropic' : 'openai'
  const url = getHeader(event, 'x-ai-url') || ''
  const key = getHeader(event, 'x-ai-key') || ''
  if (!url && !key) throw createError({ statusCode: 400, statusMessage: 'Configura tu IA en Ajustes' })
  if (url && !/^https?:\/\/[^/]/i.test(url)) throw createError({ statusCode: 400, statusMessage: 'La URL de tu IA debe empezar por http:// o https://' })
  return { provider, url: url || DEFAULT_URL[provider], key }
}
