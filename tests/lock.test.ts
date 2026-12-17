import { expect, test } from 'bun:test'
import { whenFree } from '../server/utils/lock'

test('whenFree: runs again while the lock is taken, and gives up after its tries', async () => {
  let calls = 0
  expect(await whenFree(async () => ++calls < 3 ? null : 'ran', 5, 1)).toBe('ran')
  expect(calls).toBe(3)
  calls = 0
  expect(await whenFree(async () => { calls++; return null }, 4, 1)).toBeNull()
  expect(calls).toBe(4)
  // A run that returns 0 (nothing to change) isn't "taken".
  expect(await whenFree(async () => 0, 3, 1)).toBe(0)
})
