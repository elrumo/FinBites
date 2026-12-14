import { EndpointDown, endpointList, withFailover } from './endpoints'
import { httpError } from './httpError'

// Parse Server over its REST API: no SDK, no global state. The server list is
// PARSE_PEERS (ordered primary, secondary, tertiary) with this server's slot
// replaced by PARSE_URL, the internal address (http://sb-parse:1337/parse under
// compose). Parse is never exposed publicly; only apps (and, between servers,
// the private network) reach it.

export class ParseError extends Error {
  constructor(public code: number, message: string, public status: number) { super(message) }
}

type ParseOptions = { method?: string, body?: unknown, sessionToken?: string, master?: boolean }

export const parseEndpoints = () => endpointList('PARSE', process.env.PARSE_URL).map(u => u.replace(/\/+$/, ''))

function parseHeaders(options: ParseOptions, json: boolean): Record<string, string> {
  const headers: Record<string, string> = { 'X-Parse-Application-Id': process.env.PARSE_ID || '', 'X-Parse-Revocable-Session': '1' }
  if (options.master) headers['X-Parse-Master-Key'] = process.env.PARSE_MASTER_KEY || ''
  if (options.sessionToken) headers['X-Parse-Session-Token'] = options.sessionToken
  if (json) headers['Content-Type'] = 'application/json'
  return headers
}

async function send(base: string, path: string, init: RequestInit): Promise<Response> {
  try {
    const res = await fetch(`${base}${path}`, { ...init, signal: AbortSignal.timeout(15_000) })
    if (res.status >= 502 && res.status <= 504) throw new EndpointDown(base, `HTTP ${res.status}`)
    return res
  } catch (error) {
    throw error instanceof EndpointDown ? error : new EndpointDown(base, (error as Error).message)
  }
}

export async function parseRequest<T = any>(path: string, options: ParseOptions = {}): Promise<T> {
  if (!process.env.PARSE_ID) throw httpError(503, 'Parse is not configured (PARSE_URL, PARSE_ID)')
  const endpoints = parseEndpoints()
  if (!endpoints.length) throw httpError(503, 'Parse is not configured (PARSE_URL, PARSE_ID)')
  const res = await withFailover(endpoints, base => send(base, path, {
    method: options.method || (options.body ? 'POST' : 'GET'),
    headers: parseHeaders(options, options.body !== undefined),
    body: options.body === undefined ? undefined : JSON.stringify(options.body)
  }))
  const data = await res.json().catch(() => ({})) as any
  if (!res.ok) throw new ParseError(Number(data.code || 0), String(data.error || res.statusText), res.status)
  return data as T
}

/** Every object of a class, page by page (ordered by objectId so pages are stable while data changes). Master key. */
export async function* parseEach(className: string, pageSize = 500): AsyncGenerator<Record<string, any>[]> {
  let after = ''
  for (;;) {
    const where = after ? `&where=${encodeURIComponent(JSON.stringify({ objectId: { $gt: after } }))}` : ''
    const { results } = await parseRequest<{ results: Record<string, any>[] }>(`/classes/${className}?order=objectId&limit=${pageSize}${where}`, { master: true })
    if (!results.length) return
    yield results
    after = results.at(-1)!.objectId
    if (results.length < pageSize) return
  }
}

/** Parse error codes worth telling the user about; everything else is a generic failure. */
export function parseErrorToHttp(error: unknown) {
  if (!(error instanceof ParseError)) return error
  const known: Record<number, [number, string]> = {
    101: [401, 'Invalid email or password'],
    200: [400, 'Email is required'],
    201: [400, 'Password is required'],
    202: [409, 'An account with this email already exists'],
    203: [409, 'An account with this email already exists'],
    205: [409, 'An account with this email already exists'],
    209: [401, 'Your session has expired, sign in again']
  }
  const [statusCode, statusMessage] = known[error.code] || [error.status >= 500 ? 502 : 400, 'Request to the account service failed']
  return httpError(statusCode, statusMessage)
}

/** Store a file in Parse (GridFS, or S3 when PARSE_FILES=s3). Server-side only: public uploads are disabled. Returns its public URL. */
export async function parseUploadFile(name: string, bytes: Uint8Array | Buffer, contentType: string): Promise<{ name: string, url: string }> {
  const res = await withFailover(parseEndpoints(), base => send(base, `/files/${encodeURIComponent(name)}`, {
    method: 'POST', headers: { ...parseHeaders({ master: true }, false), 'Content-Type': contentType }, body: bytes as any
  }))
  if (!res.ok) throw httpError(502, 'File upload failed')
  return await res.json() as { name: string, url: string }
}
