FROM oven/bun:1 AS build
WORKDIR /app
COPY package.json bun.lock* ./
RUN bun install --frozen-lockfile || bun install
COPY . .
ARG GIT_SHA=
RUN bun run build
# Ops scripts (reindex, search-push, cluster-status…) as standalone bundles, so
# `docker compose exec app bun scripts/reindex.js` works without node_modules.
RUN bun build scripts/[!_]*.mjs --target bun --outdir /app/.scripts \
    --external @huggingface/transformers --external onnxruntime-node --external sharp

FROM oven/bun:1
WORKDIR /app
COPY --from=build /app/.output ./.output
COPY --from=build /app/.scripts ./scripts
# EMBEDDING_PROVIDER=local runs a model inside this container: that package (and
# its native runtime) is installed only when asked for (EMBEDDINGS_LOCAL=1).
ARG EMBEDDINGS_LOCAL=0
RUN if [ "$EMBEDDINGS_LOCAL" = "1" ]; then bun add @huggingface/transformers; fi
ARG GIT_SHA=
ENV NODE_ENV=production GIT_SHA=$GIT_SHA NITRO_PORT=3000
ENV TRANSFORMERS_CACHE=/models
EXPOSE 3000
HEALTHCHECK --interval=15s --timeout=5s --start-period=20s CMD ["bun", "-e", "fetch('http://127.0.0.1:3000/api/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"]
# The browser-facing settings are read at run time from NUXT_PUBLIC_*; map them from the plain
# names in .env so `docker run --env-file .env` works without compose (compose sets them too).
CMD exec env \
    NUXT_PUBLIC_SENTRY_DSN=${NUXT_PUBLIC_SENTRY_DSN:-${SENTRY_DSN_PUBLIC:-$SENTRY_DSN}} \
    NUXT_PUBLIC_PLAUSIBLE_DOMAIN=${NUXT_PUBLIC_PLAUSIBLE_DOMAIN:-$PLAUSIBLE_DOMAIN} \
    NUXT_PUBLIC_PLAUSIBLE_SCRIPT_URL=${NUXT_PUBLIC_PLAUSIBLE_SCRIPT_URL:-${PLAUSIBLE_SCRIPT_URL:-https://plausible.io/js/script.js}} \
    bun .output/server/index.mjs
