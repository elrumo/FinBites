import { expect, test } from 'bun:test'
import type { H3Event } from 'h3'
import { assertUnchanged, bearerToken, deviceReadings, signupMode } from '../server/utils/native'

// The native app's API (server/utils/native.ts): its token, its readings and its edits.
const withAuth = (authorization?: string) => ({ node: { req: { headers: authorization ? { authorization } : {} } } }) as unknown as H3Event

test('only a bearer Parse session token signs a native request in', () => {
  expect(bearerToken(withAuth('Bearer r:0123456789abcdef0123456789abcdef'))).toBe('r:0123456789abcdef0123456789abcdef')
  expect(bearerToken(withAuth('bearer r:abcdef123456'))).toBe('r:abcdef123456')
  expect(bearerToken(withAuth('Bearer sk-not-a-session'))).toBe('')
  expect(bearerToken(withAuth('Basic r:abcdef123456'))).toBe('')
  expect(bearerToken(withAuth('Bearer r:abc def'))).toBe('')
  expect(bearerToken(withAuth())).toBe('')
})

test('an edit made on an older version is a 409 that carries the current copy; without a base, last write wins', () => {
  const stored = { id: 'p1', updatedAt: '2026-03-01T10:00:00.000Z' }
  expect(() => assertUnchanged(stored, '2026-03-01T10:00:00Z')).not.toThrow() // the same instant, written differently
  expect(() => assertUnchanged(stored, undefined)).not.toThrow()
  const e: any = (() => { try { assertUnchanged(stored, '2026-02-01T10:00:00.000Z') } catch (e) { return e } })()
  expect(e.statusCode).toBe(409)
  expect(e.data.current).toEqual(stored)
})

test('readings made on the device are cleaned like the AI\'s, and bounded', () => {
  const reading = { year: 2026, month: 3, kind: 'Ordinaria', items: [['Salario base', 3000, 0, 'fixed'], ['IRPF', 0, 600, 'tax'], ['Bad', 'x', 0, 'nope']], employer: [], gross: 3000, ded: 600, net: 2400, rate: 20, status: 'ok', id: 'mine' }
  const [d] = deviceReadings(JSON.stringify([reading]))
  expect(d!.items).toEqual([['Salario base', 3000, 0, 'fixed'], ['IRPF', 0, 600, 'tax'], ['Bad', 0, 0]])
  expect(d).not.toHaveProperty('status') // the server's check decides it
  expect(d).not.toHaveProperty('id')
  expect(() => deviceReadings('not json')).toThrow()
  expect(() => deviceReadings('[]')).toThrow()
  expect(() => deviceReadings(JSON.stringify(Array(51).fill(reading)))).toThrow()
  expect(() => deviceReadings(JSON.stringify([{ ...reading, month: 13 }]))).toThrow()
})

test('sign-ups: open, invite only or closed, as the env says', () => {
  const env = { ...process.env }
  delete process.env.AUTH_ALLOW_SIGNUP
  delete process.env.AUTH_SIGNUP_EMAILS
  expect(signupMode()).toBe('open')
  process.env.AUTH_SIGNUP_EMAILS = 'a@b.es, c@d.es'
  expect(signupMode()).toBe('invite')
  process.env.AUTH_ALLOW_SIGNUP = 'false'
  expect(signupMode()).toBe('closed')
  process.env = env
})
