import { createHash, timingSafeEqual } from 'node:crypto'
import { getHeader, setResponseHeader, setResponseStatus } from 'h3'

// One shared login for the whole app (pages, API, assets): HTTP Basic against APP_USER and APP_PASS.
// Off until both are set; with only one set it answers 503 instead of leaving the app open.
// Left open on purpose: the health check and the files a browser fetches without credentials to install the PWA.
// ponytail: no lockout on wrong guesses; use a long APP_PASS and your proxy's rate limit.
const OPEN = new Set(['/api/health', '/manifest.webmanifest', '/sw.js', '/favicon.svg', '/pwa-192.png', '/pwa-512.png', '/robots.txt'])

const digest = (s: string) => createHash('sha256').update(s).digest()
const same = (a: string, b: string) => timingSafeEqual(digest(a), digest(b))

export default defineEventHandler((event) => {
  const { APP_USER: user, APP_PASS: pass } = process.env
  if (!user && !pass) return
  const path = event.path.split('?')[0]!
  if (OPEN.has(path) || path.startsWith('/workbox-')) return
  if (!user || !pass) {
    setResponseStatus(event, 503)
    return 'Set both APP_USER and APP_PASS, or neither.'
  }
  const [name, ...rest] = Buffer.from((getHeader(event, 'authorization') || '').replace(/^Basic\s+/i, ''), 'base64').toString().split(':')
  if (same(name ?? '', user) && same(rest.join(':'), pass)) return
  setResponseHeader(event, 'WWW-Authenticate', 'Basic realm="app", charset="UTF-8"')
  setResponseStatus(event, 401)
  return 'Authentication required'
})
