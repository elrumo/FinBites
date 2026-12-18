// Understanding the money (Análisis). Pure, so the server runs it on the user's movements (server/utils/analysis.ts)
// and the tests on fixtures:
// - who a movement is with (merchantKey) and its category when nobody chose one: the user's rules ("all of Mercadona
//   is Compras"), then guessCategory's list of payees well known in Spain;
// - money moving between two of the user's own accounts (ownTransfers), to themself by name (isUser) or to pay a card
//   that's in the app (cardIssuers): neither income nor spending, but «Entre tus cuentas»;
// - each payslip's deposit in the bank (matchPayslips);
// - a linked portfolio's buys, sells and dividends against its cash account's movements (investments.ts mirrors): the
//   cash account's side is filed as investment or income, the portfolio's never counts (it's the same money);
// - recurring charges and subscriptions (recurringCharges);
// - each month's in, out, saved and where it went, and what stands out (analyse).
// Amounts are integer cents in euros: other currencies at today's rate, and without one they're left out and named.
import { fmtMoney, inEuros, type Account, type DayRates, type Txn } from './money'
import { cleanDomain, profileKeys, type PayeeProfile } from './profiles'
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

/** A payee's key for its page and its history: merchantKey, else the payee as written (one with only numbers). */
export const payeeKey = (t: Pick<Txn, 'counterparty' | 'description'>) => merchantKey(t) || payeeOf(t)

/**
 * The payee keys that are one company with `key`, among `keys`: a one-word key is a company as a bank or card names
 * it («Uber», «Google»), so it and every key that starts with it («uber eats», «google cloud») go together, whichever
 * account each came from and however its bank wrote it. ponytail: a one-word key that's a common word («bar») gathers
 * unrelated payees; a profile's website or contact (profileKeys) is the precise way.
 */
export function companyKeys(keys: Iterable<string>, key: string) {
  const all = [...new Set(keys)]
  const head = key.split(' ')[0]!
  return head && all.includes(head) ? all.filter(k => k === head || k.startsWith(`${head} `)) : [key]
}

/** Every key of `key`'s payee: the same company (companyKeys) and every payee of the same contact or website. */
export function payeeKeys(ts: Pick<Txn, 'counterparty' | 'description'>[], key: string, profiles: PayeeProfile[] = []) {
  const all = ts.map(payeeKey)
  return [...new Set(profileKeys(profiles, key).flatMap(k => companyKeys(all, k)))]
}

/** The payees a search names by who they are: their profile's name or website («carrefour» → Carrefour, carrefour.es). */
export function profilesNamed(profiles: PayeeProfile[], q: string) {
  const want = plain(q.trim())
  return want ? profiles.filter(p => plain(p.name).includes(want) || !!p.domain?.includes(want)) : []
}

/**
 * The movements of the payees `named` (profilesNamed) and of every payee of their company (payeeKeys), newest first:
 * what a search finds beyond the bank's text («CARREF AUGUSTA», which the AI named Carrefour).
 */
export function namedTxnIds(ts: Pick<Txn, 'id' | 'counterparty' | 'description' | 'bookingDate'>[], named: PayeeProfile[], profiles: PayeeProfile[]) {
  const keys = new Set(named.flatMap(p => payeeKeys(ts, p.key, profiles)))
  return ts.filter(t => keys.has(payeeKey(t))).sort((a, b) => a.bookingDate < b.bookingDate ? 1 : a.bookingDate > b.bookingDate ? -1 : 0).map(t => t.id)
}

/**
 * The movements like `ids` (the same payee: payeeKeys) that an edit giving them `category` and the secondary
 * `subcategories` would change, newest first: what to suggest filing the same way once the user files `ids`.
 */
export function similarTxns(ts: Txn[], ids: string[], change: { category?: string, subcategories?: string[] }, profiles: PayeeProfile[] = []) {
  const picked = new Set(ids)
  const keys = new Set(ts.filter(t => picked.has(t.id)).flatMap(t => payeeKey(t) ? payeeKeys(ts, payeeKey(t), profiles) : []))
  const subs = change.subcategories ?? []
  const differs = (t: Txn) => (change.category !== undefined && (t.category || '') !== change.category) || subs.some(s => !t.subcategories?.includes(s))
  return ts.filter(t => !picked.has(t.id) && keys.has(payeeKey(t)) && differs(t)).sort((a, b) => b.bookingDate.localeCompare(a.bookingDate))
}

/**
 * What merchants' own categories (a profile's `categories`, with `applyAll`) do to their movements, from every account
 * (payeeKeys): one without a category gets the first as its main one and the rest as secondary; one with a category
 * keeps it and gets them all as secondary. → the movements that change: a main category (the user's) and secondaries.
 */
export function merchantCategories(ts: Txn[], profiles: PayeeProfile[]) {
  const out = new Map<string, { category?: string, subcategories: string[] }>()
  for (const p of profiles) {
    if (!p.applyAll || !p.categories?.length) continue
    const [main, ...rest] = p.categories
    const keys = new Set(payeeKeys(ts, p.key, profiles))
    for (const t of ts) {
      if (out.has(t.id) || !keys.has(payeeKey(t))) continue
      const category = t.category || main!
      const had = t.subcategories ?? []
      const subcategories = [...new Set([...had, ...t.category ? p.categories : rest])].filter(s => s !== category)
      if (category !== t.category || subcategories.join() !== had.join()) out.set(t.id, { ...category !== t.category && { category }, subcategories })
    }
  }
  return out
}

/** The words of a text, lowercase and without accents, split at anything but a letter or a digit. */
const tokens = (s = '') => new Set(plain(s).split(/[^a-z0-9]+/).filter(Boolean))

