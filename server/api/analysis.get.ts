// Análisis: a period's money in and out, by category and payee, against the usual, with recurring charges, payslips
// matched to deposits and what stands out. ?period=YYYY-MM (default: this month), YYYY or 12m (see analysisFor).
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  const period = String(getQuery(event).period || '')
  return analysisFor(user.objectId, /^(\d{4}(-(0[1-9]|1[0-2]))?|12m)$/.test(period) ? period : undefined)
})
