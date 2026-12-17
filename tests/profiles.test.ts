import { expect, test } from 'bun:test'
import { applyPayeeEdit, cleanDomain, cleanPayeeEdit, cleanPayeeProfile, logoUrl, payeeInitials, profileKeys, type PayeeProfile } from '../shared/utils/profiles'

test('profiles: clean input, edits, the keys one page gathers', () => {
  expect([cleanDomain('https://www.Mercadona.es/tienda?x=1'), cleanDomain('netflix.com'), cleanDomain('no es web'), cleanDomain('localhost'), cleanDomain('a..b.com')]).toEqual(['mercadona.es', 'netflix.com', undefined, undefined, undefined])
  expect(cleanPayeeProfile({ key: 'sqrups', name: ' Sqrups ', kind: 'business', domain: 'x', photo: 'data:image/gif;base64,AA', source: 'ai' })).toEqual({ key: 'sqrups', name: 'Sqrups', kind: 'business', source: 'ai' })
  expect(cleanPayeeProfile({ key: 'x' })).toBeUndefined()
  expect(cleanPayeeEdit({ reset: true, name: 'X' })).toEqual({ reset: true })
  expect(cleanPayeeEdit({ name: 'Marcos', kind: 'person', domain: '', photo: 'data:image/jpeg;base64,/9j/AA==', contact: 'Marcos Sánchez' })).toEqual({ name: 'Marcos', kind: 'person', domain: null, photo: 'data:image/jpeg;base64,/9j/AA==', contact: 'Marcos Sánchez' })
  // Unlinking a contact takes its photo; the user's edit wins from then on.
  const marcos: PayeeProfile = { key: 'marcos sanchez', name: 'Marcos', kind: 'person', contact: 'Marcos Sánchez', photo: 'data:image/png;base64,AA==', source: 'ai' }
  expect(applyPayeeEdit(marcos, { contact: null })).toEqual({ key: 'marcos sanchez', name: 'Marcos', kind: 'person', source: 'user' })
  expect(applyPayeeEdit(marcos, { name: 'Marquitos', domain: 'm.es' })).toMatchObject({ name: 'Marquitos', domain: 'm.es', contact: 'Marcos Sánchez', source: 'user' })
  // One page: the same contact (any case), or the same website for a business.
  const ps: PayeeProfile[] = [marcos, { ...marcos, key: 'bizum marcos', contact: 'marcos sánchez' }, { key: 'amzn mktp', name: 'Amazon', kind: 'business', domain: 'amazon.es', source: 'ai' }, { key: 'amazon', name: 'Amazon', kind: 'business', domain: 'amazon.es', source: 'ai' }, { key: 'bar', name: 'Bar', kind: 'business', source: 'ai' }, { key: 'bar 2', name: 'Bar', kind: 'business', source: 'ai' }]
  expect(profileKeys(ps, 'marcos sanchez')).toEqual(['marcos sanchez', 'bizum marcos'])
  expect(profileKeys(ps, 'amazon')).toEqual(['amazon', 'amzn mktp'])
  expect(profileKeys(ps, 'bar')).toEqual(['bar'])
  expect(profileKeys(ps, 'nadie')).toEqual(['nadie'])
  expect(logoUrl('amazon.es', 'pk_1')).toBe('https://img.logo.dev/amazon.es?token=pk_1&size=64&format=png&retina=true&fallback=404')
  expect([payeeInitials('Juan Pérez García'), payeeInitials('Mercadona'), payeeInitials('')]).toEqual(['JP', 'ME', '?'])
})
