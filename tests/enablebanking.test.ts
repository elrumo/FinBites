import { afterAll, expect, test } from 'bun:test'
import { createVerify, generateKeyPairSync } from 'node:crypto'
import { fromEbAccount, fromEbBalances, fromEbTransactions, type EbTransaction } from '../shared/utils/enableBanking'
import { mergeTransactions, type Txn } from '../shared/utils/money'
import { ebJwt, ebTransactions, EbError } from '../server/utils/enablebanking'

const { privateKey, publicKey } = generateKeyPairSync('rsa', { modulusLength: 2048, privateKeyEncoding: { type: 'pkcs8', format: 'pem' }, publicKeyEncoding: { type: 'spki', format: 'pem' } })
const app = { appId: 'aaaaaaaa-1111-2222-3333-bbbbbbbbbbbb', key: privateKey }

const tx = (o: Partial<EbTransaction>): EbTransaction => ({ transaction_amount: { currency: 'EUR', amount: '12.30' }, credit_debit_indicator: 'DBIT', status: 'BOOK', booking_date: '2026-11-02', ...o })

test('movements: sign from the indicator, who from the side, cancelled and on-hold left out', () => {
  const rows = fromEbTransactions([
    tx({ entry_reference: 'E1', creditor: { name: 'Mercadona' }, remittance_information: ['COMPRA  TARJ', '1234'] }),
    tx({ credit_debit_indicator: 'CRDT', transaction_amount: { currency: 'EUR', amount: '1500' }, debtor: { name: 'ACME SL' }, remittance_information: ['NOMINA'] }),
    tx({ status: 'CNCL', entry_reference: 'E9' }),
    tx({ status: 'HOLD' }),
    tx({ transaction_amount: { currency: 'EUR', amount: '-5.00' }, entry_reference: 'E2' }) // a bank that signs it too
  ])
  expect(rows.map(r => r.amount)).toEqual([-1230, 150000, -500])
  expect(rows[0]).toMatchObject({ externalId: 'ref:E1', counterparty: 'Mercadona', description: 'COMPRA TARJ 1234', status: 'booked' })
  expect(rows[1]!.counterparty).toBe('ACME SL')
  expect(rows[1]!.externalId).not.toBe('')
})

test('without a reference, two identical movements on a day stay two, and a re-fetch matches them', () => {
  const same = [tx({ creditor: { name: 'Bus' } }), tx({ creditor: { name: 'Bus' } })]
  const first = fromEbTransactions(same)
  expect(new Set(first.map(r => r.externalId)).size).toBe(2)
  const stored = first.map((r, i) => ({ ...r, id: `t${i}`, tags: [], note: '' })) as Txn[]
  expect(mergeTransactions(stored, fromEbTransactions(same), '2026-11-01').insert).toHaveLength(0)
})

test('a pending movement that books replaces itself', () => {
  const pending = fromEbTransactions([tx({ status: 'PDNG', creditor: { name: 'Amazon' } })])
  expect(pending[0]!.externalId.startsWith('p:')).toBe(true)
  const stored = pending.map(r => ({ ...r, id: 'p1', tags: [], note: '', category: 'compras', categorySource: 'user' })) as Txn[]
  const m = mergeTransactions(stored, fromEbTransactions([tx({ entry_reference: 'E5', creditor: { name: 'Amazon' }, booking_date: '2026-11-04' })]), '2026-11-01')
  expect(m.remove).toEqual(['p1'])
  expect(m.insert[0]).toMatchObject({ category: 'compras', categorySource: 'user' })
})

test('foreign currency keeps the original amount', () => {
  const [r] = fromEbTransactions([tx({ entry_reference: 'X', exchange_rate: { instructed_amount: { currency: 'usd', amount: '14.00' } } })])
  expect(r!.original).toEqual({ amount: -1400, currency: 'USD' })
})

test('balances: booked before available, the bank’s time kept', () => {
  const b = fromEbBalances([
    { balance_type: 'ITAV', balance_amount: { currency: 'EUR', amount: '90.00' } },
    { balance_type: 'CLBD', balance_amount: { currency: 'EUR', amount: '100.50' }, reference_date: '2026-11-30' }
  ])
  expect(b).toEqual({ balance: 10050, available: 9000, currency: 'EUR', balances: [{ currency: 'EUR', amount: 10050 }], balanceAt: '2026-11-30T00:00:00.000Z' })
  expect(fromEbBalances([]).balance).toBeNull()
  // PayPal: one balance per currency (its account says XXX); each currency keeps its own, booked before available.
  const pp = fromEbBalances([
    { balance_type: 'ITAV', balance_amount: { currency: 'GBP', amount: '435.47' } },
    { balance_type: 'CLBD', balance_amount: { currency: 'gbp', amount: '430.00' } },
    { balance_type: 'ITAV', balance_amount: { currency: 'USD', amount: '12.5' } },
    { balance_type: 'ITAV', balance_amount: { currency: 'EUR', amount: '0' } }
  ])
  expect(pp.balances).toEqual([{ currency: 'GBP', amount: 43000 }, { currency: 'USD', amount: 1250 }, { currency: 'EUR', amount: 0 }])
})

