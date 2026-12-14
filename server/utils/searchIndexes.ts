import { embed, embedOne, embeddingDimensions, embeddingsConfigured } from './embeddings'
import { meili, meiliDeleteIndexOn, meiliEndpoints, type IndexSettings } from './meili'
import { parseEach } from './parse'

// Your searchable collections, in one place. Each index is rebuilt from its
// Parse class (the source of truth) by `bun scripts/reindex.mjs`, and written
// live with `indexDocs`. Add an entry here to make a new collection searchable
// (and reindexable, repairable and pushable) with no other code.

export type SearchIndex = {
  uid: string
  /** The Parse class the documents come from. */
  parseClass: string
  settings: IndexSettings
  /** Parse object -> Meilisearch document (`id` is required). */
  toDocument: (object: Record<string, any>) => Record<string, unknown> & { id: string }
  /** The text that stands for a document in semantic search. Omit for a keyword-only index. */
  embedText?: (doc: Record<string, any>) => string
}

export const searchIndexes: Record<string, SearchIndex> = {
  examples: {
    uid: 'examples',
    parseClass: 'Example',
    settings: { searchable: ['title', 'body'], filterable: ['authorId'] },
    toDocument: o => ({ id: o.objectId, title: o.title || '', body: o.body || '', authorId: o.authorId || '' }),
    embedText: d => `${d.title}\n${d.body}`
  }
}

export const getSearchIndex = (name: string) => Object.hasOwn(searchIndexes, name) ? searchIndexes[name]! : undefined

/** Is this index semantic right now: it declares embedText and an embedding source is configured (or `dimensions` is given, when vectors arrive from elsewhere). */
const isSemantic = (index: SearchIndex, dimensions?: number) => Boolean(index.embedText && (dimensions || embeddingsConfigured()))

/**
 * Create the index (and its vector layout when semantic) on the given instances, default all.
 * `recreate` drops it first: required after changing the embedding model.
 */
export async function prepareIndex(index: SearchIndex, options: { endpoints?: string[], recreate?: boolean, dimensions?: number } = {}) {
  const endpoints = options.endpoints || meiliEndpoints()
  if (options.recreate) for (const base of endpoints) await meiliDeleteIndexOn(base, index.uid)
  const dimensions = isSemantic(index, options.dimensions) ? (options.dimensions || await embeddingDimensions()) : undefined
  // ensureIndex remembers what it did per process; a recreate must run again.
  await meili.ensureIndex(index.uid, index.settings, dimensions ? { dimensions } : undefined, endpoints, options.recreate)
  return { semantic: Boolean(dimensions), dimensions }
}

/** Write documents to the index, adding `_vectors` when it is semantic and they have none yet. */
export async function indexDocs(index: SearchIndex, docs: (Record<string, any> & { id: string })[], options: { endpoints?: string[], embed?: boolean, dimensions?: number } = {}) {
  const { semantic } = await prepareIndex(index, { endpoints: options.endpoints, dimensions: options.dimensions })
  let out: Record<string, unknown>[] = docs
  if (semantic && options.embed !== false) {
    const todo = docs.filter(d => !d._vectors)
    const vectors = todo.length ? await embed(todo.map(d => index.embedText!(d))) : []
    const byId = new Map(todo.map((d, i) => [d.id, vectors[i]!]))
    out = docs.map(d => d._vectors ? d : { ...d, _vectors: { default: byId.get(d.id) } })
  }
  await meili.add(index.uid, out, options.endpoints)
  return out.length
}

/** Search an index. `semantic` (0-1) blends meaning into the keyword ranking when the index is semantic; omitted = the default blend, 0 = keywords only. */
export async function searchDocs(index: SearchIndex, q: string, options: { limit?: number, filter?: string, semantic?: number } = {}) {
  await prepareIndex(index)
  let vector: number[] | undefined
  if (q.trim() && index.embedText && embeddingsConfigured() && options.semantic !== 0) {
    // A failing embedder must not take search down: fall back to keywords.
    vector = await embedOne(q).catch((error) => { console.warn('[search] embedding failed, using keywords only:', error.message); return undefined })
  }
  return meili.search(index.uid, q, { limit: options.limit, filter: options.filter, vector, semanticRatio: options.semantic ?? 0.5 })
}

/** Every document of an index as it should be searchable, straight from Parse, one page at a time. */
export async function* sourceDocuments(index: SearchIndex, pageSize = 100) {
  for await (const page of parseEach(index.parseClass, pageSize)) yield page.map(index.toDocument)
}
