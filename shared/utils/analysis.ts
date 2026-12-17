// Understanding the money (Análisis). Pure, so the server runs it on the user's movements (server/utils/analysis.ts)
// and the tests on fixtures:
// - who a movement is with (merchantKey) and its category when nobody chose one: the user's rules ("all of Mercadona
//   is Compras"), then guessCategory's list of payees well known in Spain;
// - money moving between two of the user's own accounts (ownTransfers): neither income nor spending;
// - each payslip's deposit in the bank (matchPayslips);
// - a linked portfolio's buys, sells and dividends against its cash account's movements (investments.ts mirrors): the
//   cash account's side is filed as investment or income, the portfolio's never counts (it's the same money);
// - recurring charges and subscriptions (recurringCharges);
// - each month's in, out, saved and where it went, and what stands out (analyse).
// Amounts are integer cents in euros: other currencies at today's rate, and without one they're left out and named.
import { fmtMoney, inEuros, type DayRates, type Txn } from './money'
import { mirrors } from './investments'
import { sum, type Payslip } from './payroll'

/** Lowercase, without accents (ñ → n). */
const plain = (s = '') => s.normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase()
const textOf = (t: Pick<Txn, 'counterparty' | 'description'>) => ` ${plain(`${t.counterparty || ''} ${t.description || ''}`)} `
const esc = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
/** Any of the words or phrases, whole (`stem*`: with any ending), in text from `plain`. */
const words = (...list: string[]) => new RegExp(`(?:^|[^a-z0-9])(?:${list.map(w => w.endsWith('*') ? esc(w.slice(0, -1)) : `${esc(w)}(?![a-z0-9])`).join('|')})`)

/** Who a movement is with, as shown: its counterparty, else its description. */
export const payeeOf = (t: Pick<Txn, 'counterparty' | 'description'>) => (t.counterparty?.trim() || t.description?.trim() || '').slice(0, 80)

// What banks wrap a name in («COMPRA TARJ. 5402… MERCADONA», «Pago en AMAZON*2B3C») and company suffixes.
const NOISE = new Set(['compra', 'compras', 'pago', 'pagos', 'cargo', 'abono', 'recibo', 'adeudo', 'domiciliacion', 'tarj', 'tarjeta', 'card', 'purchase', 'payment', 'en', 'de', 'del', 'la', 'el', 'los', 'las', 'con', 'ref', 'sepa', 'transf', 'transferencia', 'contactless', 'sl', 'slu', 'sa', 'sau', 'sl.', 'ab', 'ltd', 'inc', 'gmbh', 'bv', 'srl', 'www', 'com', 'es', 'eu'])

/**
 * A payee reduced for grouping: «MERCADONA, S.A.» and «Mercadona SA» are one; card numbers, references and dates
 * go. ponytail: the first two words, so a chain's shops in two cities may be two keys; the list of known payees
 * still names both.
 */
export function merchantKey(t: Pick<Txn, 'counterparty' | 'description'>) {
  return plain(payeeOf(t)).replace(/[^a-z0-9&+ ]+/g, ' ').split(/\s+/).filter(w => w.length > 1 && !/\d/.test(w) && !NOISE.has(w)).slice(0, 2).join(' ')
}