test('accounts: last four of the IBAN only, type from the cash account type', () => {
  const a = fromEbAccount({ uid: 'u1', identification_hash: 'h1', account_id: { iban: 'ES91 2100 0418 4502 0005 1332' }, cash_account_type: 'SVGS', currency: 'eur', name: 'ANA GARCIA', product: 'Cuenta Online' })
  expect(a).toEqual({ externalId: 'u1', matchKey: 'h1', name: 'Cuenta Online', type: 'savings', currency: 'EUR', mask: '1332' })
  // `name` is the holder: never the account's name, even when it's all the bank sends.
  expect(fromEbAccount({ uid: 'u2', account_id: { iban: 'ES91 2100 0418 4502 0005 9876' }, cash_account_type: 'CARD', name: 'ANA GARCIA' }).name).toBe('Tarjeta ··9876')
  expect(fromEbAccount({ uid: 'u3', name: 'ANA GARCIA' }).name).toBe('Cuenta')
})

test('cards: Amex is a card whatever the bank says, and what a card owes is negative however it\'s printed', () => {
  expect(fromEbAccount({ uid: 'u4', cash_account_type: 'CACC', product: 'Platinum' }, 'American Express').type).toBe('card')
  expect(fromEbAccount({ uid: 'u5', cash_account_type: 'CACC', product: 'Tarjeta Visa Oro' }).type).toBe('card')
  expect(fromEbAccount({ uid: 'u6', cash_account_type: 'CACC', product: 'Cuenta Online' }, 'BBVA').type).toBe('checking')
  const debt = (amount: string) => fromEbBalances([
    { balance_type: 'CLBD', balance_amount: { currency: 'EUR', amount } },
    { balance_type: 'ITAV', balance_amount: { currency: 'EUR', amount: '2000.00' } }
  ], undefined, true)
  expect([debt('372.00').balance, debt('-372.00').balance]).toEqual([-37200, -37200])
  expect(debt('372.00').available).toBe(200000) // credit left stays positive
  expect(debt('372.00').balances).toEqual([{ currency: 'EUR', amount: -37200 }])
})

test('the JWT is RS256 with the app id as kid, for one hour', () => {
  const jwt = ebJwt(app, Date.UTC(2026, 11, 16))
  const [h, p, sig] = jwt.split('.')
  expect(JSON.parse(Buffer.from(h!, 'base64url').toString())).toEqual({ typ: 'JWT', alg: 'RS256', kid: app.appId })
  const claims = JSON.parse(Buffer.from(p!, 'base64url').toString())
  expect(claims).toMatchObject({ iss: 'enablebanking.com', aud: 'api.enablebanking.com' })
  expect(claims.exp - claims.iat).toBe(3600)
  expect(createVerify('RSA-SHA256').update(`${h}.${p}`).verify(publicKey, Buffer.from(sig!, 'base64url'))).toBe(true)
})

// A stand-in for the API: two pages of movements, then an expired session.
const seen: string[] = []
const server = Bun.serve({
  port: 0,
  fetch(req) {
    const url = new URL(req.url)
    seen.push(url.pathname + url.search)
    if (!req.headers.get('authorization')?.startsWith('Bearer ')) return new Response('{}', { status: 401 })
    if (url.pathname === '/accounts/gone/transactions') return Response.json({ message: 'Session expired', code: 'EXPIRED_SESSION' }, { status: 401 })
    const page = url.searchParams.get('continuation_key')
    return Response.json(page ? { transactions: [tx({ entry_reference: 'B' })], continuation_key: null } : { transactions: [tx({ entry_reference: 'A' })], continuation_key: 'k2' })
  }
})
process.env.ENABLE_BANKING_URL = `http://localhost:${server.port}`
afterAll(() => server.stop(true))

test('movements are read page by page, the first time as far back as the bank goes', async () => {
  const ts = await ebTransactions(app, 'acc1', {})
  expect(ts.map(t => t.entry_reference)).toEqual(['A', 'B'])
  expect(seen).toEqual(['/accounts/acc1/transactions?strategy=longest', '/accounts/acc1/transactions?strategy=longest&continuation_key=k2'])
  await ebTransactions(app, 'acc1', { from: '2026-11-01' })
  expect(seen[2]).toBe('/accounts/acc1/transactions?date_from=2026-11-01')
})

test('an expired session says so', async () => {
  const e = await ebTransactions(app, 'gone', {}).catch(e => e)
  expect(e).toBeInstanceOf(EbError)
  expect(e.expired).toBe(true)
  expect(new EbError(500, 'boom').expired).toBe(false)
})
