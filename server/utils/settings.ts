import { createError, type H3Event } from 'h3'
import { parseRequest } from './parse'
import { currentUser } from './session'
import { readApp } from './banking'
import { seal } from './secrets'

// What the first-run setup (/setup) decides instead of .env: the AI connector, optional S3 storage for the
// PDFs, and whether others may sign up. Kept in Parse Config as one master-key-only param, so every app
// replica reads the same values. The AI and sign-up values are copied onto the env names the rest of the
// server already reads (LITELLM_*, AUTH_ALLOW_SIGNUP), and win over .env once setup is done.

export type S3Settings = { bucket: string, region: string, endpoint: string, accessKey: string, secretKey: string }
export type Settings = {
  done?: boolean
  /** objectId of the account made in setup: the only one that may change these later. */
  admin?: string
  signup?: boolean
  ai?: { url: string, key: string, model: string }
  s3?: S3Settings
  /** Enable Banking application for connecting banks; `key` sealed (secrets.ts). */
  banking?: { appId: string, key: string }
}

const TTL = 30_000
let memo: { at: number, value: Settings } | null = null
let setupDone = false

function apply(value: Settings) {
  memo = { at: Date.now(), value }
  if (!value.done) return value
  if (value.ai) Object.assign(process.env, { LITELLM_API_BASE_URL: value.ai.url, LITELLM_API_KEY: value.ai.key, LITELLM_DEFAULT_MODEL: value.ai.model })
  process.env.AUTH_ALLOW_SIGNUP = value.signup ? 'true' : 'false'
  return value
}

/** The stored settings (cached 30 s). */
export async function settings(): Promise<Settings> {
  if (memo && Date.now() - memo.at < TTL) return memo.value
  const { params } = await parseRequest<{ params?: { settings?: Settings } }>('/config', { master: true })
  return apply(params?.settings || {})
}

export async function saveSettings(value: Settings) {
  await parseRequest('/config', { method: 'PUT', master: true, body: { params: { settings: value }, masterKeyOnly: { settings: true } } })
  apply(value)
}

/** True until the first account exists. A deployment that had users before setup existed never needs it. */
export async function setupNeeded(): Promise<boolean> {
  if (setupDone || !process.env.PARSE_MASTER_KEY) return false
  if ((await settings()).done) return !(setupDone = true)
  const { count } = await parseRequest<{ count: number }>('/users?count=1&limit=0', { master: true })
  if (count) setupDone = true
  return !count
}

const text = (v: unknown, max = 500) => String(v ?? '').trim().slice(0, max)

/**
 * The settings a setup form asks for, checked. A blank secret keeps the stored one, but the AI key only while
 * the URL stays the same (it is sent to that URL); S3 secrets never leave this server (requests are signed).
 */
export function nextSettings(current: Settings, body: any): Settings {
  const next: Settings = { ...current, signup: body?.signup === true, ai: undefined, s3: undefined, banking: undefined }
  const url = text(body?.ai?.url).replace(/\/+$/, '')
  if (url) {
    if (!/^https?:\/\/[^\s/]+/i.test(url)) throw createError({ statusCode: 400, statusMessage: 'La URL de la IA debe empezar por http:// o https://' })
    const model = text(body.ai.model, 200)
    if (!model) throw createError({ statusCode: 400, statusMessage: 'Elige el modelo de la IA' })
    next.ai = { url, model, key: text(body.ai.key) || (current.ai?.url === url ? current.ai.key : '') }
  }
  if (body?.s3) {
    const s = body.s3
    const accessKey = text(s.accessKey, 200)
    const s3: S3Settings = {
      bucket: text(s.bucket, 63), region: text(s.region, 50) || 'us-east-1', endpoint: text(s.endpoint).replace(/\/+$/, ''), accessKey,
      secretKey: text(s.secretKey) || (current.s3?.accessKey === accessKey ? current.s3.secretKey : '')
    }
    if (!s3.bucket || !s3.accessKey || !s3.secretKey) throw createError({ statusCode: 400, statusMessage: 'S3 necesita bucket, access key y secret key' })
    if (s3.endpoint && !/^https?:\/\//i.test(s3.endpoint)) throw createError({ statusCode: 400, statusMessage: 'El endpoint de S3 debe empezar por http:// o https://' })
    next.s3 = s3
  }
  // A blank key keeps the stored one for the same application id.
  const appId = text(body?.banking?.appId, 64)
  if (appId) {
    const key = text(body.banking.key, 10_000)
    next.banking = key ? { appId: readApp({ appId, key }).appId, key: seal(key) } : current.banking?.appId === appId ? current.banking : undefined
    if (!next.banking) throw createError({ statusCode: 400, statusMessage: 'Pega la clave privada (.pem) de la aplicación de Enable Banking' })
  }
  return next
}

/** What the setup page may show: no secrets, only whether one is stored. */
export const publicSettings = (s: Settings) => ({
  signup: Boolean(s.signup),
  ai: s.ai ? { url: s.ai.url, model: s.ai.model, hasKey: Boolean(s.ai.key) } : null,
  s3: s.s3 ? { bucket: s.s3.bucket, region: s.s3.region, endpoint: s.s3.endpoint, accessKey: s.s3.accessKey, hasSecret: Boolean(s.s3.secretKey) } : null,
  banking: s.banking ? { appId: s.banking.appId, hasKey: true } : null
})

/** A client for the S3 bucket chosen in setup, or null when PDFs go to Parse. */
export function s3Client(s: S3Settings | undefined) {
  if (!s) return null
  // ponytail: Bun's built-in S3 client, so production (Bun) needs no SDK; `nuxt dev` runs on Node, where S3 is off.
  if (!globalThis.Bun) throw createError({ statusCode: 501, statusMessage: 'S3 needs the Bun runtime' })
  return new Bun.S3Client({ bucket: s.bucket, region: s.region, endpoint: s.endpoint || undefined, accessKeyId: s.accessKey, secretAccessKey: s.secretKey })
}

/** Write and delete a small object, so a wrong bucket or key fails in setup instead of on the first upload. */
export async function checkS3(s: S3Settings) {
  const client = s3Client(s)!
  try {
    await client.write('financebites-check.txt', 'ok')
    await client.delete('financebites-check.txt')
  } catch (e: any) {
    throw createError({ statusCode: 400, statusMessage: `S3: ${String(e?.message || e).slice(0, 200)}` })
  }
}

/** Who may use /setup: anyone while no account exists (the first visitor makes the admin), then only the admin. */
export async function setupAccess(event: H3Event) {
  if (await setupNeeded()) return { first: true, admin: false }
  const user = await currentUser(event)
  return { first: false, admin: Boolean(user && user.objectId === (await settings()).admin) }
}
