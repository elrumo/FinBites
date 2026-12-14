// Embed on this machine, store on another. Pull documents from a deployed app,
// compute their vectors here (a laptop with a local model is far faster than a
// small server), and push documents + vectors back for the app to index.
//
//   bun scripts/search-push.mjs --from https://app.example.com --token $SEARCH_ADMIN_TOKEN [index…] [--batch 100]
//
// On this machine:  EMBEDDING_PROVIDER=local (or openai) and the SAME EMBEDDING_MODEL as the deployment.
// On the deployment: SEARCH_ADMIN_TOKEN set (16+ chars) so /api/admin/search/* answers.
// Needs no access to the deployment's Parse or Meilisearch, only its public URL.
import { args } from './_args.mjs'
import { embed, embeddingsConfigured } from '../server/utils/embeddings.ts'
import { getSearchIndex, searchIndexes } from '../server/utils/searchIndexes.ts'

const a = args(process.argv.slice(2))
const from = String(a.values.from || process.env.SEARCH_PUSH_URL || '').replace(/\/+$/, '')
const token = a.values.token || process.env.SEARCH_ADMIN_TOKEN
if (!from || !token) { console.error('Usage: bun scripts/search-push.mjs --from https://app.example.com --token <SEARCH_ADMIN_TOKEN> [index…]'); process.exit(1) }
if (!embeddingsConfigured()) { console.error('Set EMBEDDING_PROVIDER (local or openai) so this machine can compute vectors'); process.exit(1) }
const batch = Math.min(Math.max(Number(a.values.batch) || 100, 1), 500)

async function call(path, init = {}) {
  for (let attempt = 1; ; attempt++) {
    try {
      const res = await fetch(`${from}${path}`, { ...init, headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' } })
      if (res.ok) return await res.json()
      if (res.status < 500 || attempt === 3) throw new Error(`${path} -> ${res.status} ${(await res.text()).slice(0, 200)}`)
    } catch (error) {
      if (attempt === 3 || /-> 4\d\d/.test(error.message)) throw error
    }
    await new Promise(r => setTimeout(r, 1000 * attempt))
  }
}

for (const name of a._.length ? a._ : Object.keys(searchIndexes)) {
  const index = getSearchIndex(name)
  if (!index?.embedText) { console.log(`- ${name}: keywords only, nothing to push`); continue }
  const started = Date.now()
  let after = ''
  let count = 0
  do {
    const page = await call(`/api/admin/search/${name}/export?limit=${batch}&after=${encodeURIComponent(after)}`)
    if (page.documents.length) {
      const vectors = await embed(page.documents.map(d => index.embedText(d)))
      const documents = page.documents.map((d, i) => ({ ...d, _vectors: { default: vectors[i] } }))
      await call(`/api/admin/search/${name}/ingest`, { method: 'POST', body: JSON.stringify({ documents }) })
      count += documents.length
      process.stdout.write(`\r  ${count} documents`)
    }
    after = page.next || ''
  } while (after)
  console.log(`\r✓ ${name}: ${count} documents embedded here and pushed in ${((Date.now() - started) / 1000).toFixed(1)}s`)
}
process.exit(0)
