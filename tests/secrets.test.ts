import { expect, test } from 'bun:test'
import { seal, unseal } from '../server/utils/secrets'

test('seal/unseal: round trip, random IVs, tampering and another key fail', () => {
  process.env.PARSE_MASTER_KEY = 'test-master-key'
  const a = seal('-----BEGIN PRIVATE KEY-----\nabc\n')
  expect(a.startsWith('v1:')).toBe(true)
  expect(a).not.toBe(seal('-----BEGIN PRIVATE KEY-----\nabc\n'))
  expect(unseal(a)).toBe('-----BEGIN PRIVATE KEY-----\nabc\n')
  expect(() => unseal(a.slice(0, -2) + (a.endsWith('A') ? 'BB' : 'AA'))).toThrow()
  process.env.PARSE_MASTER_KEY = 'another-key'
  expect(() => unseal(a)).toThrow()
})
