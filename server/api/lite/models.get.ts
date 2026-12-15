// The models the user's own AI offers: also the connection test in Ajustes.
export default defineEventHandler(event => llmModels(liteAi(event)))
