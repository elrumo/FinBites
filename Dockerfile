FROM oven/bun:1 AS build
# nuxt build runs under Node (its shebang): Bun lacks node:module findPackageJSON, used by the PWA build.
COPY --from=node:24-slim /usr/local/bin/node /usr/local/bin/node
WORKDIR /app
COPY package.json bun.lock* ./
RUN bun install --frozen-lockfile || bun install
COPY . .
# The commit, which is also the image's tag on Docker Hub: the app compares it with `latest` there to offer
# updates (server/api/version.get.ts). Pass it when publishing: --build-arg GIT_SHA=<short sha>.
ARG GIT_SHA=
# --build-arg LITE=1: the lite image (no accounts or database; data in the browser, the user's own AI). See nuxt.config.ts.
ARG LITE=
RUN bun run build
# Ops scripts (reindex, search-push, cluster-status…) as standalone bundles, so
# `docker compose exec app bun scripts/reindex.js` works without node_modules.
RUN bun build scripts/[!_]*.mjs --target bun --outdir /app/.scripts \
    --external @huggingface/transformers --external onnxruntime-node --external sharp

FROM oven/bun:1
WORKDIR /app
COPY --from=build /app/.output ./.output
COPY --from=build /app/.scripts ./scripts
ARG GIT_SHA=
# IMAGE_RUNTIME: bump it when this stage changes so that code from another image can't run on it (Bun's
# major, a system package, scripts/start.mjs): the alert's button (self-update) then refuses, and the
# command, which replaces the whole image, is the way to that version.
ENV NODE_ENV=production GIT_SHA=$GIT_SHA NITRO_PORT=3000 IMAGE_RUNTIME=1
EXPOSE 3000
HEALTHCHECK --interval=15s --timeout=5s --start-period=20s CMD ["bun", "-e", "fetch('http://127.0.0.1:3000/api/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"]
# The server, from the image or from a newer release the app downloaded itself (scripts/start.mjs).
CMD ["bun", "scripts/start.js"]