// Payees well known in Spain, by category, in order: the first that matches wins, so «Uber Eats» is a restaurant
// before «Uber» is transport, «Amazon Prime» a subscription before «Amazon» is shopping and «Repsol Luz» a bill
// before «Repsol» is fuel. Words that also mean other things («dia», «normal») aren't here.
const KNOWN: [string, string[]][] = [
  ['ingresos', ['nomina', 'nominas', 'salario', 'sueldo', 'payroll', 'salary', 'haberes', 'pension', 'prestacion', 'sepe']],
  ['impuestos', ['agencia tributaria', 'aeat', 'hacienda', 'impuesto*', 'ibi', 'tributo*', 'dgt', 'multa', 'tgss', 'seguridad social', 'ayuntamiento', 'ajuntament', 'generalitat']],
  ['inversion', ['indexa', 'myinvestor', 'degiro', 'trade republic', 'interactive brokers', 'ibkr', 'scalable', 'finizens', 'inbestme', 'renta 4', 'bit2me', 'coinbase', 'binance', 'kraken', 'etoro', 'upvest', 'urbanitae']],
  ['ahorro', ['hucha', 'ahorro', 'savings', 'space', 'spaces']],
  ['suscripciones', ['netflix', 'spotify', 'hbo', 'max.com', 'disney', 'prime video', 'primevideo', 'amazon prime', 'amzn prime', 'youtube', 'apple.com/bill', 'itunes', 'icloud', 'apple music', 'apple one', 'google one', 'google storage', 'google play', 'chatgpt', 'openai', 'anthropic', 'claude.ai', 'adobe', 'microsoft*', 'dropbox', 'github', 'notion', 'audible', 'kindle', 'dazn', 'movistar+', 'movistar plus', 'filmin', 'skyshowtime', 'atresplayer', 'crunchyroll', 'patreon', 'twitch', 'tidal', 'deezer', 'nordvpn', '1password', 'canva', 'duolingo', 'strava', 'linkedin']],
  ['vivienda', ['alquiler', 'hipoteca', 'comunidad de propietarios', 'comunidad prop*', 'iberdrola', 'endesa', 'naturgy', 'holaluz', 'repsol luz', 'repsol electricidad', 'totalenergies', 'octopus', 'som energia', 'lucera', 'canal de isabel', 'canal isabel', 'aigues', 'aguas', 'emasesa', 'agbar', 'vodafone', 'movistar', 'telefonica', 'orange', 'jazztel', 'masmovil', 'yoigo', 'digi', 'simyo', 'pepephone', 'lowi', 'finetwork', 'euskaltel', 'parlem', 'securitas', 'prosegur']],
  ['restaurantes', ['restaurant*', 'bar', 'bares', 'cafeteria*', 'cafe', 'caffe', 'coffee', 'taberna', 'tasca', 'meson', 'pizzeria', 'pizza*', 'burger*', 'mcdonald*', 'kfc', 'telepizza', 'domino*', 'starbucks', 'glovo', 'just eat', 'justeat', 'deliveroo', 'uber eats', 'ubereats', 'five guys', 'goiko', 'montaditos', 'vips', 'foster', 'ginos', 'udon', 'wok', 'sushi*', 'kebab', 'bodega*', 'cerveceria', 'granja', 'panaderia', 'pasteleria', 'churreria', 'heladeria', 'tapas', 'braseria', 'asador', 'sidreria', 'marisqueria', 'bocadillo*', 'tgb', 'popeyes', 'taco bell', 'tim hortons', 'rodilla']],
  ['salud', ['farmacia*', 'parafarmacia', 'clinica*', 'dental', 'dentist*', 'hospital*', 'hm hospitales', 'sanitas', 'adeslas', 'dkv', 'asisa', 'mapfre salud', 'optica*', 'opticalia', 'fisio*', 'psicolog*', 'medic*', 'quiron*', 'vithas', 'laboratorio*', 'gimnasio*', 'gym', 'basic-fit', 'basic fit', 'dreamfit', 'altafit', 'vivagym', 'mcfit', 'anytime fitness', 'holmes place', 'go fit', 'synergym', 'fitness']],
  ['supermercado', ['mercadona', 'carrefour', 'lidl', 'aldi', 'dia retail', 'supermercados dia', 'supermercado*', 'eroski', 'alcampo', 'consum', 'caprabo', 'bonpreu', 'bon preu', 'condis', 'hipercor', 'supercor', 'ahorramas', 'gadis', 'froiz', 'el arbol', 'bm supermercados', 'mas y mas', 'spar', 'coviran', 'simply', 'sorli', 'ametller', 'veritas', 'leclerc', 'costco', 'makro', 'primaprix', 'plusfresc']],
  ['transporte', ['renfe', 'cabify', 'uber', 'bolt', 'freenow', 'free now', 'blablacar', 'metro', 'tmb', 'emt', 'fgc', 'alsa', 'avanza', 'monbus', 'tram', 'bicing', 'bicimad', 'valenbisi', 'parking', 'aparcamiento', 'saba', 'empark', 'telpark', 'peaje', 'autopista*', 'via-t', 'repsol', 'cepsa', 'moeve', 'bp', 'galp', 'shell', 'petronor', 'gasolinera', 'ballenoil', 'plenoil', 'petroprix', 'carburante*', 'itv', 'taller*', 'zity', 'share now', 'cooltra', 'lime', 'dott', 'taxi', 'euskotren', 'tussam']],
  ['viajes', ['ryanair', 'vueling', 'iberia', 'air europa', 'easyjet', 'volotea', 'binter', 'lufthansa', 'klm', 'air france', 'british airways', 'tap air', 'norwegian', 'wizz', 'booking', 'airbnb', 'hotel*', 'hostal', 'hostel', 'expedia', 'edreams', 'trainline', 'ouigo', 'iryo', 'avlo', 'rumbo', 'logitravel', 'parador*', 'destinia', 'atrapalo', 'skyscanner', 'aena', 'vrbo', 'rentalcars', 'europcar', 'hertz', 'sixt', 'goldcar', 'vuelo*']],
  ['ocio', ['cine*', 'cinesa', 'yelmo', 'kinepolis', 'ocine', 'teatro*', 'concierto*', 'ticketmaster', 'entradas', 'eventbrite', 'fever', 'steam', 'playstation', 'nintendo', 'xbox', 'epic games', 'museo*', 'casa del libro', 'libreria*', 'bowling', 'padel', 'playtomic', 'discoteca', 'festival*', 'zoo', 'oceanografic', 'portaventura', 'port aventura']],
  ['compras', ['amazon', 'amzn', 'aliexpress', 'shein', 'temu', 'ebay', 'zara', 'bershka', 'pull&bear', 'pull and bear', 'stradivarius', 'massimo dutti', 'oysho', 'lefties', 'mango', 'primark', 'h&m', 'uniqlo', 'decathlon', 'ikea', 'leroy merlin', 'bricomart', 'bauhaus', 'mediamarkt', 'media markt', 'fnac', 'pccomponentes', 'el corte ingles', 'corte ingles', 'apple store', 'apple.com', 'worten', 'sprinter', 'jd sports', 'foot locker', 'nike', 'adidas', 'sephora', 'druni', 'primor', 'douglas', 'flying tiger', 'wallapop', 'vinted', 'miravia', 'kiabi', 'c&a', 'springfield', 'cortefiel', 'tezenis', 'calzedonia', 'intimissimi', 'lush', 'tiendanimal', 'kiwoko', 'zooplus', 'conforama', 'zara home', 'juguete*', 'ferreteria', 'papeleria', 'estanco']],
  ['otros', ['cajero', 'reintegro', 'retirada de efectivo', 'retirada efectivo', 'atm', 'cash withdrawal', 'comision*']]
]
const KNOWN_RE = KNOWN.map(([cat, list]) => [cat, words(...list)] as const)
// Shops' one-word names, for a payee a card terminal cut short («CARREF MADRID», «MERCAD 1234»): its first word, of
// 6 letters or more, at least 60 % of the name and 2 letters short of it («entrada» isn't «entradas»). Not taxes,
// income or savings: there a cut word is too loose.
// ponytail: «EUSKAL…» reads as Euskaltel; name such a payee in KNOWN if one shows up.
const SHOPS = KNOWN.filter(([cat]) => !['ingresos', 'impuestos', 'inversion', 'ahorro', 'otros'].includes(cat))
  .flatMap(([cat, list]) => list.map(w => [cat, w.replace(/\*$/, '')] as const).filter(([, w]) => /^[a-z]{7,}$/.test(w)))
