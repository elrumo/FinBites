import { expect, test } from 'bun:test'
import { nextSettings, publicSettings } from '../server/utils/settings'

const stored = {
  done: true, admin: 'u1', signup: false,
  ai: { url: 'https://ai.example/v1', key: 'sk-old', model: 'm' },
  s3: { bucket: 'b', region: 'eu-west-1', endpoint: '', accessKey: 'AK', secretKey: 'SK' }
}

test('a blank AI key keeps the stored one only for the same URL', () => {
  expect(nextSettings(stored, { ai: { url: 'https://ai.example/v1/', key: '', model: 'n' } }).ai).toEqual({ url: 'https://ai.example/v1', key: 'sk-old', model: 'n' })
  expect(nextSettings(stored, { ai: { url: 'https://evil.example/v1', key: '', model: 'n' } }).ai!.key).toBe('')
})

test('S3 is optional, keeps its secret for the same access key, and needs bucket and keys', () => {
  const next = nextSettings(stored, { s3: null })
  expect(next.s3).toBeUndefined()
  expect(next.ai).toBeUndefined()
  expect(next.admin).toBe('u1')
  expect(nextSettings(stored, { s3: { bucket: 'b', accessKey: 'AK' } }).s3).toEqual({ bucket: 'b', region: 'us-east-1', endpoint: '', accessKey: 'AK', secretKey: 'SK' })
  expect(() => nextSettings(stored, { s3: { bucket: 'b', accessKey: 'OTHER' } })).toThrow()
  expect(() => nextSettings({}, { s3: { bucket: 'b', accessKey: 'a', secretKey: 's', endpoint: 'ftp://x' } })).toThrow()
})

test('the page never sees a secret', () => {
  expect(JSON.stringify(publicSettings(stored))).not.toMatch(/sk-old|"SK"/)
})
