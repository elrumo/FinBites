# Search

Meilisearch holds the indexes; **Parse is the source of truth**, so any index can be rebuilt. Keyword search needs only Meilisearch (`startbites add meilisearch`). **Semantic (hybrid) search** adds vectors: a query matches on meaning as well as words ("I forgot my login" finds "Reset your password").

## Define an index

`server/utils/searchIndexes.ts` is the registry. One entry makes a collection searchable, reindexable, repairable and pushable:

```ts
posts: {
  uid: 'posts',
  parseClass: 'Post',
  settings: { searchable: ['title', 'body'], filterable: ['authorId'] },
  toDocument: o => ({ id: o.objectId, title: o.title, body: o.body, authorId: o.authorId }),
  embedText: d => `${d.title}\n${d.body}`          // omit for a keyword-only index
}
```

Write live with `indexDocs(index, docs)` (adds vectors when the index is semantic) and read with `searchDocs(index, query, { semantic: 0.5 })` (`0` keywords only, `1` meaning only). `server/api/search/examples.*` shows both, with Parse as the store.

## Where embeddings come from (`EMBEDDING_PROVIDER`)

| | |
|---|---|
| `local` | A model run by the app with transformers.js (`EMBEDDING_MODEL`, default `Xenova/all-MiniLM-L6-v2`, 384 dimensions, a few ms per query on CPU). `startbites add semantic` installs `@huggingface/transformers` for you and sets `EMBEDDINGS_LOCAL=1` so the Docker image includes it. Models are cached in a volume. |
| `openai` | Any OpenAI-compatible `/embeddings` API: OpenAI (`EMBEDDING_API_KEY`, default model `text-embedding-3-small`; `EMBEDDING_DIMENSIONS` shortens it), LiteLLM, or another StartBites app. |
| none | Keyword search only. |

Vectors are always computed by this app and handed to Meilisearch (a `userProvided` embedder), so every source ends up in the same index layout. **Changing the model changes the vector size**: run `bun run reindex --recreate`.

## Embedding on a dev machine, storing in production

Bulk-embedding on a small server is slow. Two ways to use a faster machine, both with the *same* `EMBEDDING_MODEL` in both places (production still embeds each query, which one short string at a time is cheap):

1. **Push** (`bun run search:push`). On your dev machine, with `EMBEDDING_PROVIDER=local`:
   ```bash
   bun scripts/search-push.mjs --from https://app.example.com --token $SEARCH_ADMIN_TOKEN
   ```
   It pulls documents from `GET /api/admin/search/:index/export`, embeds them locally, and posts them with their vectors to `POST /api/admin/search/:index/ingest`, which writes them to every Meilisearch instance (and rejects vectors of the wrong size). Needs only the app's public URL; `SEARCH_ADMIN_TOKEN` (16+ characters) must be set on the deployment, otherwise those routes answer 404.
2. **Embeddings endpoint.** `POST /api/embeddings` is an OpenAI-compatible server for whatever embedding source the app has, so `bun run dev` on your laptop (`EMBEDDING_PROVIDER=local`, `EMBEDDINGS_SERVER_KEY` set) can be called by a deployment through a tunnel (`EMBEDDING_PROVIDER=openai`, `EMBEDDING_BASE_URL=https://<laptop>/api`, `EMBEDDING_API_KEY=<that key>`) when it runs `reindex`.

## Scripts

`search:setup` creates indexes and vector layout on every instance; `reindex [index…] [--endpoint N] [--recreate] [--no-embed] [--batch N]` rebuilds from Parse (`--endpoint 2` repairs only the second Meilisearch of `MEILI_PEERS`; `--recreate` also drops documents deleted from Parse). In a deployment: `docker compose exec app bun scripts/reindex.js`.
