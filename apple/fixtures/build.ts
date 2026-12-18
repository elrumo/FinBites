// Parity fixtures for the native app: inputs and what the TypeScript code makes of them, as JSON. The Swift port of
// shared/utils (FinanceCore) and of the AI prompts (FinanceAI) loads these in its tests and must produce the same
// values, to the cent, and the same prompt text, to the character. See apple/docs/PARITY.md.
//   bun apple/fixtures/generate.ts      writes them (after a change to shared/utils or to a prompt)
//   tests/apple-fixtures.test.ts        fails while they're stale, so the Swift side hears about the change
// JSON has no NaN or ±Infinity: they're written as the strings "NaN", "Infinity" and "-Infinity".
import { getDocumentProxy } from 'unpdf'
import * as payroll from '../../shared/utils/payroll'
import * as renta from '../../shared/utils/renta'
import * as rentaLaw from '../../shared/utils/rentaLaw'
import * as cards from '../../shared/utils/cards'
import * as trends from '../../shared/utils/trends'
import * as shares from '../../shared/utils/shares'
import * as dashboards from '../../shared/utils/dashboards'
import * as memories from '../../shared/utils/memories'
import { demoPayslips } from '../../shared/utils/demo'
import { LANGUAGES, languageRule, type Lang } from '../../shared/utils/i18n'
import { moneyFixtures, statementFixtures } from './money'
import * as workdocs from '../../shared/utils/workdocs'

/** Made-up work documents for the assistant's buscar_documentos and its prompt. */
const WORK_DOCS: workdocs.WorkDoc[] = [
  { id: 'c', kind: 'convenio', name: 'Convenio de oficinas', text: 'CAPÍTULO V. Jornada y vacaciones\n\nArtículo 25. Vacaciones. El personal disfrutará de 23 días laborables de vacaciones retribuidas al año.\n\nArtículo 26. Permisos retribuidos. Quince días naturales por matrimonio; dos días por nacimiento de un familiar.\n\nArtículo 31. Plus de transporte. Se abonará un plus de transporte de 120 euros mensuales en once pagas.' },
  { id: 'k', kind: 'contrato', name: 'Contrato', text: 'Contrato indefinido. Jornada completa de 40 horas semanales.\nSalario bruto anual de 45.000 euros en 14 pagas, con las extraordinarias prorrateadas.' }
]

const { annual, byPeriod, byYear, category, cats, check, checked, clean, eur, pct, periodLabel, periodsLabel, readingFor, round, sameSlip, tagOf, taxcalc } = payroll
type Payslip = payroll.Payslip
type Item = payroll.Item

/** The server's modules read shared/utils through Nitro's auto-imports: here they're globals, like there. */
async function serverModules() {
  Object.assign(globalThis, payroll, renta, rentaLaw, cards, trends, shares, dashboards, memories, { createError: (o: any) => Object.assign(new Error(o.statusMessage), o) })
  const [payslips, cardsAi, rentaAi, ask, market, memoryAi, concepts, docsAi] = await Promise.all([
    import('../../server/utils/payslips'), import('../../server/utils/cards'), import('../../server/utils/renta'),
    import('../../server/utils/askPrompt'), import('../../server/utils/market'), import('../../server/utils/memories'),
    import('../../server/utils/concepts'), import('../../server/utils/workdocs')
  ])
  Object.assign(globalThis, payslips, cardsAi, rentaAi, market, memoryAi)
  return { payslips, cardsAi, rentaAi, ask, market, memoryAi, concepts, docsAi }
}

/** The day the prompts are rendered on (they say what day it is). */
export const TODAY = new Date('2026-12-15T10:00:00Z')

const slip = (id: string, year: number, month: number, items: Item[], extra: Partial<Payslip> = {}): Payslip => {
  const gross = round(payroll.sum(items, x => x[1]))
  const ded = round(payroll.sum(items, x => x[2]))
  return {
    id, createdAt: new Date(Date.UTC(year, month - 1, 28, 12)).toISOString(),
    ...checked({ year, month, kind: 'Ordinaria', items, employer: [], gross, ded, net: round(gross - ded), rate: 0, ssbase: 0, ssacc: 0, taxbaseacc: 0, taxacc: 0, pensionMonthly: 0, ...extra })
  } as Payslip
}

/**
 * The demo's 23 payslips (2025 and 2026, every one adds up) and some that test the edges in 2024: lines without
 * tags (named the old way), two payslips in one month, RSU with the company's IRPF on them, a pension
 * contribution, an advance, and one that doesn't add up.
 */
