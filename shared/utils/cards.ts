// Resumen's top cards (app/pages/index.vue). A card's label, value, hint and tone are text with {formula} holes,
// worked out on the year being looked at (cardData), so a card the user or the AI made stays right on any year.
// Formulas are a small language read by `evaluate`, never by eval: numbers, 'text', + - * / %, comparisons,
// && || !, cond ? a : b, parentheses and the functions in FNS, over the data's own fields only.
import { annual, byYear, eur, pct, taxcalc, type Payslip } from './payroll'
import { withProfile, type TaxProfile } from './renta'
import { holding, lots, quoted, type Quote } from './shares'
import { perYear } from './trends'

export type Card = { id: string, label: string, icon: string, value: string, hint: string, tone: string }

/** What a user who never changed them sees: the cards Resumen always had. */
export const DEFAULT_CARDS: Card[] = [
  { id: 'gross', label: 'Bruto', icon: 'i-lucide-banknote', value: '{eur(a.gross)}', hint: '{p ? signed(change(a.gross, p.gross)) + \' % vs año anterior\' : a.count + \' nóminas\'}', tone: '' },
  { id: 'net', label: 'Líquido', icon: 'i-lucide-wallet', value: '{eur(a.net)}', hint: '{p ? signed(change(a.net, p.net)) + \' % vs año anterior\' : pct(a.net / a.gross * 100) + \' del bruto\'}', tone: '' },
  { id: 'withheld', label: 'IRPF retenido', icon: 'i-lucide-receipt', value: '{eur(a.withheld)}', hint: 'Tipo medio {pct(a.withheld / a.estimate.base * 100 || 0)}', tone: '' },
  { id: 'rate', label: 'Retenido / bruto', icon: 'i-lucide-percent', value: '{pct(a.rate)}', hint: '{c ? signed(c.rate) + \' p.p. vs año anterior · \' : \'\'}en nómina {pct(a.printed)}', tone: '' },
  { id: 'renta', label: 'Renta: {a.estimate.refund >= 0 ? \'a devolver\' : \'a pagar\'}', icon: 'i-lucide-landmark', value: '{eur(abs(a.estimate.refund))}', hint: 'Estimación · tramo marginal {pct(a.estimate.marginal)}', tone: '{a.estimate.refund >= 0 ? \'success\' : \'error\'}' }
]

/**
 * What formulas read: `a` = the year's summary (annual() with the renta estimate, plus `rate` = IRPF retenido / bruto
 * and `printed` = the payslips' IRPF %, weighted by gross), `p` = the year before's (if any), `c` = perYear's change
 * on the same months of the year before (if any), `s` = the year's shares (shares.ts holding, with the ESPP `discount`
 * of the memories): espp paid, esppMarket (what it bought at the market price), rsu, and with the quote `q` shares,
 * value today, gain and pct (NaN without it, which eur() shows as '—').
 */
export function cardData(ps: Payslip[], profiles: Pick<TaxProfile, 'year' | 'items'>[], year: number, discount = 0, q?: Quote | null) {
  const years = byYear(ps)
  const rows = perYear(ps)
  const summary = (y: number) => {
    const list = years.get(y)
    if (!list) return undefined
    const a = annual(y, list, years.get(y + 1))
    const row = rows.find(r => r.x === String(y))
    return { ...a, estimate: taxcalc(withProfile(a.taxIn, profiles.find(p => p.year === y))), rate: row?.rate ?? NaN, printed: row?.printed ?? NaN }
  }
  const h = quoted(holding(lots(years.get(year) ?? [], q, discount)), q)
  const s = { discount, espp: h.espp, esppMarket: h.esppMarket, rsu: h.rsu, shares: h.shares, value: h.value, gain: h.gain, pct: h.pct }
  return { year, a: summary(year), p: summary(year - 1), c: perYear(ps, 'yoy').find(r => r.x === String(year)), s }
}

const finite = (v: unknown): v is number => typeof v === 'number' && Number.isFinite(v)
const es = (v: number, d = 2) => v.toLocaleString('es-ES', { maximumFractionDigits: d })
const FNS: Record<string, (...a: any[]) => unknown> = {
  eur: v => finite(v) ? eur(v) : '—',
  pct: v => finite(v) ? pct(v) : '—',
  num: (v, d = 2) => finite(v) ? es(v, d) : '—',
  signed: (v, d = 1) => finite(v) ? `${v >= 0 ? '+' : ''}${es(v, d)}` : '—',
  change: (now, before) => finite(now) && finite(before) && before ? (now - before) / Math.abs(before) * 100 : NaN,
  abs: Math.abs,
  min: Math.min,
  max: Math.max,
  round: (v, d = 0) => Math.round(v * 10 ** d) / 10 ** d
}

type Tok = { k: 'n' | 's' | 'i' | 'o', v: string }
const TOKEN = /\s*(?:(\d+(?:\.\d+)?)|'([^']*)'|([A-Za-z_]\w*)|(==|!=|>=|<=|&&|\|\||[-+*/%()<>!?:,.]))/y

