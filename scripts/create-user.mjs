// Create an account without the sign-up page (closed sign-ups, first admin, tests).
//   bun scripts/create-user.mjs you@example.com 'a long password' ["Your Name"]
import { parseRequest } from '../server/utils/parse.ts'

const [email, password, name = ''] = process.argv.slice(2)
if (!email || !password) { console.error('Usage: bun scripts/create-user.mjs <email> <password> [name]'); process.exit(1) }
const user = await parseRequest('/users', { master: true, body: { username: email.toLowerCase(), email: email.toLowerCase(), password, name } })
console.log(`✓ created ${email} (${user.objectId})`)
process.exit(0)