export function inputPayslips(): Payslip[] {
  const edge: Payslip[] = [
    slip('e-2024-05', 2024, 5, [
      ['Salario base', 2500, 0], ['Plus convenio', 150, 0], ['Atrasos convenio 2023', 320.5, 0], ['Bonus año anterior', 1800, 0], ['Dietas viaje', 85.4, 0],
      ['Retención IRPF', 0, 905.38], ['Cotización contingencias comunes', 0, 226.04], ['Desempleo', 0, 74.55], ['Formación profesional', 0, 4.81], ['MEI', 0, 6.25],
      ['Anticipo nómina', 0, 400], ['Seguro de vida (especie)', 12.3, 12.3]
    ], { rate: 18.5, ssbase: 4809.6, ssacc: 1530.2, taxbaseacc: 24410.9, taxacc: 4120.33, pensionMonthly: 100, employer: [['Contingencias comunes empresa', 1135.07], ['Desempleo empresa', 264.53]] }),
    slip('e-2024-06a', 2024, 6, [
      ['Salario base', 2500, 0, 'fixed'], ['RSU Vesting', 4200, 0, 'shares'], ['Ingreso a cuenta RSU', 777, 777, 'tax'],
      ['Retención IRPF', 0, 462.5, 'tax'], ['Cotización C.C.', 0, 117.5, 'ss'], ['Compra acciones ESPP', 0, 250, 'shares'], ['Cuota sindical', 0, 15, 'other']
    ], { rate: 18.5, ssbase: 2500, ssacc: 1647.7, taxbaseacc: 31110.9, taxacc: 4582.83, pensionMonthly: 100 }),
    slip('e-2024-06b', 2024, 6, [['Paga extra junio', 2500, 0], ['Retención IRPF', 0, 462.5], ['Cotización C.C.', 0, 117.5]], { kind: 'Paga extra', rate: 18.5 }),
    { ...slip('e-2024-07', 2024, 7, [['Salario base', 2500, 0, 'fixed'], ['Retención IRPF', 0, 462.5, 'tax']]), net: 2000, ...checked({ items: [['Salario base', 2500, 0, 'fixed'], ['Retención IRPF', 0, 462.5, 'tax']], gross: 2500, ded: 462.5, net: 2000 }) }
  ]
  return [...edge, ...demoPayslips()]
}

/** One profile per demo year, with items of several kinds. */
export function inputProfiles(): renta.TaxProfile[] {
  return [
    renta.cleanProfile({ year: 2025, facts: ['Vive de alquiler en Madrid desde 2022, 950 €/mes', 'Sin hijos'], items: [{ kind: 'extraDed', label: 'Alquiler vivienda habitual (Madrid)', amount: 1000, note: '30 % hasta 1.237,20 €' }, { kind: 'savings', label: 'Venta de acciones ESPP', amount: 1250.4, note: 'Ganancia patrimonial' }, { kind: 'withheld', label: 'Retención de dividendos', amount: 38.95, note: '19 %' }], next: null, summary: 'Alquiler y una venta de acciones.' }),
    renta.cleanProfile({ year: 2026, facts: ['Tiene un hijo nacido en 2025'], items: [{ kind: 'family', label: 'Mínimo por descendiente menor de 3 años', amount: 5200, note: '2.400 + 2.800 €' }, { kind: 'savings', label: 'Pérdida en fondos', amount: -800, note: 'Pérdida patrimonial' }, { kind: 'reduction', label: 'Plan de pensiones individual', amount: 1500, note: 'Límite 1.500 €' }], next: { text: '¿Aportas a algún plan de pensiones?', why: 'Reduce la base general', options: ['Sí', 'No'], input: 'text' }, summary: '' })
  ]
}

/** A made-up share in dollars, monthly from January 2024, with a dollar that moves. */
/** What the user told the assistant: a note and the ESPP discount, which the shares use. */
export function inputMemories(): memories.Memory[] {
  return memories.cleanMemories([
    { id: 'm1', text: 'Quiere ahorrar 10.000 € en 2027 para la entrada de un piso', updatedAt: '2026-11-02T09:00:00.000Z' },
    { id: 'm2', text: 'Su plan ESPP compra las acciones con un 15 % de descuento', key: 'esppDiscount', value: 15, updatedAt: '2026-12-01T18:30:00.000Z' }
  ])
}

export function inputQuote(): shares.Quote {
  const points: shares.PricePoint[] = []
  for (let i = 0; i < 35; i++) {
    const y = 2024 + Math.floor(i / 12), m = i % 12 + 1
    const close = round(140 + i * 2.5 + (i % 4) * 3)
    const rate = 0.9 + (i % 6) * 0.01
    points.push({ date: `${y}-${String(m).padStart(2, '0')}-01`, close, eur: round(close * rate * 10_000) / 10_000 })
  }
  return { symbol: 'ACME', name: 'Acme Corp', exchange: 'NYSE', currency: 'USD', price: 231.4, eur: 213.88, rate: 0.9243, time: '2026-12-14T21:00:00.000Z', points }
}

