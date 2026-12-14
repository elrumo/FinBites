// Rebuild search indexes from Parse (the source of truth) on every Meilisearch
// instance: after an outage, a model change, a new index, or to repair a replica.
//   bun scripts/reindex.mjs [index…] [--endpoint N] [--recreate] [--no-embed] [--batch 100]
//   --endpoint N   only the Nth instance of MEILI_PEERS (1 = primary): repair one replica
//   --recreate     drop the index first: also removes documents deleted from Parse, and
//                  is required when EMBEDDING_MODEL (so the vector size) changed
//   --no-embed     keyword fields only, skip computing vectors
// Embeddings come from EMBEDDING_PROVIDER (local model or an OpenAI-compatible API).
// To compute them on a faster machine instead, see scripts/search-push.mjs.
import { args } from './_args.mjs'
import { getSearchIndex, indexDocs, prepareIndex, searchIndexes, sourceDocuments } from '../server/utils/searchIndexes.ts'
import { meiliEndpoints } from '../server/utils/meili.ts'

const a = args(process.argv.slice(2))
const all = meiliEndpoints()
if (!all.length) { console.error('Meilisearch is not configured (MEILI_URL / MEILI_PEERS)'); process.exit(1) }
const targets = a.values.endpoint ? [all[Number(a.values.endpoint) - 1]].filter(Boolean) : all
if (!targets.length) { console.error(`--endpoint must be 1..${all.length}`); process.exit(1) }
const batch = Math.min(Math.max(Number(a.values.batch) || 100, 1), 500)

for (const name of a._.length ? a._ : Object.keys(searchIndexes)) {
  const index = getSearchIndex(name)
  if (!index) { console.error(`Unknown index "${name}". Known: ${Object.keys(searchIndexes).join(', ')}`); process.exit(1) }
  const { semantic, dimensions } = await prepareIndex(index, { endpoints: targets, recreate: a.flags.has('recreate') })
  console.log(`${name}: ${semantic && !a.flags.has('no-embed') ? `semantic, ${dimensions} dimensions` : 'keywords only'}, ${targets.length} instance(s)`)
  const started = Date.now()
  let count = 0
  for await (const docs of sourceDocuments(index, batch)) {
    count += await indexDocs(index, docs, { endpoints: targets, embed: !a.flags.has('no-embed') })
    process.stdout.write(`\r  ${count} documents`)
  }
  console.log(`\r✓ ${name}: ${count} documents in ${((Date.now() - started) / 1000).toFixed(1)}s`)
}
process.exit(0)
