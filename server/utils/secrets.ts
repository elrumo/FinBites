import { createCipheriv, createDecipheriv, hkdfSync, randomBytes } from 'node:crypto'
import { createError } from 'h3'

// Secrets this server keeps for users and the admin (a bank connection's session, an Enable Banking key, a broker's
// token): AES-256-GCM, with a key derived from PARSE_MASTER_KEY. A copy of the database alone can't read them; the key
// is in the environment, not in the data. Changing PARSE_MASTER_KEY makes them unreadable: they are entered again.

const key = () => {
  const master = process.env.PARSE_MASTER_KEY
  if (!master) throw createError({ statusCode: 503, statusMessage: 'PARSE_MASTER_KEY is not set' })
  return Buffer.from(hkdfSync('sha256', master, 'financebites', 'secrets:v1', 32))
}

/** Text → "v1:" + base64url(iv | tag | ciphertext). */
export function seal(text: string) {
  const iv = randomBytes(12)
  const cipher = createCipheriv('aes-256-gcm', key(), iv)
  const data = Buffer.concat([cipher.update(text, 'utf8'), cipher.final()])
  return `v1:${Buffer.concat([iv, cipher.getAuthTag(), data]).toString('base64url')}`
}

/** seal's output → the text; throws when it was sealed with another key or changed. */
export function unseal(sealed: string) {
  try {
    const raw = Buffer.from(sealed.replace(/^v1:/, ''), 'base64url')
    const decipher = createDecipheriv('aes-256-gcm', key(), raw.subarray(0, 12))
    decipher.setAuthTag(raw.subarray(12, 28))
    return Buffer.concat([decipher.update(raw.subarray(28)), decipher.final()]).toString('utf8')
  } catch {
    throw createError({ statusCode: 500, statusMessage: 'No se puede leer un secreto guardado (¿cambió PARSE_MASTER_KEY?): vuelve a introducirlo' })
  }
}