/** One formula's result. Throws on a malformed formula, an unknown function or a field `data` doesn't have. */
export function evaluate(src: string, data: object): unknown {
  const toks: Tok[] = []
  for (let pos = 0; pos < src.length;) {
    TOKEN.lastIndex = pos
    const m = TOKEN.exec(src)
    if (!m) {
      if (src.slice(pos).trim()) throw new Error(`no se entiende «${src.slice(pos).trim()}»`)
      break
    }
    pos = TOKEN.lastIndex
    toks.push(m[1] ? { k: 'n', v: m[1] } : m[2] !== undefined ? { k: 's', v: m[2] } : m[3] ? { k: 'i', v: m[3] } : { k: 'o', v: m[4]! })
  }
  let i = 0
  const op = (...vs: string[]) => {
    const t = toks[i]
    if (t?.k === 'o' && vs.includes(t.v)) return (i++, t.v)
  }
  const expect = (v: string) => { if (!op(v)) throw new Error(`falta «${v}»`) }
  // A missing year (`p`) reads as undefined all the way down; a misspelt field of one that's there is an error.
  const field = (o: any, k: string, path: string) => {
    if (o == null) return undefined
    if (typeof o !== 'object' || !Object.hasOwn(o, k)) throw new Error(`no existe ${path}`)
    return o[k]
  }

  // Both sides of ?: && || are worked out (nothing has side effects); the result is JavaScript's.
  const cond = (): any => {
    const c = or()
    if (!op('?')) return c
    const yes = cond()
    expect(':')
    const no = cond()
    return c ? yes : no
  }
  const or = (): any => { let v = and(); while (op('||')) { const r = and(); v = v || r } return v }
  const and = (): any => { let v = cmp(); while (op('&&')) { const r = cmp(); v = v && r } return v }
  const cmp = (): any => {
    const l = add()
    const o = op('==', '!=', '>=', '<=', '>', '<')
    if (!o) return l
    const r = add()
    return o === '==' ? l === r : o === '!=' ? l !== r : o === '>=' ? l >= r : o === '<=' ? l <= r : o === '>' ? l > r : l < r
  }
  const add = (): any => {
    let v = mul()
    for (let o; (o = op('+', '-'));) { const r = mul(); v = o === '+' ? v + r : v - r }
    return v
  }
  const mul = (): any => {
    let v = unary()
    for (let o; (o = op('*', '/', '%'));) { const r = unary(); v = o === '*' ? v * r : o === '/' ? v / r : v % r }
    return v
  }
  const unary = (): any => {
    const o = op('-', '!')
    if (!o) return primary()
    const v = unary()
    return o === '-' ? -v : !v
  }
  const primary = (): any => {
    const t = toks[i++]
    if (!t) throw new Error('la fórmula está incompleta')
    if (t.k === 'n') return Number(t.v)
    if (t.k === 's') return t.v
    if (t.v === '(' && t.k === 'o') {
      const v = cond()
      expect(')')
      return v
    }
    if (t.k !== 'i') throw new Error(`no se esperaba «${t.v}»`)
    if (op('(')) {
      if (!Object.hasOwn(FNS, t.v)) throw new Error(`no existe la función ${t.v}`)
      const args: unknown[] = []
      if (!op(')')) {
        do args.push(cond()); while (op(','))
        expect(')')
      }
      return FNS[t.v]!(...args)
    }
    let path = t.v
    let v = field(data, t.v, path)
    while (op('.')) {
      const k = toks[i++]
      if (k?.k !== 'i') throw new Error(`falta un nombre tras «${path}.»`)
      path += `.${k.v}`
      v = field(v, k.v, path)
    }
    return v
  }

  const v = cond()
  if (i < toks.length) throw new Error(`sobra «${toks[i]!.v}»`)
  return v
}

/** A text with its {formula} holes filled: numbers in Spanish format, nothing for an empty result. */
export const fill = (text: string, data: object) => text.replace(/\{([^{}]*)\}/g, (_, src: string) => {
  const v = evaluate(src, data)
  return typeof v === 'number' ? FNS.num!(v) as string : v == null || v === false ? '' : String(v)
})

/** A card as shown: a broken formula shows as one, instead of breaking the page. */
export function showCard(card: Card, data: object): { label: string, value: string, hint: string, tone?: 'success' | 'error', error?: string } {
  try {
    const hint = fill(card.hint, data)
    const tone = fill(card.tone, data)
    return {
      label: fill(card.label, data),
      value: fill(card.value, data) || '—',
      hint: hint.charAt(0).toUpperCase() + hint.slice(1),
      tone: tone === 'success' || tone === 'error' ? tone : undefined
    }
  } catch (e: any) {
    const error = String(e?.message || e)
    return { label: card.label.replace(/\{[^{}]*\}/g, '…'), value: '—', hint: `Fórmula no válida: ${error}`, error }
  }
}

const str = (v: unknown, max: number) => String(v ?? '').trim().slice(0, max)

/** Untrusted cards (the browser, the AI) → ones safe to store: bounded, with a Lucide icon. */
export function cleanCards(v: unknown): Card[] {
  return (Array.isArray(v) ? v : []).slice(0, 12).flatMap((c: any) => {
    const card: Card = {
      id: str(c?.id, 32) || Math.random().toString(36).slice(2, 10),
      label: str(c?.label, 80),
      icon: /^i-lucide-[a-z0-9-]{1,40}$/.test(c?.icon) ? c.icon : 'i-lucide-sparkles',
      value: str(c?.value, 400),
      hint: str(c?.hint, 400),
      tone: str(c?.tone, 200)
    }
    return card.label && card.value ? [card] : []
  })
}
