// Models the browser may pick (LITELLM_ALLOWED_MODELS), default first. ?for=payslips: the one payslips are read with
// first (LITELLM_PAYSLIP_MODEL).
export default defineEventHandler(async (event) => {
  await requireUser(event)
  const def = resolveModel(getQuery(event).for === 'payslips' ? process.env.LITELLM_PAYSLIP_MODEL : undefined)
  return [def, ...(process.env.LITELLM_ALLOWED_MODELS || '').split(',').map(m => m.trim()).filter(m => m && m !== def)]
})
