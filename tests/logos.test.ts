import { expect, test } from 'bun:test'
import { readLogoPick } from '../server/utils/logos'

test('logos: the AI\'s pick counts only when it is one of the results and fairly sure', () => {
  expect(readLogoPick('{"i":0,"confianza":0.9}', 8)).toBe(0)
  expect(readLogoPick('Es Amazon: ```json\n{"i": 3, "confianza": 0.7}\n```', 8)).toBe(3)
  expect(readLogoPick('{"i":2,"confianza":0.6}', 8)).toBeUndefined() // unsure
  expect(readLogoPick('{"i":2}', 8)).toBeUndefined() // no confidence given
  expect(readLogoPick('{"i":null}', 8)).toBeUndefined()
  expect(readLogoPick('{"i":8,"confianza":1}', 8)).toBeUndefined() // not a result
  expect(readLogoPick('{"i":"1","confianza":1}', 8)).toBeUndefined()
  expect(readLogoPick('no sé', 8)).toBeUndefined()
})
