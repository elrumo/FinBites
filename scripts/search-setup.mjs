// Create the search indexes (and their vector layout when embeddings are on) on every Meilisearch instance.
//   bun scripts/search-setup.mjs [index…] [--recreate] [--endpoint N]
// --recreate drops each index first (needed after changing EMBEDDING_MODEL); refill it with reindex.mjs.
// --endpoint N touches only the Nth instance of MEILI_PEERS (1 = primary).
import { args } from './_args.mjs'
import { getSearchIndex, prepareIndex, searchIndexes } from '../server/utils/searchIndexes.ts'
import { meiliEndpoints } from '../server/utils/meili.ts'

const a = args(process.argv.slice(2))
const all = meiliEndpoints()
if (!all.length) { console.error('Meilisearch is not configured (MEILI_URL / MEILI_PEERS)'); process.exit(1) }
const targets = a.values.endpoint ? [all[Number(a.values.endpoint) - 1]].filter(Boolean) : all
if (!targets.length) { console.error(`--endpoint must be 1..${all.length}`); process.exit(1) }

for (const name of a._.length ? a._ : Object.keys(searchIndexes)) {
  const index = getSearchIndex(name)
  if (!index) { console.error(`Unknown index "${name}". Known: ${Object.keys(searchIndexes).join(', ')}`); process.exit(1) }
  const { semantic, dimensions } = await prepareIndex(index, { endpoints: targets, recreate: a.flags.has('recreate') })
  console.log(`✓ ${name} on ${targets.length} instance(s): ${semantic ? `semantic, ${dimensions} dimensions` : 'keywords only'}`)
}
process.exit(0)