// Payees well known in Spain, by category, in order: the first that matches wins, so «Uber Eats» is a restaurant
// before «Uber» is transport, «Amazon Prime» a subscription before «Amazon» is shopping and «Repsol Luz» a bill
// before «Repsol» is fuel. Words that also mean other things («dia», «normal») aren't here.
const KNOWN: [string, RegExp][] = [
  ['ingresos', words('nomina', 'nominas', 'salario', 'sueldo', 'payroll', 'salary', 'haberes', 'pension', 'prestacion', 'sepe')],
  ['impuestos', words('agencia tributaria', 'aeat', 'hacienda', 'impuesto*', 'ibi', 'tributo*', 'dgt', 'multa', 'tgss', 'seguridad social', 'ayuntamiento', 'ajuntament', 'generalitat')],
  ['inversion', words('indexa', 'myinvestor', 'degiro', 'trade republic', 'interactive brokers', 'ibkr', 'scalable', 'finizens', 'inbestme', 'renta 4', 'bit2me', 'coinbase', 'binance', 'kraken', 'etoro', 'upvest', 'urbanitae')],
  ['ahorro', words('hucha', 'ahorro', 'savings', 'space', 'spaces')],
  ['suscripciones', words('netflix', 'spotify', 'hbo', 'max.com', 'disney', 'prime video', 'primevideo', 'amazon prime', 'amzn prime', 'youtube', 'apple.com/bill', 'itunes', 'icloud', 'apple music', 'apple one', 'google one', 'google storage', 'google play', 'chatgpt', 'openai', 'anthropic', 'claude.ai', 'adobe', 'microsoft*', 'dropbox', 'github', 'notion', 'audible', 'kindle', 'dazn', 'movistar+', 'movistar plus', 'filmin', 'skyshowtime', 'atresplayer', 'crunchyroll', 'patreon', 'twitch', 'tidal', 'deezer', 'nordvpn', '1password', 'canva', 'duolingo', 'strava', 'linkedin')],
  ['vivienda', words('alquiler', 'hipoteca', 'comunidad de propietarios', 'comunidad prop*', 'iberdrola', 'endesa', 'naturgy', 'holaluz', 'repsol luz', 'repsol electricidad', 'totalenergies', 'octopus', 'som energia', 'lucera', 'canal de isabel', 'canal isabel', 'aigues', 'aguas', 'emasesa', 'agbar', 'vodafone', 'movistar', 'telefonica', 'orange', 'jazztel', 'masmovil', 'yoigo', 'digi', 'simyo', 'pepephone', 'lowi', 'finetwork', 'euskaltel', 'parlem', 'securitas', 'prosegur')],
  ['restaurantes', words('restaurant*', 'bar', 'bares', 'cafeteria*', 'cafe', 'caffe', 'coffee', 'taberna', 'tasca', 'meson', 'pizzeria', 'pizza*', 'burger*', 'mcdonald*', 'kfc', 'telepizza', 'domino*', 'starbucks', 'glovo', 'just eat', 'justeat', 'deliveroo', 'uber eats', 'ubereats', 'five guys', 'goiko', 'montaditos', 'vips', 'foster', 'ginos', 'udon', 'wok', 'sushi*', 'kebab', 'bodega*', 'cerveceria', 'granja', 'panaderia', 'pasteleria', 'churreria', 'heladeria', 'tapas', 'braseria', 'asador', 'sidreria', 'marisqueria', 'bocadillo*', 'tgb', 'popeyes', 'taco bell', 'tim hortons', 'rodilla')],
  ['salud', words('farmacia*', 'parafarmacia', 'clinica*', 'dental', 'dentist*', 'hospital*', 'hm hospitales', 'sanitas', 'adeslas', 'dkv', 'asisa', 'mapfre salud', 'optica*', 'opticalia', 'fisio*', 'psicolog*', 'medic*', 'quiron*', 'vithas', 'laboratorio*', 'gimnasio*', 'gym', 'basic-fit', 'basic fit', 'dreamfit', 'altafit', 'vivagym', 'mcfit', 'anytime fitness', 'holmes place', 'go fit', 'synergym', 'fitness')],
  ['supermercado', words('mercadona', 'carrefour', 'lidl', 'aldi', 'dia retail', 'supermercados dia', 'supermercado*', 'eroski', 'alcampo', 'consum', 'caprabo', 'bonpreu', 'bon preu', 'condis', 'hipercor', 'supercor', 'ahorramas', 'gadis', 'froiz', 'el arbol', 'bm supermercados', 'mas y mas', 'spar', 'coviran', 'simply', 'sorli', 'ametller', 'veritas', 'leclerc', 'costco', 'makro', 'primaprix', 'plusfresc')],
  ['transporte', words('renfe', 'cabify', 'uber', 'bolt', 'freenow', 'free now', 'blablacar', 'metro', 'tmb', 'emt', 'fgc', 'alsa', 'avanza', 'monbus', 'tram', 'bicing', 'bicimad', 'valenbisi', 'parking', 'aparcamiento', 'saba', 'empark', 'telpark', 'peaje', 'autopista*', 'via-t', 'repsol', 'cepsa', 'moeve', 'bp', 'galp', 'shell', 'petronor', 'gasolinera', 'ballenoil', 'plenoil', 'petroprix', 'carburante*', 'itv', 'taller*', 'zity', 'share now', 'cooltra', 'lime', 'dott', 'taxi', 'euskotren', 'tussam')],
  ['viajes', words('ryanair', 'vueling', 'iberia', 'air europa', 'easyjet', 'volotea', 'binter', 'lufthansa', 'klm', 'air france', 'british airways', 'tap air', 'norwegian', 'wizz', 'booking', 'airbnb', 'hotel*', 'hostal', 'hostel', 'expedia', 'edreams', 'trainline', 'ouigo', 'iryo', 'avlo', 'rumbo', 'logitravel', 'parador*', 'destinia', 'atrapalo', 'skyscanner', 'aena', 'vrbo', 'rentalcars', 'europcar', 'hertz', 'sixt', 'goldcar', 'vuelo*')],
  ['ocio', words('cine*', 'cinesa', 'yelmo', 'kinepolis', 'ocine', 'teatro*', 'concierto*', 'ticketmaster', 'entradas', 'eventbrite', 'fever', 'steam', 'playstation', 'nintendo', 'xbox', 'epic games', 'museo*', 'casa del libro', 'libreria*', 'bowling', 'padel', 'playtomic', 'discoteca', 'festival*', 'zoo', 'oceanografic', 'portaventura', 'port aventura')],
  ['compras', words('amazon', 'amzn', 'aliexpress', 'shein', 'temu', 'ebay', 'zara', 'bershka', 'pull&bear', 'pull and bear', 'stradivarius', 'massimo dutti', 'oysho', 'lefties', 'mango', 'primark', 'h&m', 'uniqlo', 'decathlon', 'ikea', 'leroy merlin', 'bricomart', 'bauhaus', 'mediamarkt', 'media markt', 'fnac', 'pccomponentes', 'el corte ingles', 'corte ingles', 'apple store', 'apple.com', 'worten', 'sprinter', 'jd sports', 'foot locker', 'nike', 'adidas', 'sephora', 'druni', 'primor', 'douglas', 'flying tiger', 'wallapop', 'vinted', 'miravia', 'kiabi', 'c&a', 'springfield', 'cortefiel', 'tezenis', 'calzedonia', 'intimissimi', 'lush', 'tiendanimal', 'kiwoko', 'zooplus', 'conforama', 'zara home', 'juguete*', 'ferreteria', 'papeleria', 'estanco')],
  ['otros', words('cajero', 'reintegro', 'retirada de efectivo', 'retirada efectivo', 'atm', 'cash withdrawal', 'comision*')]
]
const BY_KIND: Partial<Record<Txn['kind'], string>> = { transfer: 'transferencias', buy: 'inversion', sell: 'inversion', dividend: 'ingresos', interest: 'ingresos', tax: 'impuestos', fee: 'otros' }

