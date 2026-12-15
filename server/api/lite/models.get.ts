// The models the user's own AI offers: also the connection test in Ajustes.
export default defineEventHandler(async event => llmModels(await liteAi(event)))
