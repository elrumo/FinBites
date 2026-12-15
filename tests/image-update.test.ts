import { expect, test } from 'bun:test'
import { updateCommand, volumeOn } from '../server/utils/update'

const lite = { lite: true, port: '3000', container: '5942140a236e', data: false }

test('the volume on /app/.data, as kiri and Docker show it in mountinfo', () => {
  const info = '155 123 254:0 /volumes/financebites-data/_data /app/.data rw,noatime - ext4 /dev/vda rw\n160 123 0:50 / /proc rw - proc proc rw'
  expect(volumeOn(info, '/app/.data')).toBe('financebites-data')
  expect(volumeOn(info, '/data')).toBeUndefined()
  expect(volumeOn('', '/app/.data')).toBeUndefined()
})

test('lite keeps the same port and its volume', () => {
  const c = updateCommand({ ...lite, port: '8080', volume: 'mine', data: true })
  expect(c).toContain('-p 8080:3000')
  expect(c).toContain('-v mine:/app/.data')
  expect(c).not.toContain('docker cp')
})

test('lite copies a sign-in kept in the container into a volume before removing it', () => {
  const steps = updateCommand({ ...lite, data: true }).split(' && ')
  const copy = steps.findIndex(s => s.startsWith('docker cp 5942140a236e:/app/.data - | docker run --rm -i -v financebites-data:/app/.data'))
  expect(copy).toBeGreaterThan(-1)
  expect(steps.findIndex(s => s === 'docker rm 5942140a236e')).toBeGreaterThan(copy)
  expect(steps.at(-1)).toContain('-v financebites-data:/app/.data')
})

test('lite with nothing in the container starts using a volume', () => {
  expect(updateCommand(lite)).toBe('docker pull elrumo/financebites-lite:latest && docker rm -f 5942140a236e && docker run -d --name financebites -p 3000:3000 --restart unless-stopped -v financebites-data:/app/.data elrumo/financebites-lite:latest')
})

test('the full app updates in place, never removing volumes', () => {
  expect(updateCommand({ ...lite, lite: false })).toBe('docker compose -f oci://docker.io/elrumo/financebites-compose up -d --pull always')
  expect(updateCommand({ ...lite, lite: false, port: '8080' })).toBe('docker compose -f financebites.yml up -d --pull always')
})