/** A category from the movement's kind, else from who it's with; undefined: nothing known. Salary words only for money in. */
export function guessCategory(t: Pick<Txn, 'amount' | 'kind' | 'counterparty' | 'description'>): string | undefined {
  if (BY_KIND[t.kind]) return BY_KIND[t.kind]
  const text = textOf(t)
  return KNOWN.find(([cat, re]) => (cat !== 'ingresos' || t.amount > 0) && re.test(text))?.[0]
}

// ---- Dates (YYYY-MM-DD, as stored) ----
const DAY = 86_400_000
const dayNum = (d: string) => Math.floor(Date.parse(`${d.slice(0, 10)}T00:00:00Z`) / DAY)
const isoDay = (n: number) => new Date(n * DAY).toISOString().slice(0, 10)
const lastDay = (y: number, m: number) => new Date(Date.UTC(y, m, 0)).getUTCDate()
/** 'YYYY-MM' moved by n months. */
export const shiftMonth = (ym: string, n: number) => {
  const d = new Date(Date.UTC(Number(ym.slice(0, 4)), Number(ym.slice(5, 7)) - 1 + n, 1))
  return d.toISOString().slice(0, 7)
}
const monthEnd = (ym: string) => `${ym}-${String(lastDay(Number(ym.slice(0, 4)), Number(ym.slice(5, 7)))).padStart(2, '0')}`
const median = (xs: number[]) => {
  const s = [...xs].sort((a, b) => a - b)
  return s.length ? (s.length % 2 ? s[(s.length - 1) / 2]! : (s[s.length / 2 - 1]! + s[s.length / 2]!) / 2) : NaN
}

// ---- Own transfers ----
const TRANSFER = words('transferencia*', 'transf', 'traspaso*', 'transfer*', 'top up', 'topup', 'recarga', 'ingreso*', 'hucha', 'space', 'spaces', 'cuenta propia', 'entre cuentas', 'mi cuenta', 'own account')
const BIZUM = words('bizum')
const PAIRABLE = new Set([undefined, 'transferencias', 'ahorro', 'inversion'])

/**
 * The movements that are money moving between two of the user's own accounts: the same amount out of one and into
 * another, same currency, within 3 days. On the same or the next day that's enough; later, one side has to say it's a
 * transfer or name the user. Never a shop's payment, a Bizum (that's other people) or one the user filed elsewhere.
 * A card paid from another account (`cards`: the ids of cards and loans) pairs within 10 days with nothing more said:
 * the bank charges it days after the card says it's paid, or before.
 * → each side's id → the other side.
 */
export function ownTransfers(ts: Txn[], userName = '', cards: Set<string> = new Set()): Map<string, Txn> {
  const me = plain(userName).split(/\s+/).filter(w => w.length > 2)
  const isMe = (t: Txn) => me.length > 0 && me.filter(w => plain(t.counterparty).includes(w)).length >= Math.min(2, me.length)
  const free = (t: Txn) => (t.categorySource !== 'user' || t.category === 'transferencias') && !BIZUM.test(textOf(t)) && PAIRABLE.has(guessCategory({ ...t, kind: 'payment' }))
  const repays = (o: Txn, i: Txn) => cards.has(i.account) && !cards.has(o.account)
  const ins = new Map<string, Txn[]>()
  for (const t of ts) if (t.amount > 0 && free(t)) ins.set(`${t.currency}${t.amount}`, [...(ins.get(`${t.currency}${t.amount}`) || []), t])
  const paired = new Map<string, Txn>()
  for (const o of ts.filter(t => t.amount < 0 && free(t)).sort((a, b) => a.bookingDate.localeCompare(b.bookingDate))) {
    let best: Txn | undefined
    let gap = Infinity
    for (const i of ins.get(`${o.currency}${-o.amount}`) || []) {
      const g = Math.abs(dayNum(i.bookingDate) - dayNum(o.bookingDate))
      // ponytail: 10 days fits the issuers seen (Amex charges a few days after its statement); widen if one is slower.
      if (!paired.has(i.id) && i.account !== o.account && g <= (repays(o, i) ? 10 : 3) && g < gap) [best, gap] = [i, g]
    }
    if (best && (gap <= 1 || repays(o, best) || [o, best].some(t => TRANSFER.test(textOf(t)) || isMe(t)))) {
      paired.set(o.id, best)
      paired.set(best.id, o)
    }
  }
  return paired
}

// ---- Cards paid from another account ----
const REPAID = words('pago*', 'recibo*', 'payment*', 'gracias', 'thank you', 'domiciliacion', 'liquidacion', 'enviado a su banco', 'cargo en cuenta', 'transferencia*', 'traspaso*')
const REFUND = words('devolucion*', 'reembolso*', 'refund*', 'anulacion*', 'abono compra')
/** Money into a card that says it's the card being paid (not a shop's refund): never income, even before the charge
 *  in the account that pays it shows up. */
export const cardRepaid = (t: Txn, cards: Set<string>) => t.amount > 0 && cards.has(t.account) && REPAID.test(textOf(t)) && !REFUND.test(textOf(t))

