import { checked, round, sum, type Item, type Payslip } from './payroll'

/**
 * The lite image's demo (Ajustes or the empty Resumen › Ver demo): a made-up employee in Madrid, January 2025 to
 * November 2026. Base pay with the two extras prorated, a quarterly bonus, last year's bonus in March, a 4 % raise,
 * ESPP and health insurance in kind; IRPF and Social Security at 2025/2026 rates. Every payslip adds up.
 */
export function demoPayslips(): Payslip[] {
  const out: Payslip[] = []
  for (const [year, months, raise, rate, mei, meiEmp] of [[2025, 12, 1, 19.4, 0.0013, 0.0067], [2026, 11, 1.04, 19.6, 0.0015, 0.0075]] as const) {
    let ssacc = 0, taxbaseacc = 0, taxacc = 0
    for (let month = 1; month <= months; month++) {
      const base = round(2300 * raise), personal = round(500 * raise)
      const earn: Item[] = [['Salario Base', base, 0], ['Complemento Personal', personal, 0], ['Paga Extra Prorrateada', round((base + personal) / 6), 0]]
      if (month % 3 === 0) earn.push(['Incentivos', round(900 * raise), 0])
      if (month === 3 && year === 2026) earn.push(['Incentivo Año Anterior', 2400, 0])
      earn.push(['Seguro Médico (Especie)', 62.5, 0])
      const gross = round(sum(earn, x => x[1]))
      const ss: Item[] = [['Cotización Contingencias Comunes', 0.047], ['Cotización Desempleo', 0.0155], ['Cotización Formación Profesional', 0.001], ['Cotización MEI', mei]]
        .map(([n, r]) => [n as string, 0, round(gross * (r as number))])
      const irpf = round(gross * rate / 100)
      const items: Item[] = [...earn, ...ss, ['Retención I.R.P.F.', 0, irpf], ['Compra Acciones ESPP', 0, round(base * 0.05)], ['Total Especies', 0, 62.5]]
      const ded = round(sum(items, x => x[2]))
      ssacc = round(ssacc + sum(ss, x => x[2]))
      taxbaseacc = round(taxbaseacc + gross)
      taxacc = round(taxacc + irpf)
      out.push({
        id: `demo-${year}-${month}`, createdAt: new Date(Date.UTC(year, month - 1, 28)).toISOString(),
        ...checked({
          year, month, kind: 'Ordinaria', items, gross, ded, net: round(gross - ded), rate, ssbase: gross, ssacc, taxbaseacc, taxacc, pensionMonthly: 0,
          employer: [['Cot.Cont.Comun.Emp.(Informativo)', 0.236], ['Cot.Desempleo Emp.(Informativo)', 0.055], ['Cot.F.P. Emp.(Informativo)', 0.006], ['Cot.FOGASA Emp.(Informativo)', 0.002], ['Cot.AT y EP Emp.(Informativo)', 0.015], ['Cot.MEI Emp.(Informativo)', meiEmp]]
            .map(([n, r]) => [n, round(gross * (r as number))] as [string, number])
        })
      })
    }
  }
  return out
}
