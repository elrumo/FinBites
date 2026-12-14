import { httpError } from './httpError'

// Text -> vector, from whichever source is configured (EMBEDDING_PROVIDER):
//
//   local   a model run in this process with transformers.js (EMBEDDING_MODEL,
//           default Xenova/all-MiniLM-L6-v2, 384 dims). Needs the optional
//           package: `startbites add semantic` installs it. Nothing leaves the box.
//   openai  any OpenAI-compatible /embeddings API: OpenAI itself (EMBEDDING_API_KEY),
//           LiteLLM, or another StartBites app's /api/embeddings, e.g. your dev
//           machine through a tunnel (EMBEDDING_BASE_URL=https://dev.example.com/api).
//   none    (default) no vectors: search stays keyword-only.
//
// Vectors are always computed here and handed to Meilisearch (a `userProvided`
// embedder), so documents embedded elsewhere (see scripts/search-push.mjs) are
// searchable here as long as both sides use the same model.

export type EmbeddingProvider = 'none' | 'local' | 'openai'

export function embeddingProvider(): EmbeddingProvider {
  const p = String(process.env.EMBEDDING_PROVIDER || '').toLowerCase()
  return p === 'local' || p === 'openai' ? p : 'none'
}
export const embeddingsConfigured = () => embeddingProvider() !== 'none'

const MAX_CHARS = 6000
const BATCH = { local: 16, openai: 64 }

type Extractor = (texts: string[], options: Record<string, unknown>) => Promise<{ tolist: () => number[][] }>
const g = globalThis as unknown as { __sbExtractor?: Promise<Extractor> }

async function localExtractor(): Promise<Extractor> {
  g.__sbExtractor ||= (async () => {
    const pkg = '@huggingface/transformers'
    let mod: any
    try { mod = await import(/* @vite-ignore */ pkg) } catch {
      throw httpError(503, 'EMBEDDING_PROVIDER=local needs @huggingface/transformers: run `bun startbites add semantic` (or `bun add -d @huggingface/transformers`)')
    }
    mod.env.cacheDir = process.env.TRANSFORMERS_CACHE || '.data/models'
    return await mod.pipeline('feature-extraction', process.env.EMBEDDING_MODEL || 'Xenova/all-MiniLM-L6-v2', { dtype: 'q8' }) as Extractor
  })().catch((error) => { g.__sbExtractor = undefined; throw error })
  return g.__sbExtractor
}

async function embedLocal(texts: string[]): Promise<number[][]> {
  const extract = await localExtractor()
  return (await extract(texts, { pooling: 'mean', normalize: true })).tolist()
}

async function embedOpenAi(texts: string[]): Promise<number[][]> {
  const base = (process.env.EMBEDDING_BASE_URL || 'https://api.openai.com/v1').replace(/\/+$/, '')
  const model = process.env.EMBEDDING_MODEL || 'text-embedding-3-small'
  const dimensions = Number(process.env.EMBEDDING_DIMENSIONS) || undefined
  const res = await fetch(`${base}/embeddings`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', ...(process.env.EMBEDDING_API_KEY ? { Authorization: `Bearer ${process.env.EMBEDDING_API_KEY}` } : {}) },
    // `dimensions` shortens text-embedding-3 vectors; servers that don't know it ignore it.
    body: JSON.stringify({ model, input: texts, ...(dimensions && /embedding-3/.test(model) ? { dimensions } : {}) }),
    signal: AbortSignal.timeout(60_000)
  })
  if (!res.ok) {
    console.error('[embeddings]', res.status, (await res.text()).slice(0, 300))
    throw httpError(502, 'The embedding service rejected the request')
  }
  const data = (await res.json() as { data: { index: number, embedding: number[] }[] }).data
  return [...data].sort((a, b) => a.index - b.index).map(d => d.embedding)
}

/** Vectors for each text, in order. Long inputs are truncated; batches are sized per provider. */
export async function embed(texts: string[]): Promise<number[][]> {
  const provider = embeddingProvider()
  if (provider === 'none') throw httpError(503, 'Embeddings are not configured (EMBEDDING_PROVIDER)')
  const clean = texts.map(t => String(t).slice(0, MAX_CHARS) || ' ')
  const out: number[][] = []
  for (let i = 0; i < clean.length; i += BATCH[provider]) {
    out.push(...await (provider === 'local' ? embedLocal : embedOpenAi)(clean.slice(i, i + BATCH[provider])))
  }
  return out
}

export const embedOne = async (text: string) => (await embed([text]))[0]!

let dims: number | undefined
/** Vector size of the configured model: EMBEDDING_DIMENSIONS, else measured once with a probe. */
export async function embeddingDimensions(): Promise<number> {
  return dims ||= Number(process.env.EMBEDDING_DIMENSIONS) || (await embedOne('dimension probe')).length
}