/** Each card seen paid from another account (pairs from ownTransfers) → that account and the day it paid last. */
export function cardPayers(pairs: Map<string, Txn>, cards: Set<string>) {
  const out = new Map<string, { from: string, last: string }>()
  for (const paid of pairs.values()) {
    const bank = pairs.get(paid.id)!
    if (paid.amount <= 0 || !cards.has(paid.account) || cards.has(bank.account)) continue
    if (bank.bookingDate >= (out.get(paid.account)?.last ?? '')) out.set(paid.account, { from: bank.account, last: bank.bookingDate })
  }
  return out
}

// ---- Payslips ↔ deposits ----
const SALARY = words('nomina', 'nominas', 'salario', 'sueldo', 'payroll', 'salary', 'haberes')

export type PayMatch = {
  /** The payslips this deposit pays: one, or a month's (with its extra pay) paid together. */
  payslips: string[], year: number, month: number, net: number
  txn?: { id: string, date: string, amount: number, account: string, payee: string }
  /** deposit − net. */
  diff: number
  /** ok: the deposit is the net (to the euro); diff: close but not it; missing: the bank shows none; waiting: not due yet. */
  status: 'ok' | 'diff' | 'missing' | 'waiting'
}

/**
 * Each payslip's deposit: money in between the 15th of its month and the 15th of the next, for its net to within 3 %,
 * or within 10 % when it says «nómina» or comes from the employer (whoever paid some payslip's net to the cent: the
 * payslips don't name the company). A month's payslips (with an extra pay) may come as one deposit. Best matches
 * first, each deposit for one. Payslips from before the bank's data aren't listed.
 * `salaryLike`: money in that looks like pay and paid no payslip (its PDF isn't uploaded).
 */
export function matchPayslips(payslips: Payslip[], ts: Txn[], today: string) {
  const ins = ts.filter(t => t.amount > 0 && t.currency === 'EUR')
  const since = ts.reduce((d, t) => t.bookingDate < d ? t.bookingDate : d, today)
  const byMonth = new Map<string, Payslip[]>()
  for (const p of payslips) byMonth.set(`${p.year}-${p.month}`, [...(byMonth.get(`${p.year}-${p.month}`) || []), p])
  const targets = [...byMonth.values()].flatMap(list => list.length > 1 ? [...list.map(p => [p]), list] : [list])
  const window = (p: Payslip) => {
    const ym = `${p.year}-${String(p.month).padStart(2, '0')}`
    return [`${ym}-15`, `${shiftMonth(ym, 1)}-15`] as const
  }
  const candidates = targets.flatMap((ps) => {
    const net = Math.round(sum(ps, p => p.net) * 100)
    const [from, to] = window(ps[0]!)
    return net > 0 ? ins.filter(t => t.bookingDate >= from && t.bookingDate <= to).map(t => ({ ps, t, net, off: Math.abs(t.amount - net) / net })) : []
  })
  const employers = new Set(candidates.filter(c => c.off <= 0.0005).map(c => merchantKey(c.t)).filter(Boolean))
  const named = (t: Txn) => SALARY.test(textOf(t)) || employers.has(merchantKey(t))

  const scored: { ps: Payslip[], t: Txn, net: number, score: number }[] = []
  for (const { ps, t, net, off } of candidates) {
    const fit = off <= 0.0005 ? 1 : off <= 0.01 ? 0.8 : off <= 0.03 ? 0.6 : off <= 0.1 ? 0.3 : 0
    const name = named(t)
    if (fit >= 0.6 || (fit && name)) scored.push({ ps, t, net, score: fit + (name ? 0.3 : 0) })
  }
  scored.sort((a, b) => b.score - a.score || Math.abs(a.t.amount - a.net) - Math.abs(b.t.amount - b.net))
  const done = new Set<string>()
  const used = new Set<string>()
  const matches: PayMatch[] = []
  for (const s of scored) {
    if (used.has(s.t.id) || s.ps.some(p => done.has(p.id))) continue
    s.ps.forEach(p => done.add(p.id))
    used.add(s.t.id)
    const diff = s.t.amount - s.net
    matches.push({
      payslips: s.ps.map(p => p.id), year: s.ps[0]!.year, month: s.ps[0]!.month, net: s.net, diff, status: Math.abs(diff) < 100 ? 'ok' : 'diff',
      txn: { id: s.t.id, date: s.t.bookingDate, amount: s.t.amount, account: s.t.account, payee: payeeOf(s.t) }
    })
  }
  for (const p of payslips) {
    if (done.has(p.id)) continue
    const [from, to] = window(p)
    if (from < since || from > today) continue
    matches.push({ payslips: [p.id], year: p.year, month: p.month, net: Math.round(p.net * 100), diff: 0, status: to >= today ? 'waiting' : 'missing' })
  }
  matches.sort((a, b) => b.year - a.year || b.month - a.month)

  // When pay comes: days from the end of the payslip's month (−2: the 28th of a 30-day month; 3: the 3rd of the next).
  const offsets = matches.filter(m => m.txn).map(m => dayNum(m.txn!.date) - dayNum(monthEnd(`${m.year}-${String(m.month).padStart(2, '0')}`)))
  const latest = matches.find(m => m.txn)
  const next = latest && offsets.length >= 2
    ? isoDay(dayNum(monthEnd(shiftMonth(`${latest.year}-${String(latest.month).padStart(2, '0')}`, 1))) + Math.round(median(offsets)))
    : undefined
  const salaryLike = ins.filter(t => !used.has(t.id) && t.bookingDate >= isoDay(dayNum(today) - 365) && named(t) && t.amount >= 30_000)
  return { matches, salaryDeposits: used, next: next && next > today ? next : undefined, salaryLike }
}

