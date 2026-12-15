import { createError, getHeader, getRequestHost, type H3Event } from 'h3'

// The lite image (LITE=1 build): no accounts and no storage. The browser keeps the payslips and sends,
// with each request, its own AI endpoint and key (x-ai-provider, x-ai-url, x-ai-key). These endpoints
// use them for that one request and keep nothing; only a ChatGPT sign-in stays here (see chatgpt.ts).
// The image is meant for your own machine: anyone who reaches it can make it call any URL, so don't
// publish it on the internet.
// bob: public/bob-bridge.mjs, run on the user's machine, answers with their IBM Bob account.
const DEFAULT_URL = { openai: 'https://api.openai.com/v1', anthropic: 'https://api.anthropic.com/v1', litellm: 'http://host.docker.internal:4000', bob: 'http://host.docker.internal:4001' }

export async function liteAi(event: H3Event): Promise<UserAi> {
  const header = getHeader(event, 'x-ai-provider')
  // A custom header: another site's page can't send it, so it can't spend the plan.
  if (header === 'chatgpt') {
    loopback(getRequestHost(event))
    return { provider: 'chatgpt', url: CHATGPT_API, key: await chatgptToken() }
  }
  const kind = header === 'anthropic' || header === 'litellm' || header === 'bob' ? header : 'openai'
  const url = getHeader(event, 'x-ai-url') || ''
  const key = getHeader(event, 'x-ai-key') || ''
  if (!url && !key && kind !== 'litellm' && kind !== 'bob') throw createError({ statusCode: 400, statusMessage: 'Configura tu IA en Ajustes' })
  if (url && !/^https?:\/\/[^/]/i.test(url)) throw createError({ statusCode: 400, statusMessage: 'La URL de tu IA debe empezar por http:// o https://' })
  // LiteLLM's proxy and the Bob bridge speak the OpenAI API.
  return { provider: kind === 'anthropic' ? 'anthropic' : 'openai', url: url || DEFAULT_URL[kind], key }
}
