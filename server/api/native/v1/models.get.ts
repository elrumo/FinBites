// This server's AI models the app may pick, default first ([] without one). ?for=payslips: the payslip reader's first.
export default defineEventHandler(async (event) => {
  await requireBearer(event)
  if (!llmConfigured()) return []
  const def = resolveModel(getQuery(event).for === 'payslips' ? process.env.LITELLM_PAYSLIP_MODEL : undefined)
  return [def, ...(process.env.LITELLM_ALLOWED_MODELS || '').split(',').map(m => m.trim()).filter(m => m && m !== def)]
})