// ---- Categories for movements nobody filed ----
export type CategoryRule = { key: string, category: string }

/** A list of rules as sent or stored → the rules kept: a payee key, a category id; the last for a key wins. */
export function cleanRules(x: unknown): CategoryRule[] {
  const out = new Map<string, string>()
  for (const r of Array.isArray(x) ? x : []) {
    const key = String(r?.key ?? '').trim().slice(0, 60)
    const category = String(r?.category ?? '').trim().toLowerCase()
    if (key && /^[a-z0-9-]{1,40}$/.test(category)) out.set(key, category)
  }
  return [...out].slice(-500).map(([key, category]) => ({ key, category }))
}

/** `portfolios`: each portfolio linked to a cash account → that account (investments.ts portfolioLinks); `cards`:
 *  the ids of the user's cards and loans (money.ts owes). */
export type PlanOptions = { rules?: CategoryRule[], payslips?: Payslip[], userName?: string, today: string, portfolios?: Map<string, string>, cards?: Set<string> }

/**
 * The category each movement nobody filed by hand should have, in this order: a linked portfolio's event it is the
 * cash side of (a buy is inversion, a dividend ingresos), the user's rule for its payee, an own transfer, a payslip's
 * deposit (ingresos), its kind, a known payee. Nothing found: what it has stays (an AI's pick, say). → only the ones
 * that change, plus what was found on the way. A linked portfolio's own movements pair with nothing: they're mirrors.
 */
export function planCategories(ts: Txn[], o: PlanOptions) {
  const rules = new Map((o.rules || []).map(r => [r.key, r.category]))
  const mirrored = mirrors(ts, o.portfolios || new Map())
  const cash = ts.filter(t => !o.portfolios?.has(t.account) && !mirrored.has(t.id))
  const cards = o.cards || new Set<string>()
  const pairs = ownTransfers(cash, o.userName, cards)
  const pay = matchPayslips(o.payslips || [], cash.filter(t => !pairs.has(t.id) && !cardRepaid(t, cards)), o.today)
  const changes = new Map<string, string>()
  for (const t of ts) {
    if (t.categorySource === 'user') continue
    const event = mirrored.get(t.id)
    const want = (event && BY_KIND[event.kind]) || (rules.get(merchantKey(t)) ?? (pairs.has(t.id) || cardRepaid(t, cards) ? 'transferencias' : pay.salaryDeposits.has(t.id) ? 'ingresos' : guessCategory(t)))
    if (want && want !== t.category) changes.set(t.id, want)
  }
  return { changes, pairs, pay, mirrored }
}

// ---- Recurring charges ----
export type Recurring = {
  key: string, payee: string, category?: string, every: 'week' | 'month' | 'quarter' | 'year'
  /** The last charge, and what it costs a month. Positive cents. */
  amount: number, monthly: number, count: number, last: string, next: string, first: string
  /** The last charge changed from the one before, which was as the one before it. */
  change?: { from: number, to: number }
}
const EVERY = [['week', 6, 8, 52 / 12, 4], ['month', 26, 35, 1, 3], ['quarter', 84, 97, 1 / 3, 3], ['year', 350, 380, 1 / 12, 2]] as const

/**
 * Charges that come back: one payee, at a steady interval (weekly, monthly, quarterly or yearly), for about the same
 * amount, still coming (the last within 1.6 intervals). Most expensive a month first.
 */
export function recurringCharges(rows: TxnRow[], today: string): Recurring[] {
  const groups = new Map<string, TxnRow[]>()
  for (const r of rows) if (r.bucket === 'spending' && r.eur < 0 && r.key) groups.set(r.key, [...(groups.get(r.key) || []), r])
  const out: Recurring[] = []
  for (const [key, list] of groups) {
    const rs = list.sort((a, b) => a.t.bookingDate.localeCompare(b.t.bookingDate)).filter((r, i, a) => i === 0 || r.t.bookingDate !== a[i - 1]!.t.bookingDate)
    if (rs.length < 2) continue
    const gaps = rs.slice(1).map((r, i) => dayNum(r.t.bookingDate) - dayNum(rs[i]!.t.bookingDate))
    const gap = median(gaps)
    const every = EVERY.find(([, lo, hi]) => gap >= lo && gap <= hi)
    if (!every || rs.length < every[4]) continue
    const amounts = rs.map(r => -r.eur)
    const mid = median(amounts)
    const steady = (xs: number[], m: number, by: number) => xs.filter(x => Math.abs(x - m) <= m * by).length >= Math.ceil(xs.length * 0.7)
    if (!steady(gaps, gap, 0.25) || !steady(amounts, mid, 0.2)) continue
    const last = rs.at(-1)!
    if (dayNum(today) - dayNum(last.t.bookingDate) > gap * 1.6) continue
    const [amount, before, earlier] = [amounts.at(-1)!, amounts.at(-2)!, amounts.at(-3) ?? amounts.at(-2)!]
    out.push({
      key, payee: payeeOf(last.t), category: last.cat, every: every[0], amount, monthly: Math.round(amount * every[3]), count: rs.length,
      first: rs[0]!.t.bookingDate, last: last.t.bookingDate, next: isoDay(dayNum(last.t.bookingDate) + Math.round(gap)),
      // A price that held and then moved (a subscription going up), not a bill that's different every month.
      ...(Math.abs(amount - before) > before * 0.01 && Math.abs(before - earlier) <= earlier * 0.01 && { change: { from: before, to: amount } })
    })
  }
  return out.sort((a, b) => b.monthly - a.monthly)
}

