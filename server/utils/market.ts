import { createError } from 'h3'
import { foreign, type DayRates } from '../../shared/utils/money'
import { cache } from './cache'
import type { Tool } from './litellm'

// Market data from Yahoo Finance's public endpoints (no key): live and past prices of shares, funds, indices and
// currency pairs (USDEUR=X = euros for 1 $), each price also in euros at its own day's rate, and a symbol search.
// Used by /api/market/quote (Resumen › Tus acciones) and by the assistant's tools (ask.ts).

const YAHOO = 'https://query1.finance.yahoo.com'
const SYMBOL = /^[\w.\-^=]{1,20}$/
const DAY = /^\d{4}-\d{2}-\d{2}$/
export type Interval = '1d' | '1wk' | '1mo'

// ponytail: per-process memo for 60 s; move to cache.wrap if several replicas hit Yahoo's rate limit.
const memo = new Map<string, { at: number, value: Promise<any> }>()
function yahoo(path: string): Promise<any> {
  const hit = memo.get(path)
  if (hit && Date.now() - hit.at < 60_000) return hit.value
  if (memo.size > 500) memo.clear()
  const value = (async () => {
    const res = await fetch(YAHOO + path, { headers: { 'User-Agent': 'Mozilla/5.0' }, signal: AbortSignal.timeout(10_000) })
      .catch(() => { throw createError({ statusCode: 502, statusMessage: 'No se pudo consultar Yahoo Finance' }) })
    const body = await res.json().catch(() => ({})) as any
    if (res.status === 404 || body?.chart?.error?.code === 'Not Found') throw createError({ statusCode: 404, statusMessage: 'Ese símbolo no existe o no tiene datos' })
    if (!res.ok) throw createError({ statusCode: 502, statusMessage: `Yahoo Finance respondió ${res.status}` })
    return body
  })()
  memo.set(path, { at: Date.now(), value })
  value.catch(() => memo.delete(path))
  return value
}

type Chart = { meta: any, timestamp?: number[], indicators: { quote: { close: (number | null)[] }[] } }

/** A chart's closes by the exchange's own day (YYYY-MM-DD), oldest first; the last one may be today's live price. */
export function closes(c: Chart): [string, number][] {
  // Bars start at the exchange's local midnight, daylight saving included: a fixed UTC offset would move summer ones a day back.
  const day = new Intl.DateTimeFormat('en-CA', { timeZone: c.meta?.exchangeTimezoneName || 'UTC' })
  const out = new Map<string, number>()
  for (const [i, t] of (c.timestamp || []).entries()) {
    const close = c.indicators.quote[0]?.close[i]
    if (close != null) out.set(day.format(t * 1000), close)
  }
  return [...out]
}

/** A price chart and its currency's chart against the euro (none for euros) → the Quote the app and the assistant use. */
export function toQuote(c: Chart, fx?: Chart): Quote {
  const m = c.meta
  // Prices in pence or cents (GBp, ZAc): the rate is per pound or rand.
  const minor = /^[A-Z]{2}[a-z]$/.test(m.currency) ? 100 : 1
  const rates = fx ? closes(fx) : []
  const rateAt = (day: string) => fx ? rates.findLast(([d]) => d <= day)?.[1] ?? NaN : 1
  const rate = (fx ? fx.meta.regularMarketPrice : 1) / minor
  return {
    symbol: m.symbol, name: m.longName || m.shortName || m.symbol, exchange: m.fullExchangeName || m.exchangeName || '', currency: m.currency,
    price: m.regularMarketPrice, eur: m.regularMarketPrice * rate, rate, time: new Date(m.regularMarketTime * 1000).toISOString(),
    points: closes(c).map(([date, close]) => ({ date, close, eur: close * rateAt(date) / minor })).filter(p => Number.isFinite(p.eur))
  }
}

const seconds = (day: string) => {
  if (!DAY.test(day) || Number.isNaN(Date.parse(day))) throw createError({ statusCode: 400, statusMessage: `Fecha no válida: ${day} (YYYY-MM-DD)` })
  return Date.parse(day) / 1000
}

/** Live price and closes (monthly since it listed, or `interval` from `from` to `to`), in its currency and in euros. */
export async function quote(symbol: string, o: { interval?: Interval, from?: string, to?: string } = {}): Promise<Quote> {
  symbol = String(symbol || '').trim().toUpperCase()
  if (!SYMBOL.test(symbol)) throw createError({ statusCode: 400, statusMessage: 'Símbolo no válido' })
  // From `from`, else from the start: range=max turns monthly bars into quarterly ones.
  const span = `period1=${o.from ? seconds(o.from) : 0}&period2=${o.to ? seconds(o.to) + 86_400 : Math.floor(Date.now() / 1000)}`
  const chart = async (s: string) => (await yahoo(`/v8/finance/chart/${encodeURIComponent(s)}?interval=${o.interval || '1mo'}&${span}`)).chart.result[0] as Chart
  const c = await chart(symbol)
  const currency = String(c.meta.currency || 'EUR').toUpperCase()
  return toQuote(c, currency === 'EUR' ? undefined : await chart(`${currency}EUR=X`))
}

