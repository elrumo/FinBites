import { timingSafeEqual } from 'node:crypto'
import { createError, getHeader, type H3Event } from 'h3'

/** Guard a machine-to-machine endpoint with a shared secret in an env var. The endpoint answers 404 until the variable is set, so it is not discoverable when unused. */
export function requireToken(event: H3Event, envName: string) {
  const expected = process.env[envName]
  if (!expected || expected.length < 16) throw createError({ statusCode: 404, statusMessage: 'Not found' })
  const given = (getHeader(event, 'authorization') || '').replace(/^Bearer\s+/i, '')
  const a = Buffer.from(given)
  const b = Buffer.from(expected)
  if (a.length !== b.length || !timingSafeEqual(a, b)) throw createError({ statusCode: 401, statusMessage: 'Invalid token' })
}
