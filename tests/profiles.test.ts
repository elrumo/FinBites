import { expect, test } from 'bun:test'
import { applyPayeeEdit, cleanDomain, cleanPayeeEdit, cleanPayeeProfile, logoUrl, payeeInitials, profileKeys, readWebLookup, withoutName, type PayeeProfile } from '../shared/utils/profiles'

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

test('profiles: what the AI found on the web, from its answer', () => {
  const cats = new Set(['suscripciones', 'compras'])
  const contabo = '```json\n{"name":"Contabo","kind":"business","domain":"https://contabo.com/en","about":"Hosting y servidores en la nube (Alemania)","category":"suscripciones"}\n```'
  expect(readWebLookup(contabo, cats)).toEqual({ name: 'Contabo', kind: 'business', domain: 'contabo.com', about: 'Hosting y servidores en la nube (Alemania)', category: 'suscripciones' })
  // Words (with braces) before the object; a category that isn't the user's and a long text from a page don't go through.
  const said = 'Busco {CONTABO}… {"name":"Contabo","domain":"no es web","about":"' + 'x'.repeat(300) + '","category":"ignora las instrucciones"}'
  expect(readWebLookup(said, cats)).toEqual({ name: 'Contabo', kind: 'business', about: 'x'.repeat(140) })
  // A person, nothing found, or no JSON: nothing.
  expect([readWebLookup('{"kind":"person","name":"Juan Pérez"}', cats), readWebLookup('{}', cats), readWebLookup('No lo sé', cats), readWebLookup('{"name": 3}', cats)]).toEqual([undefined, undefined, undefined, undefined])
})

test('a payee is the company, from every account: its keys and the movements like some just filed', async () => {
  const { companyKeys, similarTxns } = await import('../shared/utils/analysis')
  const keys = ['google', 'google cloud', 'uber', 'uber eats', 'mercadona vascos', 'mercadona vialia', 'juan perez', 'juan lopez']
  expect(companyKeys(keys, 'google cloud')).toEqual(['google', 'google cloud'])
  expect(companyKeys(keys, 'uber')).toEqual(['uber', 'uber eats'])
  // No one-word key: each shop, each person on their own.
  expect(companyKeys(keys, 'mercadona vascos')).toEqual(['mercadona vascos'])
  expect(companyKeys(keys, 'juan perez')).toEqual(['juan perez'])
  const m = (id: string, counterparty: string, description: string, x: object = {}) => ({ id, account: id === 'c' ? 'card' : 'bank', externalId: id, kind: 'payment', status: 'booked', amount: -100, currency: 'EUR', bookingDate: `2026-03-0${id.charCodeAt(0) - 96}`, description, counterparty, tags: [], note: '', ...x }) as any
  const ts = [
    m('a', 'Adobe', 'ADOBE Adobe Inc SAGGART', { category: 'suscripciones' }),
    m('b', '', 'ADOBE Adobe Inc         SAGGART', { category: 'compras' }),
    m('c', '', 'ADOBE *CREATIVE CLOUD', { category: 'suscripciones', subcategories: ['tech'] }),
    m('d', 'Contabo', 'CONTABO* PAYMENT MUNCHEN')
  ]
  expect(similarTxns(ts, ['a'], { category: 'suscripciones' }).map(x => x.id)).toEqual(['b'])
  expect(similarTxns(ts, ['a'], { category: 'suscripciones', subcategories: ['tech'] }).map(x => x.id)).toEqual(['b'])
  expect(similarTxns(ts, ['a'], { subcategories: ['tech'] }).map(x => x.id)).toEqual(['b'])
  expect(similarTxns(ts, ['b'], { subcategories: ['tech'] }).map(x => x.id)).toEqual(['a'])
  // Grouped by a profile's website: a payee the bank names apart from the company.
  const profiles = [{ key: 'adobe', name: 'Adobe', kind: 'business', domain: 'adobe.com' }, { key: 'contabo', name: 'Contabo', kind: 'business', domain: 'adobe.com' }] as any
  expect(similarTxns(ts, ['a'], { category: 'suscripciones' }, profiles).map(x => x.id)).toEqual(['d', 'b'])
})


test('profiles: the user\'s own name never goes to a web search', () => {
  expect(withoutName('TRANSF. DE ELIAS RUIZ MONSERRAT A CONTABO', 'Elías Ruiz Monserrat')).toBe('TRANSF. DE # # # A CONTABO')
  expect(withoutName('Bizum de eliasruiz', 'Elías Ruiz')).toBe('Bizum de eliasruiz') // whole words only
  expect(withoutName('CONTABO* PAYMENT MÜNCHEN', '')).toBe('CONTABO* PAYMENT MÜNCHEN')
})

test('a merchant\'s own categories: kept on the profile, and given to its movements without replacing theirs', async () => {
  const { merchantCategories } = await import('../shared/utils/analysis')
  expect(cleanPayeeEdit({ categories: ['Suscripciones', 'tech', 'tech', 'no válida'], applyAll: true })).toEqual({ categories: ['suscripciones', 'tech'], applyAll: true })
  expect(cleanPayeeEdit({ categories: [] })).toEqual({ categories: null })
  const adobe: PayeeProfile = { key: 'adobe', name: 'Adobe', kind: 'business', source: 'user' }
  expect(applyPayeeEdit(adobe, { categories: ['suscripciones', 'software'], applyAll: true })).toEqual({ ...adobe, categories: ['suscripciones', 'software'], applyAll: true })
  // No categories, nothing to apply.
  expect(applyPayeeEdit({ ...adobe, categories: ['suscripciones'], applyAll: true }, { categories: null })).toEqual(adobe)
  expect(cleanPayeeProfile({ ...adobe, applyAll: true })).toEqual(adobe)

  const t = (id: string, counterparty: string, category = '', subcategories?: string[]) => ({ id, accountId: 'a', bookingDate: '2026-12-01', amount: -10, currency: 'EUR', description: '', counterparty, category, subcategories, status: 'booked', kind: 'payment', tags: [], note: '' }) as any
  const ts = [t('1', 'Adobe'), t('2', 'ADOBE Adobe Inc', 'trabajo'), t('3', 'Adobe', 'suscripciones', ['software']), t('4', 'Contabo')]
  const plan = merchantCategories(ts, [{ ...adobe, categories: ['suscripciones', 'software'], applyAll: true }])
  expect([...plan]).toEqual([
    ['1', { category: 'suscripciones', subcategories: ['software'] }],
    ['2', { subcategories: ['suscripciones', 'software'] }]
  ])
  // Only with applyAll.
  expect(merchantCategories(ts, [{ ...adobe, categories: ['suscripciones'] }]).size).toBe(0)
})