/**
 * Euros for 1 unit of each currency, every trading day from `from`'s year to today (Yahoo's daily closes): what a
 * movement in pounds or dollars was worth on its day. A currency Yahoo can't give is left out (shown as unconverted).
 * Past days don't change, so a year's series is kept 6 h.
 */
export async function eurHistory(currencies: string[], from: string): Promise<DayRates> {
  const year = /^\d{4}/.test(from) ? from.slice(0, 4) : String(new Date().getFullYear())
  const series = async (c: string) => cache.wrap(`fx:${c}:${year}`, 6 * 3600, async () => {
    const body = await yahoo(`/v8/finance/chart/${c}EUR=X?interval=1d&period1=${Date.parse(`${year}-01-01`) / 1000}&period2=${Math.floor(Date.now() / 1000)}`)
    return closes(body.chart.result[0])
  }).catch(() => [] as [string, number][])
  const wanted = [...new Set(currencies)].filter(foreign)
  return Object.fromEntries((await Promise.all(wanted.map(async c => [c, await series(c)] as const))).filter(([, s]) => s.length))
}

/** Symbols whose name matches, e.g. "Apple" → AAPL. */
export async function searchSymbols(text: string) {
  const { quotes = [] } = await yahoo(`/v1/finance/search?q=${encodeURIComponent(text.slice(0, 60))}&quotesCount=8&newsCount=0`)
  return (quotes as any[]).filter(q => q.symbol).map(q => ({ symbol: q.symbol, name: q.longname || q.shortname || '', exchange: q.exchDisp || '', type: q.quoteType || '' }))
}

const r4 = (v: number) => Math.round(v * 10_000) / 10_000
/** A price for the model: 4 decimals below 10 (exchange rates, pence), else cents; the extra digits only cost tokens. */
const px = (v: number) => Math.abs(v) < 10 ? r4(v) : Math.round(v * 100) / 100
// Where each answer's data came from: the model cites it and the chat shows it with its tool call.
const SOURCE = { fuente: 'Yahoo Finance' }
// ponytail: the last 300 closes go back to the model; a longer span should ask for a wider interval.
const MAX_POINTS = 300

/** The assistant's market tools (llmStream's `tools`). */
export const marketTools: Tool[] = [
  {
    name: 'buscar_valor',
    description: 'Busca en Yahoo Finance el símbolo (ticker) de una empresa, fondo, índice o divisa a partir de su nombre.',
    parameters: { type: 'object', properties: { texto: { type: 'string', description: 'Nombre o parte de él, p. ej. "Apple" o "Santander"' } }, required: ['texto'] },
    run: async ({ texto }) => ({ ...SOURCE, url: `https://finance.yahoo.com/lookup?s=${encodeURIComponent(String(texto || ''))}`, resultados: await searchSymbols(String(texto || '')) })
  },
  {
    name: 'cotizacion',
    description: 'Precio en tiempo real de un símbolo, en su moneda y en euros al cambio de ahora, y su histórico de cierres (también en euros, al cambio de cada día). '
      + 'Para acciones (IBM, AAPL, SAN.MC), fondos, índices (^GSPC) y tipos de cambio: USDEUR=X son los euros por 1 dólar, EURUSD=X los dólares por 1 euro.',
    parameters: {
      type: 'object',
      properties: {
        simbolo: { type: 'string', description: 'Símbolo de Yahoo Finance' },
        desde: { type: 'string', description: 'YYYY-MM-DD, primer día del histórico; sin él, la última semana' },
        hasta: { type: 'string', description: 'YYYY-MM-DD, último día; por defecto hoy' },
        intervalo: { type: 'string', enum: ['1d', '1wk', '1mo'], description: 'Por defecto diario hasta 3 meses, semanal hasta 2 años y mensual a partir de ahí' }
      },
      required: ['simbolo']
    },
    async run({ simbolo, desde, hasta, intervalo }) {
      const from = desde ? String(desde) : new Date(Date.now() - 7 * 86_400_000).toISOString().slice(0, 10)
      const days = ((hasta ? seconds(String(hasta)) : Date.now() / 1000) - seconds(from)) / 86_400
      const interval = ['1d', '1wk', '1mo'].includes(intervalo) ? intervalo : days <= 92 ? '1d' : days <= 730 ? '1wk' : '1mo'
      const q = await quote(String(simbolo || ''), { interval, from, to: hasta ? String(hasta) : undefined })
      const points = q.points.slice(-MAX_POINTS)
      return {
        ...SOURCE, url: `https://finance.yahoo.com/quote/${encodeURIComponent(q.symbol)}`,
        ...q, price: px(q.price), eur: px(q.eur), rate: r4(q.rate), interval, desde: points[0]?.date, hasta: points.at(-1)?.date,
        points: points.map(p => [p.date, px(p.close), px(p.eur)]),
        points_format: '[fecha, cierre en su moneda, cierre en euros]'
      }
    }
  }
]
