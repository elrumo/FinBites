// An Error h3 turns into an HTTP response (it reads statusCode/statusMessage),
// without importing h3, so the same modules also run in plain Bun scripts.
export function httpError(statusCode: number, statusMessage: string, cause?: unknown): Error & { statusCode: number, statusMessage: string } {
  return Object.assign(new Error(statusMessage, { cause }), { statusCode, statusMessage })
}
