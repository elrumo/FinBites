import { expect, test } from 'bun:test'
import { appLayer } from '../server/utils/self-update'

// As Docker Hub serves the lite image: the base image's layers, then the Dockerfile's two COPYs; ENV and CMD make none.
const config = {
  config: { Env: ['PATH=/usr/bin', 'GIT_SHA=b98c6d2', 'IMAGE_RUNTIME=1', 'X=a=b'] },
  history: [
    { created_by: '# debian.sh --arch arm64' },
    { created_by: 'ENV BUN_INSTALL_BIN=/usr/local/bin', empty_layer: true },
    { created_by: 'RUN /bin/sh -c groupadd bun' },
    { created_by: 'WORKDIR /app' },
    { created_by: 'COPY /app/.output ./.output # buildkit' },
    { created_by: 'COPY /app/.scripts ./scripts # buildkit' },
    { created_by: 'ENV NODE_ENV=production', empty_layer: true },
    { created_by: 'CMD ["bun", "scripts/start.js"]', empty_layer: true }
  ]
}
const layer = (n: number) => ({ digest: `sha256:${n}`, mediaType: 'application/vnd.oci.image.layer.v1.tar+gzip' })
const manifest = { config: { digest: 'sha256:c' }, layers: [1, 2, 3, 4, 5].map(layer) }

test('the .output layer is the one its COPY made, counting only history entries with a layer', () => {
  expect(appLayer(manifest, config)).toEqual({ layer: layer(4), sha: 'b98c6d2', runtime: '1' })
})

test('an image without that COPY has nothing to install', () => {
  expect(appLayer(manifest, { config: {}, history: [{ created_by: 'RUN true' }] })).toEqual({ layer: undefined, sha: undefined, runtime: undefined })
})