/** A one-page PDF with Helvetica text at the given points (as tests/payslips.test.ts builds them). */
export function samplePdf(texts: [number, number, string][]) {
  const stream = texts.map(([x, y, s]) => `BT /F1 8 Tf ${x} ${y} Td (${s}) Tj ET`).join('\n')
  const objs = ['<</Type/Catalog/Pages 2 0 R>>', '<</Type/Pages/Kids[3 0 R]/Count 1>>',
    '<</Type/Page/Parent 2 0 R/MediaBox[0 0 595 842]/Contents 4 0 R/Resources<</Font<</F1 5 0 R>>>>>>',
    `<</Length ${stream.length}>>stream\n${stream}\nendstream`, '<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>']
  let out = '%PDF-1.4\n'
  const at = objs.map((o, i) => { const n = out.length; out += `${i + 1} 0 obj${o}endobj\n`; return n })
  const xref = out.length
  out += `xref\n0 ${objs.length + 1}\n0000000000 65535 f \n${at.map(o => `${String(o).padStart(10, '0')} 00000 n \n`).join('')}trailer<</Size ${objs.length + 1}/Root 1 0 R>>\nstartxref\n${xref}\n%%EOF`
  return new TextEncoder().encode(out)
}

/** A payslip laid out like a real one: header, two money columns, totals, and the year's totals in the footer. */
export const SAMPLE_PDF_TEXT: [number, number, string][] = [
  [40, 800, 'ACME IBERIA S.L.'], [380, 800, 'Periodo: 01/03/2026 a 31/03/2026'],
  [40, 785, 'Trabajador: ANA GARCIA LOPEZ'], [380, 785, 'DNI 12345678Z'],
  [40, 770, 'N.A.F. 28/12345678/90'], [380, 770, 'IBAN ES91 2100 0418 4502 0005 1332'],
  [40, 740, 'CONCEPTO'], [330, 740, 'DEVENGOS'], [460, 740, 'DEDUCCIONES'],
  [40, 725, '001 Salario Base'], [340, 725, '2.392,00'],
  [40, 712, '002 Complemento Personal'], [345, 712.8, '520,00'],
  [40, 699, '120 Incentivos'], [345, 699, '936,00'],
  [40, 686, '700 Retencion I.R.P.F. 19,60 %'], [470, 686, '754,32'],
  [40, 673, '710 Cotizacion Contingencias Comunes'], [470, 673, '180,87'],
  [40, 660, '715 Cotizacion Desempleo'], [475, 660, '59,64'],
  [40, 630, 'TOTAL DEVENGADO'], [340, 630, '3.848,00'], [420, 630, 'TOTAL A DEDUCIR'], [470, 630, '994,83'],
  [40, 615, 'LIQUIDO A PERCIBIR'], [470, 615, '2.853,17'],
  [40, 590, 'Acumulados: Base IRPF 11.544,00 Retencion 2.262,96 Cotizacion 721,53']
]

/** NaN and ±Infinity → strings, so the JSON is valid. */
export const encode = (v: unknown) => JSON.stringify(v, (_, x) => typeof x === 'number' && !Number.isFinite(x) ? String(x) : x, 2) + '\n'

