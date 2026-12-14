// Writes placeholder PWA icons (solid brand colour) to public/. Replace them
// with real artwork when you have it; no image library needed for this.
import { deflateSync } from 'node:zlib'
import { writeFileSync } from 'node:fs'

const crcTable = Array.from({ length: 256 }, (_, n) => {
  let c = n
  for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1
  return c >>> 0
})
const crc = buf => (buf.reduce((c, b) => crcTable[(c ^ b) & 0xff] ^ (c >>> 8), 0xffffffff) ^ 0xffffffff) >>> 0
const chunk = (type, data) => {
  const body = Buffer.concat([Buffer.from(type), data])
  const out = Buffer.alloc(body.length + 8)
  out.writeUInt32BE(data.length, 0)
  body.copy(out, 4)
  out.writeUInt32BE(crc(body), body.length + 4)
  return out
}

function png(size, [r, g, b], [r2, g2, b2]) {
  const row = 1 + size * 3
  const raw = Buffer.alloc(row * size)
  const lo = size * 0.3, hi = size * 0.7
  for (let y = 0; y < size; y++) {
    raw[y * row] = 0
    for (let x = 0; x < size; x++) {
      const inner = x > lo && x < hi && y > lo && y < hi
      const [pr, pg, pb] = inner ? [r2, g2, b2] : [r, g, b]
      raw.set([pr, pg, pb], y * row + 1 + x * 3)
    }
  }
  const head = Buffer.alloc(13)
  head.writeUInt32BE(size, 0); head.writeUInt32BE(size, 4); head[8] = 8; head[9] = 2
  return Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk('IHDR', head), chunk('IDAT', deflateSync(raw)), chunk('IEND', Buffer.alloc(0))])
}

for (const size of [192, 512]) writeFileSync(new URL(`../public/pwa-${size}.png`, import.meta.url), png(size, [16, 185, 129], [255, 255, 255]))
console.log('Wrote public/pwa-192.png and public/pwa-512.png')
