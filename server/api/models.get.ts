// Models the browser may pick (LITELLM_ALLOWED_MODELS), default first.
export default defineEventHandler(async (event) => {
  await requireUser(event)
  const def = resolveModel()
  return [def, ...(process.env.LITELLM_ALLOWED_MODELS || '').split(',').map(m => m.trim()).filter(m => m && m !== def)]
})