/** Every fixture file: name → content. */
export async function fixtures(): Promise<Record<string, unknown>> {
  const { payslips: P, cardsAi, rentaAi, ask, market, memoryAi, concepts: conceptsAi, docsAi } = await serverModules()
  const ps = inputPayslips()
  const ms = inputMemories()
  const profiles = inputProfiles()
  const quote = inputQuote()
  const years = byYear(ps)
  const tryIt = (fn: () => unknown) => { try { return { value: fn() } } catch (e: any) { return { error: String(e?.statusMessage || e?.message) } } }
  const items = [...new Map(ps.flatMap(p => p.items).map(x => [JSON.stringify(x), x])).values()]
  const named: Item[] = [
    ['Retención I.R.P.F.', 0, 1], ['IRPF especie', 5, 0], ['Stock Award', 10, 0], ['Acciones ESPP', 0, 10], ['Retribución en especie', 10, 0],
    ['Atrasos 2025', 10, 0], ['Incentivo ejercicio anterior', 10, 0], ['Kilometraje', 10, 0], ['Teletrabajo', 10, 0], ['Horas extra', 10, 0],
    ['Comisiones', 10, 0], ['Antigüedad', 10, 0], ['Trienios', 10, 0], ['Prorrata pagas', 10, 0], ['Gratificación', 10, 0],
    ['Seguridad Social', 0, 10], ['S.S. trabajador', 0, 10], ['Cuota solidaridad', 0, 10], ['Adelanto', 0, 10], ['Préstamo', 0, 10],
    ['Salario base', 10, 0, 'variable'], ['Salario base', 10, 0, 'ss' as any], ['Cotización', 0, 10, 'fixed' as any], ['Mixto', 10, 10, 'kind']
  ]

  const payrollFx = {
    payslips: ps,
    formatting: {
      eur: [0, 0.004, -0.004, 1, 12.5, 999.99, 1234.56, -1234.56, 12345.678, 1234567.891, -0.5].map(v => [v, eur(v)]),
      pct: [0, 5, 19.6, 27.456, 100, -3.2, 1234.5].map(v => [v, pct(v)]),
      round: [0.005, 0.015, 1.005, 2.675, -1.005, 1234.5678, 0.1 + 0.2].map(v => [v, round(v)])
    },
    periodLabel: [{ year: 2026, month: 1 }, { year: 2025, month: 12 }].map(p => [p, periodLabel(p)]),
    periodsLabel: [[ps[0]!, ps[1]!, ps[2]!].map(p => ({ year: p.year, month: p.month })), periodsLabel([ps[0]!, ps[1]!, ps[2]!])],
    tagOf: [...items, ...named].map(x => [x, tagOf(x)]),
    category: [...items, ...named].map(x => [x, category(x)]),
    cats: Object.fromEntries(ps.map(p => [p.id, cats(p)])),
    sortedByPeriod: [...ps].sort(byPeriod).map(p => p.id),
    byYear: Object.fromEntries([...years].map(([y, list]) => [y, list.map(p => p.id)])),
    annual: [...years].map(([y, list]) => {
      const { last, ...a } = annual(y, list, years.get(y + 1))
      return { year: y, payslips: list.map(p => p.id), next: (years.get(y + 1) || []).map(p => p.id), output: { ...a, last: last.id } }
    }),
    check: [
      { items: [['A', 100, 0], ['B', 0, 20]], gross: 100, ded: 20, net: 80 },
      { items: [['A', 100, 0], ['B', 0, 20]], gross: 100, ded: 20, net: 80.04 },
      { items: [['A', 100, 0], ['B', 0, 20]], gross: 100, ded: 20, net: 79 },
      { items: [['A', 1100.5, 0], ['B', 0, 20]], gross: 1000, ded: 20, net: 980 },
      { items: [['A', 100, 0], ['B', 0, 1220]], gross: 100, ded: -1120, net: 1220 }
    ].map(c => [c, check(c as any) ?? null]),
    clean: [
      { year: '2026', month: '3', kind: '  Ordinaria  ', items: [['Salario', '1.234', 0], ['IRPF', 0, 200.456, 'tax'], ['', 5, 0], ['Raro', 1, 0, 'bogus'], 'x', [null, 1, 2]], employer: [['Emp', '12.345']], gross: 1234, ded: 200.456, net: '1033.54', rate: null, extra: 'ignored' },
      { year: 2026, month: 13 }, { year: 1989, month: 1 }, { year: 2026.9, month: 2.2, items: Array.from({ length: 205 }, (_, i) => [`L${i}`, 1, 0]) }, null,
      { year: 2026, month: 1, kind: 'k'.repeat(60), items: [['c'.repeat(150), 1, 0]], gross: 'NaN', ded: Infinity }
    ].map(input => [input, tryIt(() => clean(input))]),
    sameSlip: (() => {
      const stored = ps.filter(p => p.year === 2024 && p.month === 6)
      return [
        { stored: stored.map(p => p.id), reading: { year: 2024, month: 6, kind: 'Paga extra', gross: 2500, net: 1920 } },
        { stored: stored.map(p => p.id), reading: { year: 2024, month: 6, kind: '', gross: 1, net: 1 } },
        { stored: stored.map(p => p.id), reading: { year: 2024, month: 6, kind: 'Atrasos', gross: 1, net: 1 } },
        { stored: stored.map(p => p.id), reading: { year: 2024, month: 6, kind: 'Paga extra', gross: stored[0]!.gross + 0.04, net: stored[0]!.net - 0.04 } }
      ].map(c => ({ ...c, expected: sameSlip(stored, c.reading)?.id ?? null }))
    })(),
    readingFor: (() => {
      const readings = [{ year: 2026, month: 3, kind: 'Ordinaria', gross: 1, net: 1 }, { year: 2026, month: 4, kind: 'Ordinaria', gross: 2, net: 2 }, { year: 2026, month: 4, kind: 'Paga extra', gross: 3, net: 3 }]
      const asked = [{ year: 2026, month: 3, kind: 'Paga extra', gross: 9, net: 9 }, { year: 2026, month: 4, kind: '', gross: 9, net: 9 }, { year: 2026, month: 5, kind: '', gross: 9, net: 9 }, { year: 2026, month: 4, kind: 'Atrasos', gross: 9, net: 9 }]
      return { readings, cases: asked.map(p => ({ payslip: p, expected: readings.indexOf(readingFor(readings, p)!) })) }
    })(),
    charge: [[0, rentaLaw.LAWS[0]!.state], [12450, rentaLaw.LAWS[0]!.state], [50000, rentaLaw.LAWS[0]!.state], [400000, rentaLaw.LAWS[0]!.savings]].map(([b, s]) => [b, s, payroll.charge(b as number, s as any)])
  }

  const zero: payroll.TaxInput = { income: 0, ss: 0, contrib: 0, reduction: 0, expenses: 2000, general: 0, savings: 0, family: 0, extraDed: 0, withheld: 0 }
  const taxInputs: payroll.TaxInput[] = []
  for (const income of [0, 8000, 15000, 22000, 35000, 60000, 120000, 350000]) {
    taxInputs.push({ ...zero, income, ss: round(income * 0.0647), withheld: round(income * 0.18) })
    if (income >= 22000) {
      taxInputs.push({ ...zero, income, ss: round(income * 0.0647), contrib: 1200, reduction: 1200, savings: 10000, withheld: round(income * 0.2) })
      taxInputs.push({ ...zero, income, ss: round(income * 0.0647), general: 3000, savings: -5000, family: 5200, extraDed: 500, withheld: round(income * 0.15) })
    }
  }
  taxInputs.push({ ...zero, savings: 250000, withheld: 1000 }, { ...zero, income: 3000, savings: 9000, family: 2400 })
  const taxFx = {
    laws: rentaLaw.LAWS,
    lawText: Object.fromEntries(rentaLaw.LAWS.map(l => [l.year, rentaLaw.lawText(l)])),
    lawFor: [1990, 2024, 2025, 2026, 2027, 2100].map(y => [y, rentaLaw.lawFor(y).year]),
    taxcalc: rentaLaw.LAWS.flatMap(l => taxInputs.map(input => ({ year: l.year, input, output: taxcalc(input, l) }))),
    taxcalcDefaultLaw: rentaLaw.lawFor(Infinity).year
  }

  const rentaFx = {
    kinds: renta.RENTA_KINDS,
    emptyProfile: renta.emptyProfile(2026),
    cleanProfile: [
      profiles[0], { year: '2025', facts: ['a', 'a', '', 'b'], items: [{ kind: 'savings', label: 'Pérdida', amount: -100.456, note: 'n' }, { kind: 'family', label: 'Negativo', amount: -5 }, { kind: 'nope', label: 'x', amount: 5 }, { kind: 'general', label: '', amount: 5 }, { kind: 'withheld', label: 'Cero', amount: 0 }], next: { text: '  ¿Algo?  ', options: ['Sí', '', 'No', 'a', 'b', 'c', 'd', 'e'], input: 'number' }, summary: 's' },
      { year: 1999 }, { year: 2026, next: { text: '' } }, null,
      // Renta › Lo que dicen tus cuentas: links, the AI's finds and the movements that don't count
      { year: 2026, links: { '2026-03:espp': 'US4592001014', '2026-06:rsu': 'IBM', '2026-07:nope': 'IBM', '2026-08:rsu': 'lower', 'x': 'IBM' },
        found: [{ kind: 'savings', label: 'Venta de acciones', amount: 5230.5, note: 'n', ids: ['a1', 'a1', 'b-2', 'bad id'], sale: true, security: 'IBM' },
          { kind: 'extraDed', label: 'Donativos', amount: 200, ids: ['c3'], sale: 'yes', security: 'not one' }, { kind: 'general', label: 'Sin movimientos', amount: 10, ids: [] }],
        skipped: ['d4', 'd4', 'e5', '$'] },
      // Sent empty (or null, or nothing valid) they stay, so a save clears them; not sent, they're left out and the server keeps its own
      { year: 2026, links: {}, found: [], skipped: [] }, { year: 2026, links: null, found: [{ kind: 'general', label: 'x', amount: 1, ids: [] }], skipped: ['$'] }
    ].map(input => [input, tryIt(() => renta.cleanProfile(input))]),
    cleanProfiles: [[profiles[0], { year: 3000 }, 'x', profiles[1]], renta.cleanProfiles([profiles[0], { year: 3000 }, 'x', profiles[1]])],
    mergeProfile: [
      { profile: profiles[0], facts: ['Nueva', 'Sin hijos'], items: [{ kind: 'extraDed', label: 'ALQUILER VIVIENDA HABITUAL (MADRID)', amount: 1100, note: 'cambio' }, { kind: 'withheld', label: 'Retención de dividendos', amount: 0, note: 'quitar' }, { kind: 'expenses', label: 'Cuota sindical', amount: 180, note: 'nueva' }] },
      { profile: renta.emptyProfile(2026), facts: 'not a list', items: null },
      { profile: renta.cleanProfile({ year: 2026, links: { '2026-03:espp': 'IBM' }, found: [{ kind: 'extraDed', label: 'Donativos', amount: 200, note: '', ids: ['c3'] }], skipped: ['d4'] }), facts: ['Donó 250 €'], items: [{ kind: 'extraDed', label: 'Donativos', amount: 200, note: '' }] }
    ].map(c => ({ ...c, output: renta.mergeProfile(c.profile as any, c.facts, c.items) })),
    withProfile: profiles.map(p => ({ profile: p.year, input: annual(p.year, years.get(p.year)!, years.get(p.year + 1)).taxIn, output: renta.withProfile(annual(p.year, years.get(p.year)!, years.get(p.year + 1)).taxIn, p) }))
  }

  const evalCases = [
    '1 + 2 * 3', '(1 + 2) * 3', '10 / 4', '10 % 4', '-a.gross', '!0', "'a' + 'b'", 'a.gross > 1000 && a.net > 0', 'a.gross < 0 || \'no\'',
    'p ? p.gross : \'sin año anterior\'', 'c ? c.rate : 0', 'eur(a.net)', 'pct(a.rate)', 'num(a.gross, 0)', 'signed(-2.345)', 'signed(5, 2)',
    'change(a.gross, p.gross)', 'abs(-3)', 'min(1, 2, -3)', 'max(1, 2)', 'round(2.345, 2)', 'round(2.5)', 'a.estimate.refund >= 0 ? \'success\' : \'error\'',
    'a.year', 'a.last.rate', 'a.count == 12', 'a.count != 12', '1 <= 2', 'eur(a.nope)',
    // errors
    'a.nope', 'foo(1)', '1 +', '(1', '1 2', 'a.', 'a[0]', '`x`', 'x => 1', 'a.gross.toFixed(2)'
  ]
  const cardsFx = {
    defaults: cards.DEFAULT_CARDS,
    data: [...years.keys()].map(y => ({ year: y, output: cards.cardData(ps, profiles, y) })),
    shown: [...years.keys()].map(y => ({ year: y, cards: cards.DEFAULT_CARDS.map(c => cards.showCard(c, cards.cardData(ps, profiles, y))) })),
    evaluate: [2026, 2024].flatMap(y => evalCases.map(src => ({ year: y, src, ...tryIt(() => cards.evaluate(src, cards.cardData(ps, profiles, y))) }))),
    fill: ['Bruto {eur(a.gross)} · {a.count} nóminas', '{p ? \'con\' : \'\'}', 'Sin fórmulas', '{1.5}', '{1 == 2}', '{a.year}'].map(t => [t, cards.fill(t, cards.cardData(ps, profiles, 2026))]),
    showBroken: cards.showCard({ id: 'x', label: 'Roto {a.nope}', icon: 'i-lucide-x', value: '{a.nope}', hint: '', tone: '' }, cards.cardData(ps, profiles, 2026)),
    cleanCards: [[{ id: '', label: 'L', icon: 'bad', value: 'V', hint: 'h'.repeat(500), tone: '' }, { label: '', value: 'v' }, 'x', ...Array(14).fill({ id: 'a', label: 'l', icon: 'i-lucide-wallet', value: 'v' })]].map(input => [input, cards.cleanCards(input).map(c => ({ ...c, id: c.id.length }))])
  }

  const trendsFx = {
    metrics: trends.METRICS.map(({ key, label }) => ({ key, label })),
    perYear: Object.fromEntries((['value', 'yoy'] as const).map(c => [c, trends.perYear(ps, c)])),
    perMonth: Object.fromEntries((['value', 'yoy', 'mom'] as const).map(c => [c, trends.perMonth(ps, c)]))
  }

  const lots = shares.lots(ps, quote)
  const sharesFx = {
    quote,
    lots, lotsWithoutQuote: shares.lots(ps, null),
    lotsWithDiscount: shares.lots(ps, quote, 15), holdingWithDiscount: shares.holding(shares.lots(ps, quote, 15)),
    holding: shares.holding(lots), holdingWithoutQuote: shares.holding(shares.lots(ps, null)),
    holdingsByYear: shares.holdingsByYear(lots),
    toQuote: (() => {
      const chart = { meta: { symbol: 'VOD.L', longName: 'Vodafone', fullExchangeName: 'LSE', currency: 'GBp', regularMarketPrice: 72.5, regularMarketTime: 1765800000, exchangeTimezoneName: 'Europe/London' }, timestamp: [1743462000, 1746054000, 1748732400], indicators: { quote: [{ close: [70.1, null, 74.2] }] } }
      const fx = { meta: { symbol: 'GBPEUR=X', currency: 'EUR', regularMarketPrice: 1.17, regularMarketTime: 1765800000, exchangeTimezoneName: 'Europe/London' }, timestamp: [1743462000, 1748732400], indicators: { quote: [{ close: [1.18, 1.16] }] } }
      return { chart, fx, output: market.toQuote(chart as any, fx as any) }
    })()
  }

  const dashText = 'Intro que se descarta\n## Neto anual\n**36.956 €**\n```chart\n{"type":"bar"}\n## no es un título\n```\n## Vacío\n\n## IRPF ##\nTabla'
  const dashboardsFx = {
    toWidgets: [dashText, '', 'Sin títulos'].map(t => ({ text: t, widgets: dashboards.toWidgets(t, 'p').map(({ id, ...w }) => w) })),
    cleanDashboard: [{ title: '', widgets: [{ id: 'w1', title: 't', prompt: 'p', body: 'b', wide: 1 }, { title: 'sin cuerpo' }, { body: 'x'.repeat(25_000) }] }, null].map(input => [input, (d => ({ ...d, widgets: d.widgets.map(w => ({ ...w, id: /^[a-z0-9]{8,}$/.test(w.id) && w.id !== 'w1' ? '<new id>' : w.id })) }))(dashboards.cleanDashboard(input))]),
    yearSummaries: dashboards.yearSummaries(ps)
  }

  const demo = demoPayslips()
  const data2026 = cards.cardData(ps, profiles, 2026)
  const run = (t: any, args: any) => t.run(args)
  const promptsFx = {
    today: TODAY.toISOString(),
    payslip: {
      system: P.PAYSLIP_PROMPT(''),
      example: P.payslipExample(demo[0]!),
      systemWithExample: P.PAYSLIP_PROMPT(P.payslipExample(demo[0]!)),
      split: P.PAYSLIP_SPLIT_PROMPT,
      retry: P.PAYSLIP_RETRY(['Marzo 2026: Bruto − deducciones (3.000,00 €) no cuadra con el líquido (2.900,00 €)', 'Abril 2026: No se reconoce el periodo de la nómina']),
      scannedNote: 'Este PDF no tiene capa de texto (está escaneado): lee las nóminas del documento adjunto.'
    },
    cards: { system: cardsAi.CARD_PROMPT, request: cardsAi.cardRequest(data2026, 'Mi tipo efectivo', undefined), change: cardsAi.cardRequest(data2026, 'Ponlo en verde', cards.DEFAULT_CARDS[0]), retry: cardsAi.CARD_RETRY('no existe a.nope') },
    renta: {
      kindsHelp: rentaAi.RENTA_KINDS_HELP,
      maxFacts: rentaAi.RENTA_MAX_FACTS,
      wizard: Object.fromEntries([2025, 2026].map(y => [y, rentaAi.RENTA_WIZARD_PROMPT(y, TODAY)])),
      context: [
        { year: 2026, profile: profiles[1], output: rentaAi.rentaWizardContext(ps, profiles, profiles[1]!, 2026) },
        { year: 2025, profile: renta.emptyProfile(2025), output: rentaAi.rentaWizardContext(ps, profiles, renta.emptyProfile(2025), 2025) }
      ],
      assistantRules: rentaAi.rentaRules(TODAY),
      assistantProfiles: rentaAi.rentaProfiles(profiles),
      contextWithMemories: rentaAi.rentaWizardContext(ps, profiles, profiles[1]!, 2026, ms),
      rentaYear: ['2026-01-15', '2026-06-30', '2026-07-01', '2026-12-15'].map(d => [d, rentaAi.rentaYear(new Date(`${d}T12:00:00Z`))])
    },
    ask: {
      draw: ask.ASK_DRAW_PROMPT,
      modes: ask.ASK_MODES,
      summaries: ask.askSummaries(demo, profiles),
      system: ask.askSystem({ who: 'Ana', payslips: demo, profiles, today: TODAY }),
      systemWithCompany: ask.askSystem({ who: 'Ana', payslips: demo, profiles, company: quote, today: TODAY }),
      systemWithMemories: ask.askSystem({ who: 'Ana', payslips: demo, profiles, company: quote, memories: ms, today: TODAY }),
      systemDashboard: ask.askSystem({ who: 'Ana', payslips: demo, profiles: [], mode: 'dashboard', today: TODAY }),
      /** payroll.json's payslips: one to review and two with a pension plan, which the demo's don't have. */
      payslipsText: ask.payslipsText(ps),
      systemWithDocs: ask.askSystem({ who: 'Ana', payslips: demo, profiles, docs: WORK_DOCS, today: TODAY })
    },
    concepts: (() => {
      const list = conceptsAi.conceptsOf(ps)
      const answers = ['{"0":"Tu sueldo fijo.","1":"  ","3":7}', 'Aquí tienes: {"1":"' + 'x'.repeat(400) + '"} ¿algo más?', 'sin JSON']
      return { system: conceptsAi.CONCEPTS_PROMPT, list, request: conceptsAi.conceptsRequest(list), read: answers.map(a => [a, conceptsAi.readConcepts(a, list)]) }
    })(),
    docs: {
      docs: WORK_DOCS, prompt: workdocs.docsPrompt(WORK_DOCS), empty: workdocs.docsPrompt([]),
      passages: [workdocs.passages(WORK_DOCS[0]!.text, 120), workdocs.passages(WORK_DOCS[1]!.text), workdocs.passages('a\nb', 1)],
      search: ['¿Cuántos días de vacaciones tengo?', 'plus transporte', 'jornada', 'helicóptero', '', 'Permisos RETRIBUIDOS por matrimonio'].map(q => [q, workdocs.searchDocs(WORK_DOCS, q)]),
      tool: { name: docsAi.docsTool([]).name, description: docsAi.docsTool([]).description, parameters: docsAi.docsTool([]).parameters },
      run: await Promise.all(['vacaciones', 'nada de nada'].map(async q => ({ args: { consulta: q }, output: await run(docsAi.docsTool(WORK_DOCS.map((d, i) => ({ ...d, id: `d${i}` }))), { consulta: q }) })))
    },
    /** The assistant's tools, as the model sees them (name, description, JSON-schema parameters). */
    tools: [...market.marketTools, rentaAi.normativaTool, rentaAi.rentaTool([], async () => {}), memoryAi.memoryTool(async () => [])].map(({ name, description, parameters }) => ({ name, description, parameters })),
    memory: { memories: ms, rules: memoryAi.memoryRules(), list: memoryAi.memoryList(ms), empty: memoryAi.memoryList([]), context: memoryAi.memoryContext(ms) },
    normativa: await Promise.all([2025, 2026, 2030].map(async y => ({ args: { ejercicio: y }, output: await run(rentaAi.normativaTool, { ejercicio: y }) }))),
    guardarRenta: await (async () => {
      const saved: unknown[] = []
      const tool = rentaAi.rentaTool(profiles, async p => { saved.push(p) })
      const args = { ejercicio: 2025, datos: ['Donó 150 € a una ONG'], partidas: [{ kind: 'extraDed', label: 'Donativos', amount: 120, note: '80 % de 150 €' }, { kind: 'withheld', label: 'Retención de dividendos', amount: 0, note: 'quitar' }] }
      return { profiles, args, output: await run(tool, args), saved }
    })()
  }

  const pdf = samplePdf(SAMPLE_PDF_TEXT)
  const layout = await P.layoutPages(await getDocumentProxy(pdf.slice()))
  const extractionFx = {
    samplePdf: 'sample-payslip.pdf',
    layout,
    redacted: layout.map(P.redactIds),
    redactIds: ['IBAN ES91 2100 0418 4502 0005 1332 fin', 'ES9121000418450200051332', 'ES91 **** **** **** **** 1332', 'DNI 12345678Z y 12345678-Z', 'NIE X1234567L, Y-1234567-L', 'NAF 28/12345678/90 y 281234567890', 'Importe 1.234,56 y 2026'].map(t => [t, P.redactIds(t)]),
    readAnswer: [
      '{"payslips":[{"year":2026,"month":3,"items":[["Salario",100,0,"fixed"],["IRPF",0,20,"tax"]],"gross":100,"ded":20,"net":80}]}',
      'Aquí está:\n```json\n[{"year":2026,"month":3,"items":[["Salario",100,0]],"gross":100,"ded":0,"net":100},{"year":2026,"month":3,"kind":"Paga extra","items":[["Extra",50,0]],"gross":50,"ded":0,"net":40}]\n```',
      '{"year":2026,"month":4,"items":[],"gross":0,"ded":0,"net":0}',
      '{"payslips":[{"year":2026,"month":0}]}',
      '{"payslips":[]}',
      'No puedo leer el documento.'
    ].map(answer => ({ answer, output: P.readAnswer(answer) })),
    pageRanges: [['{"payslips":[[1,3],[4,6],[7,7]]}', 7], ['[[2,3],[1,2],[3,9],[5,4],[4,5]]', 6], ['sin json', 3], ['{"payslips":[[1.5,2]]}', 3]].map(([answer, pages]) => ({ answer, pages, output: P.pageRanges(answer as string, pages as number) }))
  }

  return { payroll: payrollFx, tax: taxFx, renta: rentaFx, cards: cardsFx, trends: trendsFx, shares: sharesFx, dashboards: dashboardsFx, prompts: promptsFx, extraction: extractionFx, money: moneyFixtures(tryIt), statements: statementFixtures() }
}