// ---- Months, periods and what stands out ----
/** transfer: own money moving (not counted); saving: put into savings or investments; income; spending (refunds net it). */
export type Bucket = 'income' | 'spending' | 'saving' | 'transfer'
export type TxnRow = { t: Txn, cat?: string, key: string, eur: number, bucket: Bucket }

export function bucketOf(t: Pick<Txn, 'kind' | 'amount'>, cat?: string): Bucket {
  if (t.kind === 'transfer' || cat === 'transferencias') return 'transfer'
  if (cat === 'ahorro' || cat === 'inversion' || t.kind === 'buy' || t.kind === 'sell') return 'saving'
  if (cat === 'ingresos' || t.kind === 'dividend' || (t.kind === 'interest' && t.amount > 0) || (!cat && t.amount > 0)) return 'income'
  return 'spending'
}

export type FlowTotals = { income: number, spending: number, saving: number, fixed: number }
export type MonthStats = FlowTotals & { month: string, categories: Record<string, number> }
export type PeriodSummary = FlowTotals & {
  count: number
  /** Spending by category ('-': none), biggest first. */
  categories: { id: string, amount: number, count: number }[]
  merchants: { key: string, payee: string, category?: string, amount: number, count: number }[]
  biggest: { id: string, date: string, payee: string, amount: number, category?: string }[]
}

function summarise(rows: TxnRow[], fixed: Set<string>): PeriodSummary {
  const s = { income: 0, spending: 0, saving: 0, fixed: 0, count: rows.length }
  const cats = new Map<string, { id: string, amount: number, count: number }>()
  const shops = new Map<string, PeriodSummary['merchants'][number]>()
  for (const r of rows) {
    if (r.bucket === 'income') s.income += r.eur
    else if (r.bucket === 'saving') s.saving -= r.eur
    else if (r.bucket === 'spending') {
      s.spending -= r.eur
      if (fixed.has(r.key)) s.fixed -= r.eur
      const c = cats.get(r.cat || '-') ?? cats.set(r.cat || '-', { id: r.cat || '-', amount: 0, count: 0 }).get(r.cat || '-')!
      c.amount -= r.eur
      c.count++
      const k = r.key || payeeOf(r.t)
      const m = shops.get(k) ?? shops.set(k, { key: k, payee: payeeOf(r.t), category: r.cat, amount: 0, count: 0 }).get(k)!
      m.amount -= r.eur
      m.count++
    }
  }
  return {
    ...s,
    categories: [...cats.values()].filter(c => c.amount > 0).sort((a, b) => b.amount - a.amount),
    merchants: [...shops.values()].filter(m => m.amount > 0).sort((a, b) => b.amount - a.amount).slice(0, 15),
    biggest: rows.filter(r => r.bucket === 'spending' && r.eur < 0).sort((a, b) => a.eur - b.eur).slice(0, 5)
      .map(r => ({ id: r.t.id, date: r.t.bookingDate, payee: payeeOf(r.t), amount: -r.eur, category: r.cat }))
  }
}

export type Insight = {
  /** A dictionary key (Spanish) and its values: `period` is 'YYYY-MM', `date` a day, `category` an id; the page words them. */
  text: string, params?: Record<string, string | number>
  tone: 'success' | 'warning' | 'error' | 'info' | 'neutral', icon: string, to?: string
}

/** 'YYYY-MM' (a month), 'YYYY' (a year) or '12m' (the last twelve months) → its first and last day. */
export function periodRange(id: string, today: string): { id: string, from: string, to: string, months: number } {
  if (/^\d{4}-\d{2}$/.test(id)) return { id, from: `${id}-01`, to: monthEnd(id), months: 1 }
  if (/^\d{4}$/.test(id)) return { id, from: `${id}-01-01`, to: `${id}-12-31`, months: 12 }
  return { id: '12m', from: `${shiftMonth(today.slice(0, 7), -11)}-01`, to: today, months: 12 }
}

/**
 * `skip`: accounts whose movements count for pairing transfers but not in the totals (hidden ones). `savings`: savings
 * and investment accounts: money moved to them from another of the user's accounts is saved, and back, taken out;
 * a buy or a sell inside one moves money that's saved already. Linked portfolios (`portfolios`) never count: their
 * cash account's movements do.
 */
/** `rates`: each currency's euros day by day (movements count at their own day's rate). */
export type AnalysisOptions = PlanOptions & { rates?: DayRates, period?: string, skip?: Set<string>, savings?: Set<string> }
const fmtPct = (x: number) => `${Math.round(Math.abs(x))} %`

/**
 * Everything the Análisis page shows for a period: its totals by category and payee against the user's usual (the
 * average of the 3 months before, or of the 12 before a year), the months around it, recurring charges, payslips
 * matched to deposits and what stands out (insights).
 */