const BY_KIND: Partial<Record<Txn['kind'], string>> = { transfer: 'transferencias', buy: 'inversion', sell: 'inversion', dividend: 'ingresos', interest: 'ingresos', tax: 'impuestos', fee: 'otros' }

/** A category from the movement's kind, else from who it's with; undefined: nothing known. Salary words only for money in. */
export function guessCategory(t: Pick<Txn, 'amount' | 'kind' | 'counterparty' | 'description'>): string | undefined {
  if (BY_KIND[t.kind]) return BY_KIND[t.kind]
  const text = textOf(t)
  const known = KNOWN_RE.find(([cat, re]) => (cat !== 'ingresos' || t.amount > 0) && re.test(text))?.[0]
  if (known) return known
  const cut = merchantKey(t).split(' ')[0]!
  return cut.length >= 6 ? SHOPS.find(([, w]) => w.length >= cut.length + 2 && w.startsWith(cut) && cut.length >= w.length * 0.6)?.[0] : undefined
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
 * the bank charges it days after the card says it's paid, or before. Not before the card's own movements go back 20
 * days (cardIssuers' rule): that charge pays a statement whose purchases aren't in the app, so it stays the spending.
 * → each side's id → the other side.
 */
export function ownTransfers(ts: Txn[], userName = '', cards: Set<string> = new Set()): Map<string, Txn> {
  const me = plain(userName).split(/\s+/).filter(w => w.length > 2)
  const isMe = (t: Txn) => me.length > 0 && me.filter(w => plain(t.counterparty).includes(w)).length >= Math.min(2, me.length)
  const free = (t: Txn) => (t.categorySource !== 'user' || t.category === 'transferencias') && !BIZUM.test(textOf(t)) && PAIRABLE.has(guessCategory({ ...t, kind: 'payment' }))
  const repays = (o: Txn, i: Txn) => cards.has(i.account) && !cards.has(o.account)
  const first = new Map<string, number>()
  for (const t of ts) if (cards.has(t.account)) first.set(t.account, Math.min(first.get(t.account) ?? Infinity, dayNum(t.bookingDate)))
  // ponytail: a loan imported mid-life loses its first repayment's pair the same way; pass only cards if that matters.
  const known = (o: Txn, i: Txn) => dayNum(o.bookingDate) - first.get(i.account)! >= 20
  const ins = new Map<string, Txn[]>()
  for (const t of ts) if (t.amount > 0 && free(t)) ins.set(`${t.currency}${t.amount}`, [...(ins.get(`${t.currency}${t.amount}`) || []), t])
  const paired = new Map<string, Txn>()
  for (const o of ts.filter(t => t.amount < 0 && free(t)).sort((a, b) => a.bookingDate.localeCompare(b.bookingDate))) {
    let best: Txn | undefined
    let gap = Infinity
    for (const i of ins.get(`${o.currency}${-o.amount}`) || []) {
      const g = Math.abs(dayNum(i.bookingDate) - dayNum(o.bookingDate))
      // ponytail: 10 days fits the issuers seen (Amex charges a few days after its statement); widen if one is slower.
      if (!paired.has(i.id) && i.account !== o.account && (!repays(o, i) || known(o, i)) && g <= (repays(o, i) ? 10 : 3) && g < gap) [best, gap] = [i, g]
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

/**
 * Money to or from the user themself by name, when the other account isn't in the app (a transfer to their account
 * at another bank): their first name and another of their names, as whole words, in who it's with (or, when the bank
 * names no one, in a text that says it's a transfer). Never with a name of one word: too many people share it.
 */
export function isUser(userName = '') {
  const me = [...tokens(userName)].filter(w => w.length > 2)
  const named = (s: string) => {
    const ws = tokens(s)
    return ws.has(me[0]!) && me.slice(1).some(w => ws.has(w))
  }
  return (t: Pick<Txn, 'counterparty' | 'description'>) => me.length >= 2 && (named(t.counterparty) || (!t.counterparty?.trim() && TRANSFER.test(textOf(t)) && named(t.description)))
}

/** Words that don't say which issuer a card is from. */
const NOT_ISSUER = new Set([...NOISE, 'bank', 'banco', 'banca', 'card', 'cards', 'credit', 'credito', 'debito', 'debit', 'cuenta', 'account', 'visa', 'mastercard', 'classic', 'gold', 'platinum', 'oro', 'premium', 'the', 'and', 'europe', 'espana', 'spain', 'plc', 'personal', 'business', 'empresa'])
const CARD_TEXT = words('tarjeta*', 'card*', 'visa', 'mastercard', 'amex')
export type CardIssuer = { account: string, names: string[][], since: string, strict: boolean }

/**
 * The cards in the app that have movements of their own, each with the words a bank writes its issuer with
 * («American Express», «Amex»): its institution's, else its name's. A payment from another account to one of them is
 * money moving to the card, whose own movements are the spending, from 20 days after the card's first movement (the
 * charge before that pays purchases the app doesn't have). `strict`: the user banks there too, so the payment has to
 * say it's for a card. ponytail: 20 days fits a monthly statement charged within weeks.
 */
export function cardIssuers(accounts: Pick<Account, 'id' | 'type' | 'name' | 'customName' | 'institution'>[], ts: Pick<Txn, 'account' | 'bookingDate'>[]): CardIssuer[] {
  const first = new Map<string, string>()
  for (const t of ts) if (t.bookingDate < (first.get(t.account) ?? '9999')) first.set(t.account, t.bookingDate)
  const named = (s?: string) => [...tokens(s)].filter(w => w.length > 2 && !NOT_ISSUER.has(w) && !/^\d+$/.test(w))
  const banks = new Set(accounts.filter(a => a.type !== 'card').flatMap(a => named(a.institution?.name)))
  return accounts.flatMap((a) => {
    const since = first.get(a.id)
    const ws = named(a.institution?.name).length ? named(a.institution?.name) : named(a.customName || a.name)
    if (a.type !== 'card' || !since || !ws.length) return []
    const amex = ws.includes('amex') || (ws.includes('american') && ws.includes('express'))
    return [{ account: a.id, names: amex ? [['amex'], ['american', 'express']] : [ws], since: isoDay(dayNum(since) + 20), strict: ws.every(w => banks.has(w)) }]
  })
}

/** A payment from another account to a card in the app (cardIssuers) → that card's id. */
function paysCard(t: Txn, issuers: CardIssuer[]) {
  if (t.amount >= 0 || issuers.some(i => i.account === t.account)) return undefined
  const ws = tokens(`${t.counterparty} ${t.description}`)
  return issuers.find(i => t.bookingDate >= i.since && i.names.some(n => n.every(w => ws.has(w))) && (!i.strict || REPAID.test(textOf(t)) || CARD_TEXT.test(textOf(t))))?.account
}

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
  /** The user picked this deposit by hand (`deposits`). */
  manual?: true
}

/** The deposits the user picked by hand: payslip id → the movement that paid it (on the user, as `payDeposits`). */
export function cleanDeposits(v: unknown): Record<string, string> {
  const id = /^[\w-]{1,40}$/
  return Object.fromEntries(Object.entries(v && typeof v === 'object' ? v : {})
    .filter(([k, t]) => id.test(k) && typeof t === 'string' && id.test(t)).slice(0, 1000))
}

/** Money in that may have paid a payslip, for picking it by hand: from its month to the end of the next, nearest its net first. */
export function depositCandidates(p: Payslip, ts: Txn[]) {
  const ym = `${p.year}-${String(p.month).padStart(2, '0')}`
  const [from, to] = [`${ym}-01`, monthEnd(shiftMonth(ym, 1))]
  const net = Math.round(p.net * 100)
  return ts.filter(t => t.amount > 0 && t.currency === 'EUR' && t.bookingDate >= from && t.bookingDate <= to)
    .sort((a, b) => Math.abs(a.amount - net) - Math.abs(b.amount - net)).slice(0, 40)
    .map(t => ({ id: t.id, date: t.bookingDate, amount: t.amount, account: t.account, payee: payeeOf(t) }))
}

/**
 * Each payslip's deposit: money in between the 15th of its month and the 15th of the next, for its net to within 3 %,
 * or within 10 % when it says «nómina» or comes from the employer (whoever paid some payslip's net to the cent: the
 * payslips don't name the company). A month's payslips (with an extra pay) may come as one deposit. Best matches
 * first, each deposit for one. Payslips from before the bank's data aren't listed. `picked`: the deposits the user chose
 * (payslip id → movement), which come first; a month's payslips picked for one movement go together.
 * `salaryLike`: money in that looks like pay and paid no payslip (its PDF isn't uploaded).
 */
export function matchPayslips(payslips: Payslip[], ts: Txn[], today: string, picked = new Map<string, Txn>()) {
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

  const done = new Set<string>()
  const used = new Set<string>()
  const matches: PayMatch[] = []
  const match = (ps: Payslip[], t: Txn, net: number, manual?: true) => {
    ps.forEach(p => done.add(p.id))
    used.add(t.id)
    const diff = t.amount - net
    matches.push({
      payslips: ps.map(p => p.id), year: ps[0]!.year, month: ps[0]!.month, net, diff, status: Math.abs(diff) < 100 ? 'ok' : 'diff',
      txn: { id: t.id, date: t.bookingDate, amount: t.amount, account: t.account, payee: payeeOf(t) }, ...(manual && { manual })
    })
  }
  const byTxn = new Map<Txn, Payslip[]>()
  for (const p of payslips) { const t = picked.get(p.id); if (t) byTxn.set(t, [...(byTxn.get(t) || []), p]) }
  for (const [t, ps] of byTxn) match(ps, t, Math.round(sum(ps, p => p.net) * 100), true)

  const scored: { ps: Payslip[], t: Txn, net: number, score: number }[] = []
  for (const { ps, t, net, off } of candidates) {
    const fit = off <= 0.0005 ? 1 : off <= 0.01 ? 0.8 : off <= 0.03 ? 0.6 : off <= 0.1 ? 0.3 : 0
    const name = named(t)
    if (fit >= 0.6 || (fit && name)) scored.push({ ps, t, net, score: fit + (name ? 0.3 : 0) })
  }
  scored.sort((a, b) => b.score - a.score || Math.abs(a.t.amount - a.net) - Math.abs(b.t.amount - b.net))
  for (const s of scored) {
    if (used.has(s.t.id) || s.ps.some(p => done.has(p.id))) continue
    match(s.ps, s.t, s.net)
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
 *  the ids of the user's cards and loans (money.ts owes); `accounts`: the user's accounts, for the cards' issuers. */
export type PlanOptions = { rules?: CategoryRule[], recurring?: RecurringRules, subscriptions?: Subscription[], payslips?: Payslip[], deposits?: Record<string, string>, userName?: string, today: string, portfolios?: Map<string, string>, cards?: Set<string>, accounts?: Pick<Account, 'id' | 'type' | 'name' | 'customName' | 'institution'>[],
  /** Who payees are (their names and websites): a known payee by its profile when the bank's text doesn't say. */
  profiles?: PayeeProfile[] }

/**
 * The category each movement nobody filed by hand should have, in this order: a linked portfolio's event it is the
 * cash side of (a buy is inversion, a dividend ingresos), the user's rule for its payee, an own transfer (paired, to
 * the user by name or paying a card in the app), a payslip's deposit (ingresos), its kind, a known payee by the bank's
 * text, else by its profile («CARREF MADRID» named Carrefour, carrefour.es). Nothing
 * found: what it has stays (an AI's pick, say). → only the ones that change, plus what was found on the way. A linked
 * portfolio's own movements pair with nothing: they're mirrors.
 */
export function planCategories(ts: Txn[], o: PlanOptions) {
  const rules = new Map((o.rules || []).map(r => [r.key, r.category]))
  const mirrored = mirrors(ts, o.portfolios || new Map())
  const cash = ts.filter(t => !o.portfolios?.has(t.account) && !mirrored.has(t.id))
  const cards = o.cards || new Set<string>()
  const pairs = ownTransfers(cash, o.userName, cards)
  const issuers = cardIssuers(o.accounts || [], ts)
  const user = isUser(o.userName)
  // Unpaired, to the user by name or paying a card in the app: not a shop's, not a Bizum, not filed elsewhere by hand.
  const moving = (t: Txn) => !mirrored.has(t.id) && !BIZUM.test(textOf(t)) && PAIRABLE.has(guessCategory({ ...t, kind: 'payment' })) && (user(t) || !!paysCard(t, issuers))
  // The deposits picked by hand count whatever the movement is; the rest are looked for among money that isn't moving.
  const byId = new Map(cash.map(t => [t.id, t]))
  const picked = new Map(Object.entries(o.deposits || {}).flatMap(([p, id]) => byId.has(id) ? [[p, byId.get(id)!] as const] : []))
  const pay = matchPayslips(o.payslips || [], cash.filter(t => !pairs.has(t.id) && !cardRepaid(t, cards) && !moving(t)), o.today, picked)
  const named = new Map((o.profiles || []).filter(p => p.kind === 'business').map(p => [p.key, p]))
  const guess = (t: Txn) => {
    const p = named.get(payeeKey(t))
    return guessCategory(t) ?? (p && guessCategory({ ...t, counterparty: p.name, description: p.domain ?? '' }))
  }
  const changes = new Map<string, string>()
  for (const t of ts) {
    if (t.categorySource === 'user') continue
    const event = mirrored.get(t.id)
    const want = (event && BY_KIND[event.kind]) || (rules.get(merchantKey(t)) ?? (pairs.has(t.id) || cardRepaid(t, cards) || moving(t) ? 'transferencias' : pay.salaryDeposits.has(t.id) ? 'ingresos' : guess(t)))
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
  /** Every charge so far, oldest first (positive cents): how its price has moved. */
  charges: { date: string, amount: number }[]
  /** The account it comes out of: its last charge's, or the one the user said for one they added. */
  account?: string
  /** Found by its rhythm, said by the user, or added by them by hand (a Subscription: `id`, `domain`, no movements). */
  source: 'auto' | 'user' | 'manual'
  id?: string, domain?: string
}
/**
 * The user's say on what's recurring, by payee (merchantKey): how often for one they marked, null for one found that
 * isn't. A marked one can also say what counts as it: only payments of about `amounts` (a shop where they buy other
 * things too), from the day `from`, and the payments to `keys` too (other names of the same merchant, a price it had
 * before). On their Parse user (`recurring`).
 */
export type RecurringRule = Every | { every: Every, amounts?: number[], keys?: string[], from?: string } | null
export type RecurringRules = Record<string, RecurringRule>
/** How often a rule says its payee's payments come (null: they aren't recurring). */
export const ruleEvery = (r: RecurringRule | undefined) => r && typeof r === 'object' ? r.every : r
export function cleanRecurringRules(x: unknown): RecurringRules {
  const out: RecurringRules = {}
  if (!x || typeof x !== 'object' || Array.isArray(x)) return out
  for (const [k, v] of Object.entries(x).slice(0, 300)) {
    const o = v && typeof v === 'object' && !Array.isArray(v) ? v as Record<string, unknown> : undefined
    const every = o ? o.every : v
    if (!k.trim() || k.length > 80 || !(every === null || EVERY.some(([e]) => e === every))) continue
    if (!o || every === null) { out[k] = every as Every | null; continue }
    const amounts = Array.isArray(o.amounts) ? [...new Set(o.amounts.map(Number).filter(a => Number.isInteger(a) && a > 0 && a < 1e9))].slice(0, 20) : []
    const keys = Array.isArray(o.keys) ? [...new Set(o.keys.filter((s): s is string => typeof s === 'string' && !!s.trim() && s.length <= 80 && s !== k))].slice(0, 10) : []
    const from = typeof o.from === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(o.from) && !Number.isNaN(Date.parse(o.from)) ? o.from : undefined
    out[k] = amounts.length || keys.length || from ? { every: every as Every, ...(amounts.length && { amounts }), ...(keys.length && { keys }), ...(from && { from }) } : every as Every
  }
  return out
}

/**
 * Which recurring payment a payment out is a charge of, by what the user said: its payee's (merchantKey), or the one it's
 * another name of (`keys`); none when that one's `amounts` or `from` leave it out. ponytail: an amount within 3 % (a card
 * charge in another currency moves a little); a price rise past that counts once the user adds it.
 */
export function recurringOf(rules: RecurringRules = {}) {
  const alias = new Map<string, string>()
  for (const [k, r] of Object.entries(rules)) if (r && typeof r === 'object') for (const o of r.keys ?? []) alias.set(o, k)
  return (r: Pick<TxnRow, 't' | 'key' | 'eur'>) => {
    const key = alias.get(r.key) ?? r.key
    const rule = rules[key]
    if (!key || r.eur >= 0) return undefined
    if (rule && typeof rule === 'object' && ((rule.from && r.t.bookingDate < rule.from) || (rule.amounts && !rule.amounts.some(a => Math.abs(-r.eur - a) <= Math.max(2, a * 0.03))))) return undefined
    return key
  }
}
/**
 * A recurring payment the user adds by hand, like a subscription app: one paid from an account that isn't in the app, or
 * about to start. Euro cents; `start` its first charge; `domain` its website, for the logo. On their Parse user
 * (`subscriptions`). ponytail: euros only, and one the app also finds in the movements counts twice: delete one.
 */
export type Subscription = { id: string, name: string, amount: number, every: Every, start: string, category?: string, domain?: string, account?: string }
export function cleanSubscriptions(x: unknown): Subscription[] {
  if (!Array.isArray(x)) return []
  return x.slice(0, 100).flatMap((s) => {
    const name = typeof s?.name === 'string' ? s.name.trim().slice(0, 80) : ''
    const amount = Math.round(Number(s?.amount))
    const start = typeof s?.start === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(s.start) && !Number.isNaN(Date.parse(s.start)) ? s.start : ''
    if (typeof s?.id !== 'string' || !/^[\w-]{1,40}$/.test(s.id) || !name || !(amount > 0 && amount < 1e9) || !EVERY.some(([e]) => e === s.every) || !start) return []
    const domain = cleanDomain(s.domain)
    return [{ id: s.id, name, amount, every: s.every as Every, start, ...(typeof s.category === 'string' && s.category && s.category.length <= 40 && { category: s.category }), ...(domain && { domain }),
      ...(typeof s.account === 'string' && /^[\w-]{1,40}$/.test(s.account) && { account: s.account }) }]
  })
}
/** A subscription as a recurring payment, and the days it was charged before today (today's is its `next`). */
export function subscriptionCharges(s: Subscription, today: string): { r: Recurring, dates: string[] } {
  const dates: string[] = []
  let next = s.start
  for (let n = 1; next < today && n <= 1500; n++) {
    dates.push(next)
    next = stepDay(s.start, s.every, n)
  }
  const perMonth = EVERY.find(([e]) => e === s.every)![3]
  return {
    r: { key: `sub:${s.id}`, id: s.id, payee: s.name, ...(s.category && { category: s.category }), ...(s.domain && { domain: s.domain }), every: s.every, amount: s.amount, monthly: Math.round(s.amount * perMonth), count: dates.length, last: dates.at(-1) ?? '', next, first: s.start, source: 'manual',
      charges: dates.map(date => ({ date, amount: s.amount })), ...(s.account && { account: s.account }) },
    dates
  }
}
/** `n` intervals after a day; months keep the day of the month (31 → the month's last). */
export function stepDay(d: string, every: Every, n = 1) {
  if (every === 'week') return isoDay(dayNum(d) + 7 * n)
  const months = n * (every === 'month' ? 1 : every === 'quarter' ? 3 : 12)
  const [y, m, day] = d.split('-').map(Number) as [number, number, number]
  const first = new Date(Date.UTC(y, m - 1 + months, 1))
  const last = new Date(Date.UTC(first.getUTCFullYear(), first.getUTCMonth() + 1, 0)).getUTCDate()
  return isoDay(Math.floor(first.getTime() / DAY) + Math.min(day, last) - 1)
}
const EVERY = [['week', 6, 8, 52 / 12, 4], ['month', 26, 35, 1, 3], ['quarter', 84, 97, 1 / 3, 3], ['year', 350, 380, 1 / 12, 2]] as const
export type Every = (typeof EVERY)[number][0]

/**
 * How often charges come (oldest first, one a day, positive amounts): at a steady interval (weekly, monthly, quarterly
 * or yearly) for about the same amount. `active`: still coming (the last within 1.6 intervals); `next`: when the next
 * one should come. Undefined: no steady rhythm.
 */
export function cadence(rs: { date: string, amount: number }[], today: string) {
  if (rs.length < 2) return undefined
  const gaps = rs.slice(1).map((r, i) => dayNum(r.date) - dayNum(rs[i]!.date))
  const gap = median(gaps)
  const every = EVERY.find(([, lo, hi]) => gap >= lo && gap <= hi)
  if (!every || rs.length < every[4]) return undefined
  const amounts = rs.map(r => r.amount)
  const steady = (xs: number[], m: number, by: number) => xs.filter(x => Math.abs(x - m) <= m * by).length >= Math.ceil(xs.length * 0.7)
  if (!steady(gaps, gap, 0.25) || !steady(amounts, median(amounts), 0.2)) return undefined
  const last = rs.at(-1)!.date
  const [amount, before, earlier] = [amounts.at(-1)!, amounts.at(-2)!, amounts.at(-3) ?? amounts.at(-2)!]
  return {
    every: every[0], perMonth: every[3], gap, amount, active: dayNum(today) - dayNum(last) <= gap * 1.6, next: isoDay(dayNum(last) + Math.round(gap)),
    // A price that held and then moved (a subscription going up), not a bill that's different every month.
    ...(Math.abs(amount - before) > before * 0.01 && Math.abs(before - earlier) <= earlier * 0.01 && { change: { from: before, to: amount } })
  }
}

/** One a day, oldest first: what cadence reads. */
const daily = <T extends { t: Pick<Txn, 'bookingDate'> }>(list: T[]) => list.sort((a, b) => a.t.bookingDate.localeCompare(b.t.bookingDate)).filter((r, i, a) => i === 0 || r.t.bookingDate !== a[i - 1]!.t.bookingDate)

/**
 * Charges that come back: one payee, at a steady interval (weekly, monthly, quarterly or yearly), for about the same
 * amount, still coming (the last within 1.6 intervals); and those the user said are (`rules`, any money out, the next
 * one a step after the last, from today on), less those they said aren't. Most expensive a month first.
 */
export function recurringCharges(rows: TxnRow[], today: string, rules: RecurringRules = {}): Recurring[] {
  const groups = new Map<string, TxnRow[]>()
  const of = recurringOf(rules)
  for (const r of rows) {
    const key = of(r)
    if (key && (r.bucket === 'spending' || rules[key])) groups.set(key, [...(groups.get(key) || []), r])
  }
  const out: Recurring[] = []
  for (const [key, list] of groups) {
    if (rules[key] === null) continue
    const rs = daily(list)
    const c = cadence(rs.map(r => ({ date: r.t.bookingDate, amount: -r.eur })), today)
    const last = rs.at(-1)!
    const mine = ruleEvery(rules[key])
    if (!mine && !c?.active) continue
    let next = c?.next ?? last.t.bookingDate
    if (mine) { next = stepDay(last.t.bookingDate, mine); for (let n = 2; next < today; n++) next = stepDay(last.t.bookingDate, mine, n) }
    const every = mine ?? c!.every
    const amount = -last.eur
    out.push({
      key, payee: payeeOf(last.t), category: last.cat, every, amount, monthly: Math.round(amount * EVERY.find(([e]) => e === every)![3]), count: rs.length,
      first: rs[0]!.t.bookingDate, last: last.t.bookingDate, next, ...(c?.change && { change: c.change }), source: mine ? 'user' : 'auto',
      charges: rs.map(r => ({ date: r.t.bookingDate, amount: -r.eur })), ...(last.t.account && { account: last.t.account })
    })
  }
  return out.sort((a, b) => b.monthly - a.monthly)
}

/**
 * The recurring payments page: each one, what they cost a month and a year, the ones coming in the next 90 days (each
 * repeat, from a few days late on), what they cost month by month (the last 24) and year by year, and the year's
 * charges, for the calendar. Euro cents, positive; the months from the first with a charge.
 */
export function recurringView(ts: Txn[], o: AnalysisOptions) {
  const { rows, recurring } = analysisRows(ts, o)
  const keys = new Set(recurring.map(r => r.key))
  const of = recurringOf(o.recurring)
  // What went out: their movements, and the days the user's own ones were charged (no movement: no `id`).
  const paid: { date: string, key: string, payee: string, amount: number, id?: string }[] = [
    ...rows.flatMap((r) => {
      const key = of(r)
      return key && keys.has(key) ? [{ date: r.t.bookingDate, key, payee: payeeOf(r.t), amount: -r.eur, id: r.t.id }] : []
    }),
    ...(o.subscriptions ?? []).flatMap(s => subscriptionCharges(s, o.today).dates.map(date => ({ date, key: `sub:${s.id}`, payee: s.name, amount: s.amount })))
  ]
  const now = o.today.slice(0, 7)
  const months = Array.from({ length: 24 }, (_, i) => ({ month: shiftMonth(now, i - 23), total: 0, count: 0 }))
  const byMonth = new Map(months.map(m => [m.month, m]))
  const years = new Map<string, { year: string, total: number, count: number }>()
  for (const p of paid) {
    const m = byMonth.get(p.date.slice(0, 7))
    if (m) { m.total += p.amount; m.count++ }
    const y = years.get(p.date.slice(0, 4)) ?? { year: p.date.slice(0, 4), total: 0, count: 0 }
    y.total += p.amount
    y.count++
    years.set(y.year, y)
  }
  // Found ones from three days back (a charge a little late); the user's own from today (before, they're in `past`).
  const from = isoDay(dayNum(o.today) - 3), until = isoDay(dayNum(o.today) + 90)
  const upcoming = recurring.flatMap((r) => {
    const out: { date: string, key: string, payee: string, amount: number }[] = []
    for (let n = 0, d = r.next; d <= until && out.length < 60; d = stepDay(r.next, r.every, ++n)) if (d >= (r.source === 'manual' ? o.today : from)) out.push({ date: d, key: r.key, payee: r.payee, amount: r.amount })
    return out
  }).sort((a, b) => a.date.localeCompare(b.date) || b.amount - a.amount)
  const since = isoDay(dayNum(o.today) - 366)
  return {
    items: recurring, monthly: sum(recurring, r => r.monthly), upcoming, months: months.slice(Math.max(0, months.findIndex(m => m.count))),
    years: [...years.values()].sort((a, b) => a.year.localeCompare(b.year)),
    past: paid.filter(p => p.date >= since).sort((a, b) => b.date.localeCompare(a.date))
  }
}

// ---- A payee's history ----
const monday = (d: string) => { const n = dayNum(d); return isoDay(n - ((n + 3) % 7)) }
export type PayeeHistory = {
  key: string, payee: string, category?: string, currency: string, count: number
  /** Money to them and from them, positive minor units of `currency`. */
  out: number, in: number
  /** The way most of the money goes; `average`, `thisYear` and `next` are of that way. */
  dir: 'out' | 'in', average: number, thisYear: number, first: string, last: string
  /** Each month from the first (up to 36 back) to today's; each week of the last 26 when they're weekly or frequent. */
  months: { month: string, out: number, in: number, count: number }[]
  weeks?: { week: string, out: number, in: number, count: number }[]
  /** Their rhythm, if steady; `next` (the median of the last three) and `yearly` while it still comes. */
  every?: Every, active?: boolean, next?: { date: string, amount: number }, yearly?: number
  /** Newest first. */
  ids: string[]
}

/**
 * One payee's movements (those with the same payeeKey) → what the payee page shows: totals, month by month (and week
 * by week), how often they come and the next one. In the currency of the newest; ponytail: others are left out (a
 * payee paid in two currencies is rare).
 */
export function payeeHistory(ts: Txn[], today: string): PayeeHistory | undefined {
  const newest = [...ts].sort((a, b) => a.bookingDate !== b.bookingDate ? (a.bookingDate < b.bookingDate ? 1 : -1) : a.id === b.id ? 0 : a.id < b.id ? 1 : -1)
  const head = newest[0]
  if (!head) return undefined
  const list = newest.filter(t => t.currency === head.currency)
  const out = sum(list.filter(t => t.amount < 0), t => -t.amount)
  const into = sum(list.filter(t => t.amount > 0), t => t.amount)
  const dir = out >= into ? 'out' : 'in'
  const main = list.filter(t => dir === 'out' ? t.amount < 0 : t.amount > 0)
  const size = (t: Txn) => Math.abs(t.amount)
  const first = list.at(-1)!.bookingDate
  const now = today.slice(0, 7)
  const months: PayeeHistory['months'] = []
  for (let m = first.slice(0, 7) > shiftMonth(now, -35) ? first.slice(0, 7) : shiftMonth(now, -35); m <= now; m = shiftMonth(m, 1)) months.push({ month: m, out: 0, in: 0, count: 0 })
  const at = new Map(months.map(m => [m.month, m]))
  for (const t of list) {
    const m = at.get(t.bookingDate.slice(0, 7))
    if (!m) continue
    m.count++
    if (t.amount < 0) m.out -= t.amount
    else m.in += t.amount
  }
  const c = cadence(daily(main.map(t => ({ t }))).map(r => ({ date: r.t.bookingDate, amount: size(r.t) })), today)
  const span = Math.max(1, dayNum(today) - dayNum(first))
  let weeks: PayeeHistory['weeks']
  if (c?.every === 'week' || (main.length >= 8 && span / main.length < 14)) {
    weeks = []
    const start = dayNum(monday(today)) - 25 * 7
    for (let w = 0; w < 26; w++) weeks.push({ week: isoDay(start + w * 7), out: 0, in: 0, count: 0 })
    for (const t of list) {
      const w = weeks[Math.floor((dayNum(t.bookingDate) - start) / 7)]
      if (!w) continue
      w.count++
      if (t.amount < 0) w.out -= t.amount
      else w.in += t.amount
    }
  }
  const lastThree = main.slice(0, 3).map(size)
  return {
    key: payeeKey(head), payee: payeeOf(head), category: head.category || undefined, currency: head.currency, count: list.length,
    out, in: into, dir, average: Math.round(sum(main, size) / Math.max(1, main.length)),
    thisYear: sum(main.filter(t => t.bookingDate.startsWith(today.slice(0, 4))), size), first, last: head.bookingDate,
    months, ...(weeks && { weeks }),
    ...(c && { every: c.every, active: c.active }),
    ...(c?.active && { next: { date: c.next, amount: Math.round(median(lastThree)) }, yearly: Math.round(median(lastThree) * c.perMonth * 12) }),
    ids: list.map(t => t.id)
  }
}

// ---- Months, periods and what stands out ----
/** transfer: own money moving (not counted); saving: put into savings or investments; income; spending (refunds net it). */
export type Bucket = 'income' | 'spending' | 'saving' | 'transfer'
/** `trade`: a buy or sell inside a savings or investment account, a transfer that isn't money moving between accounts. */
export type TxnRow = { t: Txn, cat?: string, key: string, eur: number, bucket: Bucket, trade?: boolean }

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
  /** «Entre tus cuentas»: what went out of one of the user's accounts to another (or to them, or to a card in the
   *  app), positive, and to whom, biggest first. Not income, spending or saving. */
  moved: number
  moves: { key: string, payee: string, amount: number, count: number }[]
}

function summarise(rows: TxnRow[], fixed: (r: TxnRow) => boolean): PeriodSummary {
  const s = { income: 0, spending: 0, saving: 0, fixed: 0, count: rows.length }
  const cats = new Map<string, { id: string, amount: number, count: number }>()
  const shops = new Map<string, PeriodSummary['merchants'][number]>()
  const moves = new Map<string, PeriodSummary['moves'][number]>()
  let moved = 0
  for (const r of rows) {
    if (moving(r)) {
      moved -= r.eur
      const k = r.key || payeeOf(r.t)
      const m = moves.get(k) ?? moves.set(k, { key: k, payee: payeeOf(r.t), amount: 0, count: 0 }).get(k)!
      m.amount -= r.eur
      m.count++
    }
    if (r.bucket === 'income') s.income += r.eur
    else if (r.bucket === 'saving') s.saving -= r.eur
    else if (r.bucket === 'spending') {
      s.spending -= r.eur
      if (fixed(r)) s.fixed -= r.eur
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
      .map(r => ({ id: r.t.id, date: r.t.bookingDate, payee: payeeOf(r.t), amount: -r.eur, category: r.cat })),
    moved,
    moves: [...moves.values()].sort((a, b) => b.amount - a.amount).slice(0, 15)
  }
}

/** Money out of one of the user's accounts to another of theirs (not a trade inside a savings account). */
const moving = (r: TxnRow) => r.bucket === 'transfer' && !r.trade && r.eur < 0

export type Insight = {
  /** A dictionary key (Spanish) and its values: `period` is 'YYYY-MM', `date` a day, `category` an id; the page words them. */
  text: string, params?: Record<string, string | number>
  tone: 'success' | 'warning' | 'error' | 'info' | 'neutral', icon: string, to?: string
}

/** 'YYYY-MM' (a month), 'YYYY' (a year), '12m' (the last twelve months) or 'all' (everything, with no usual to
 *  compare with) → its first and last day. */
export function periodRange(id: string, today: string): { id: string, from: string, to: string, months: number } {
  if (id === 'all') return { id, from: '0000-01-01', to: today, months: 0 }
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

/** Every movement that counts, in euros, with its category (the stored one, or the one it should have) and bucket. */
function analysisRows(ts: Txn[], o: AnalysisOptions) {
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
    // Money in filed as investment (a dividend, a stock plan or a broker paying this account) is income: it was never
    // counted as saved here. A sale of a portfolio in the app (mirrors) is savings taken out: its buy counted as saved.
    const back = cat === 'inversion' && t.amount > 0 && (mirrored.get(t.id)?.kind ?? t.kind) !== 'sell'
    const b = bucketOf(t, cat)
    const bucket = cat === 'transferencias' && saved(t) ? 'saving' : trade(t) ? 'transfer' : b === 'saving' && back ? 'income' : b
    rows.push({ t, cat, key: merchantKey(t), eur, bucket, ...(trade(t) && { trade: true }) })
  }
  const recurring = [...recurringCharges(rows, o.today, o.recurring), ...(o.subscriptions ?? []).map(s => subscriptionCharges(s, o.today).r)]
    .sort((a, b) => b.monthly - a.monthly)
  const keys = new Set(recurring.map(r => r.key)), of = recurringOf(o.recurring)
  // A charge of a recurring payment, or money back from one's payee.
  const fixed = (r: TxnRow) => keys.has(r.eur < 0 ? of(r) ?? '' : r.key)
  return { rows, changes, pay, missing, recurring, fixed }
}

/** What one of Análisis's figures is made of: `bucket` (income, spending, saving, fixed or moved), optionally one
 *  category ('-': none) or payee key, in the period → its movements, newest first, each with its category, bucket and euros. */
export type ItemsFilter = { bucket?: 'income' | 'spending' | 'saving' | 'fixed' | 'moved', category?: string, key?: string }
export function analysisItems(ts: Txn[], o: AnalysisOptions, f: ItemsFilter) {
  const { rows, fixed } = analysisRows(ts, o)
  const period = periodRange(o.period || o.today.slice(0, 7), o.today)
  const fits = (r: TxnRow) => f.bucket === 'moved' ? moving(r) : f.bucket === 'fixed' ? r.bucket === 'spending' && fixed(r) : !f.bucket || r.bucket === f.bucket
  const list = rows.filter(r => r.t.bookingDate >= period.from && r.t.bookingDate <= period.to && fits(r)
    && (f.category === undefined || (r.cat || '-') === f.category) && (f.key === undefined || (r.key || payeeOf(r.t)) === f.key))
  list.sort((a, b) => a.t.bookingDate !== b.t.bookingDate ? (a.t.bookingDate < b.t.bookingDate ? 1 : -1) : a.t.id < b.t.id ? 1 : -1)
  return {
    period, total: -sum(list, r => r.eur) * (f.bucket === 'income' ? -1 : 1),
    items: list.map(r => ({ ...r.t, category: r.cat, eur: r.eur, bucket: r.bucket }))
  }
}

/**
 * Everything the Análisis page shows for a period: its totals by category and payee against the user's usual (the
 * average of the 3 months before, or of the 12 before a year), the months around it, recurring charges, payslips
 * matched to deposits and what stands out (insights).
 */
export function analyse(ts: Txn[], o: AnalysisOptions) {
  const { rows, changes, pay, missing, recurring, fixed } = analysisRows(ts, o)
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
      if (fixed(r)) m.fixed -= r.eur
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
    for (const r of recurring.filter(r => includesToday && r.source !== 'manual' && dayNum(o.today) - dayNum(r.first) <= 62 && r.every !== 'year').slice(0, 2)) insights.push({ text: 'Nuevo cargo periódico: {payee}, {amount}.', params: { payee: r.payee, amount: money(r.amount) }, tone: 'info', icon: 'i-lucide-sparkle', to: `q:${r.payee}` })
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
    months: months.filter(m => m.month <= period.to.slice(0, 7)).slice(period.id === 'all' ? 0 : -24),
    first, uncategorised: rows.filter(r => !r.cat && r.bucket === 'spending').length, missing: [...missing], unsaved: changes.size
  }
}
export type Analysis = ReturnType<typeof analyse>