/**
 * Data the Swift packages bundle instead of porting by hand, so there's one source: each fiscal year's tax law
 * (scales, minimums, sources and the rules' text the AIs read) and the AI prompts' fixed parts and tool schemas.
 * The prompts with data in them (the payslip reader's, the wizard's, the assistant's…) are ported as Swift
 * functions and checked against prompts.json. Paths are relative to apple/.
 */
export async function resources(): Promise<Record<string, unknown>> {
  const { payslips: P, cardsAi, rentaAi, ask, market, memoryAi, concepts, docsAi } = await serverModules()
  const docs = docsAi.docsTool([])
  return {
    'Packages/FinanceCore/Sources/FinanceCore/Resources/laws.json': rentaLaw.LAWS.map(l => ({ ...l, text: rentaLaw.lawText(l) })),
    'Packages/FinanceAI/Sources/FinanceAI/Resources/prompts.json': {
      payslipSplit: P.PAYSLIP_SPLIT_PROMPT,
      payslipScannedNote: 'Este PDF no tiene capa de texto (está escaneado): lee las nóminas del documento adjunto.',
      cardSystem: cardsAi.CARD_PROMPT,
      rentaKindsHelp: rentaAi.RENTA_KINDS_HELP,
      rentaMaxFacts: rentaAi.RENTA_MAX_FACTS,
      askDraw: ask.ASK_DRAW_PROMPT,
      askModes: ask.ASK_MODES,
      // What the assistant's, cards' and wizard's prompts add so the AI writes in the app's language ('' in Spanish).
      languageRules: Object.fromEntries(Object.keys(LANGUAGES).map(l => [l, languageRule(l as Lang)])),
      tools: [...market.marketTools, rentaAi.normativaTool, rentaAi.rentaTool([], async () => {}), memoryAi.memoryTool(async () => [])].map(({ name, description, parameters }) => ({ name, description, parameters })),
      // Only when the person has work documents: buscar_documentos and what the prompt says about them.
      docsTool: { name: docs.name, description: docs.description, parameters: docs.parameters },
      conceptsSystem: concepts.CONCEPTS_PROMPT
    }
  }
}
