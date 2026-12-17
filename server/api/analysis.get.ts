// Análisis: a period's money in and out, by category and payee, against the usual, with recurring charges, payslips
// matched to deposits and what stands out. ?period=YYYY-MM (default: this month), YYYY, 12m or all (see analysisFor).
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  return analysisFor(user.objectId, readPeriod(getQuery(event).period))
})
