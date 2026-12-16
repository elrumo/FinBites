import Foundation

// ← shared/utils/demo.ts: a made-up employee in Madrid, January 2025 to November 2026. Every payslip adds up.

public func demoPayslips() -> [Payslip] {
  var out: [Payslip] = []
  let years: [(year: Int, months: Int, raise: Double, rate: Double, mei: Double, meiEmp: Double)] = [
    (2025, 12, 1, 19.4, 0.0013, 0.0067), (2026, 11, 1.04, 19.6, 0.0015, 0.0075),
  ]
  for (year, months, raise, rate, mei, meiEmp) in years {
    var ssacc = 0.0, taxbaseacc = 0.0, taxacc = 0.0
    for month in 1...months {
      let base = round(2300 * raise), personal = round(500 * raise)
      var earn = [PayslipItem("Salario Base", base, 0), PayslipItem("Complemento Personal", personal, 0),
                  PayslipItem("Paga Extra Prorrateada", round((base + personal) / 6), 0)]
      if month % 3 == 0 { earn.append(PayslipItem("Incentivos", round(900 * raise), 0)) }
      if month == 3 && year == 2026 { earn.append(PayslipItem("Incentivo Año Anterior", 2400, 0)) }
      earn.append(PayslipItem("Seguro Médico (Especie)", 62.5, 0))
      let gross = round(sum(earn) { $0.earning })
      let ss = [("Cotización Contingencias Comunes", 0.047), ("Cotización Desempleo", 0.0155),
                ("Cotización Formación Profesional", 0.001), ("Cotización MEI", mei)]
        .map { PayslipItem($0.0, 0, round(gross * $0.1)) }
      let irpf = round(gross * rate / 100)
      let items = earn + ss + [PayslipItem("Retención I.R.P.F.", 0, irpf),
                               PayslipItem("Compra Acciones ESPP", 0, round(base * 0.05)),
                               PayslipItem("Total Especies", 0, 62.5)]
      let ded = round(sum(items) { $0.deduction })
      ssacc = round(ssacc + sum(ss) { $0.deduction })
      taxbaseacc = round(taxbaseacc + gross)
      taxacc = round(taxacc + irpf)
      let employer = [("Cot.Cont.Comun.Emp.(Informativo)", 0.236), ("Cot.Desempleo Emp.(Informativo)", 0.055),
                      ("Cot.F.P. Emp.(Informativo)", 0.006), ("Cot.FOGASA Emp.(Informativo)", 0.002),
                      ("Cot.AT y EP Emp.(Informativo)", 0.015), ("Cot.MEI Emp.(Informativo)", meiEmp)]
        .map { EmployerLine($0.0, round(gross * $0.1)) }
      out.append(checked(Payslip(
        id: "demo-\(year)-\(month)", year: year, month: month, kind: "Ordinaria", items: items, employer: employer,
        gross: gross, ded: ded, net: round(gross - ded), rate: rate, ssbase: gross, ssacc: ssacc,
        taxbaseacc: taxbaseacc, taxacc: taxacc, pensionMonthly: 0,
        createdAt: String(format: "%04d-%02d-28T00:00:00.000Z", year, month))))
    }
  }
  return out
}