export function analyse(ts: Txn[], o: AnalysisOptions) {
  const { changes, pay, pairs, mirrored } = planCategories(ts, o)
  const saved = (t: Txn) => o.savings && !o.savings.has(t.account) && o.savings.has(pairs.get(t.id)?.account ?? '')
  // A trade in a savings or investment account (or paid from one): the money was counted as saved when it went in.
  const trade = (t: Txn) => o.savings?.has(t.account) && ['buy', 'sell'].includes(mirrored.get(t.id)?.kind ?? t.kind)
  const missing = new Set<string>()
  const rows: TxnRow[] = []
  for (const t of ts) {
    if (o.skip?.has(t.account) || o.portfolios?.has(t.account)) continue
    const eur = inEuros(t, o.rates || {})
    if (eur === undefined) { missing.add(t.currency); continue }
    const cat = changes.get(t.id) ?? (t.category || undefined)
    const bucket = cat === 'transferencias' && saved(t) ? 'saving' : trade(t) ? 'transfer' : bucketOf(t, cat)
    rows.push({ t, cat, key: merchantKey(t), eur, bucket })
  }
  const recurring = recurringCharges(rows, o.today)
  const fixed = new Set(recurring.map(r => r.key))
  const first = rows.reduce((d, r) => r.t.bookingDate < d ? r.t.bookingDate : d, o.today).slice(0, 7)
  const now = o.today.slice(0, 7)
  const period = periodRange(o.period || now, o.today)
  const includesToday = period.from <= o.today && o.today <= period.to

  // Month by month, from the first with data to now.
  const months: MonthStats[] = []
  for (let m = first; m <= now; m = shiftMonth(m, 1)) months.push({ month: m, income: 0, spending: 0, saving: 0, fixed: 0, categories: {} })
  const at = new Map(months.map(m => [m.month, m]))
  for (const r of rows) {
    const m = at.get(r.t.bookingDate.slice(0, 7))
    if (!m) continue
    if (r.bucket === 'income') m.income += r.eur
    else if (r.bucket === 'saving') m.saving -= r.eur
    else if (r.bucket === 'spending') {
      m.spending -= r.eur
      if (fixed.has(r.key)) m.fixed -= r.eur
      m.categories[r.cat || '-'] = (m.categories[r.cat || '-'] || 0) - r.eur
    }
  }
  const inPeriod = (r: TxnRow) => r.t.bookingDate >= period.from && r.t.bookingDate <= period.to
  const summary = summarise(rows.filter(inPeriod), fixed)

  // The usual: the months before the period that have data, the first one left out (the bank's history may start mid-month).
  const baseMonths = months.filter(m => m.month > first && m.month < period.from.slice(0, 7) && m.month >= shiftMonth(period.from.slice(0, 7), period.months === 1 ? -3 : -12))
  const avg = (f: (m: MonthStats) => number) => baseMonths.length ? Math.round(sum(baseMonths, f) / baseMonths.length * period.months) : undefined
  const base = baseMonths.length
    ? {
        months: baseMonths.length, income: avg(m => m.income)!, spending: avg(m => m.spending)!, saving: avg(m => m.saving)!,
        categories: Object.fromEntries([...new Set(baseMonths.flatMap(m => Object.keys(m.categories)))].map(c => [c, avg(m => m.categories[c] || 0)!]))
      }
    : undefined

  // What stands out.
  const insights: Insight[] = []
  const money = (c: number) => fmtMoney(c)
  const current = period.id === now
  if (current && base && period.months === 1) {
    // This month so far, plus what the usual month spends after today's day.
    const dayOf = Number(o.today.slice(8, 10))
    const rest = sum(baseMonths, m => -sum(rows.filter(r => r.bucket === 'spending' && r.t.bookingDate.slice(0, 7) === m.month && Number(r.t.bookingDate.slice(8, 10)) > dayOf), r => r.eur)) / baseMonths.length
    const projected = Math.round(summary.spending + rest)
    insights.push({ text: 'Llevas {spent} gastados este mes; a este ritmo acabarás en unos {projected} (sueles gastar {usual}).', params: { spent: money(summary.spending), projected: money(projected), usual: money(base.spending) }, tone: projected > base.spending * 1.1 ? 'warning' : 'neutral', icon: 'i-lucide-gauge' })
  } else if (base && base.spending > 0 && summary.spending > 0) {
    const change = (summary.spending - base.spending) / base.spending * 100
    if (Math.abs(change) >= 10) insights.push({ text: change > 0 ? 'Has gastado {amount}, un {pct} más de lo habitual.' : 'Has gastado {amount}, un {pct} menos de lo habitual.', params: { amount: money(summary.spending), pct: fmtPct(change) }, tone: change > 0 ? 'warning' : 'success', icon: change > 0 ? 'i-lucide-trending-up' : 'i-lucide-trending-down' })
    else insights.push({ text: 'Has gastado {amount}, en línea con lo habitual.', params: { amount: money(summary.spending) }, tone: 'neutral', icon: 'i-lucide-equal' })
  }
  if (summary.income > 0 && !current) {
    const kept = summary.income - summary.spending
    insights.push(kept >= 0
      ? { text: 'Te has quedado con el {pct} de lo que entró ({amount}).', params: { pct: fmtPct(kept / summary.income * 100), amount: money(kept) }, tone: kept / summary.income >= 0.2 ? 'success' : 'neutral', icon: 'i-lucide-piggy-bank' }
      : { text: 'Has gastado {amount} más de lo que entró.', params: { amount: money(-kept) }, tone: 'error', icon: 'i-lucide-triangle-alert' })
  }
  if (base) {
    // The category that moved most against its usual, each way: one spent on in most months before (not a one-off
    // trip), from 30 € a month.
    const regular = (id: string) => baseMonths.filter(m => (m.categories[id] || 0) > 0).length * 2 > baseMonths.length
    const moves = summary.categories.filter(c => c.id !== '-' && regular(c.id)).map(c => ({ ...c, usual: base.categories[c.id] || 0 })).filter(c => c.usual >= 3000 * period.months)
      .map(c => ({ ...c, change: (c.amount - c.usual) / c.usual * 100 }))
    const up = moves.filter(c => c.change >= 25).sort((a, b) => (b.amount - b.usual) - (a.amount - a.usual))[0]
    if (up) insights.push({ text: '{category}: {amount}, un {pct} más de lo habitual.', params: { category: up.id, amount: money(up.amount), pct: fmtPct(up.change) }, tone: 'warning', icon: 'i-lucide-arrow-up-right', to: `cat:${up.id}` })
    const down = Object.entries(base.categories).filter(([id, usual]) => id !== '-' && regular(id) && usual >= 3000 * period.months)
      .map(([id, usual]) => ({ id, usual, amount: summary.categories.find(c => c.id === id)?.amount || 0 }))
      .map(c => ({ ...c, change: (c.amount - c.usual) / c.usual * 100 })).filter(c => c.change <= -25 && !current).sort((a, b) => (a.amount - a.usual) - (b.amount - b.usual))[0]
    if (down) insights.push({ text: '{category}: {amount}, un {pct} menos de lo habitual.', params: { category: down.id, amount: money(down.amount), pct: fmtPct(down.change) }, tone: 'success', icon: 'i-lucide-arrow-down-right', to: `cat:${down.id}` })
  }
  const top = summary.merchants[0]
  if (top && top.count > 1) insights.push({ text: 'Donde más has gastado: {payee}, {amount} en {n} pagos.', params: { payee: top.payee, amount: money(top.amount), n: top.count }, tone: 'info', icon: 'i-lucide-store', to: `q:${top.payee}` })
  const big = summary.biggest.find(b => !recurring.some(r => r.payee === b.payee))
  const typical = median(rows.filter(r => r.bucket === 'spending' && r.eur < 0 && inPeriod(r)).map(r => -r.eur))
  if (big && big.amount >= 10_000 && big.amount >= typical * 10) insights.push({ text: 'Tu mayor gasto: {amount} en {payee} el {date}.', params: { amount: money(big.amount), payee: big.payee, date: big.date }, tone: 'info', icon: 'i-lucide-receipt', to: `q:${big.payee}` })
  if (recurring.length) {
    const monthly = sum(recurring, r => r.monthly)
    insights.push({ text: 'Tienes {n} cargos periódicos: {monthly} al mes, {yearly} al año.', params: { n: recurring.length, monthly: money(monthly), yearly: money(monthly * 12) }, tone: 'info', icon: 'i-lucide-repeat', to: '#recurring' })
    // Price rises and new charges are news about now, not about a month gone by.
    for (const r of recurring.filter(r => includesToday && r.change && r.change.to > r.change.from).slice(0, 2)) insights.push({ text: '{payee} ha subido de {from} a {to}.', params: { payee: r.payee, from: money(r.change!.from), to: money(r.change!.to) }, tone: 'warning', icon: 'i-lucide-badge-alert', to: `q:${r.payee}` })
    for (const r of recurring.filter(r => includesToday && dayNum(o.today) - dayNum(r.first) <= 62 && r.every !== 'year').slice(0, 2)) insights.push({ text: 'Nuevo cargo periódico: {payee}, {amount}.', params: { payee: r.payee, amount: money(r.amount) }, tone: 'info', icon: 'i-lucide-sparkle', to: `q:${r.payee}` })
  }
  // The period's payslip (a month), else the latest that's due; when the next one comes, only looking at now.
  const lastPay = pay.matches.find(m => period.months === 1 ? `${m.year}-${String(m.month).padStart(2, '0')}` === period.id : m.status !== 'waiting')
  if (lastPay) {
    const p = { period: `${lastPay.year}-${String(lastPay.month).padStart(2, '0')}` }
    if (lastPay.status === 'ok') insights.push({ text: 'La nómina de {period} llegó el {date}: {amount}, lo mismo que su líquido.', params: { ...p, date: lastPay.txn!.date, amount: money(lastPay.txn!.amount) }, tone: 'success', icon: 'i-lucide-badge-check', to: '#pay' })
    else if (lastPay.status === 'diff') insights.push({ text: 'La nómina de {period} llegó el {date}: {amount}, {diff} distinto de su líquido.', params: { ...p, date: lastPay.txn!.date, amount: money(lastPay.txn!.amount), diff: fmtMoney(lastPay.diff, 'EUR', true) }, tone: 'warning', icon: 'i-lucide-scale', to: '#pay' })
    else if (lastPay.status === 'missing') insights.push({ text: 'No encuentro el ingreso de la nómina de {period} ({amount}).', params: { ...p, amount: money(lastPay.net) }, tone: 'warning', icon: 'i-lucide-search-x', to: '#pay' })
  }
  if (pay.next && includesToday) insights.push({ text: 'Tu próxima nómina debería llegar hacia el {date}.', params: { date: pay.next }, tone: 'neutral', icon: 'i-lucide-calendar-clock', to: '#pay' })
  if (pay.salaryLike.length) insights.push({ text: 'Hay cobros que parecen nóminas sin su PDF: súbelas para cuadrarlas.', params: { n: pay.salaryLike.length }, tone: 'info', icon: 'i-lucide-file-up', to: '/nominas' })

  return {
    period, base, summary, insights, recurring, pay: { matches: pay.matches, next: pay.next, salaryLike: pay.salaryLike.map(t => ({ id: t.id, date: t.bookingDate, amount: t.amount, payee: payeeOf(t) })) },
    months: months.filter(m => m.month <= period.to.slice(0, 7)).slice(-24),
    first, uncategorised: rows.filter(r => !r.cat && r.bucket === 'spending').length, missing: [...missing], unsaved: changes.size
  }
}
export type Analysis = ReturnType<typeof analyse>
