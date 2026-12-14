declare global {
  interface Window { HelpBites?: any[] & { push: (cmd: unknown[]) => void } }
}

/** Talk to the HelpBites support widget (loaded by plugins/helpbites.client.ts once a user is signed in) or file a ticket from your own form. */
export function useHelpBites() {
  const push = (...cmd: unknown[]) => { if (import.meta.client) (window.HelpBites ||= [] as any).push(cmd) }
  return {
    open: () => push('open'),
    close: () => push('close'),
    /** Tell support what the user is looking at: `{ type, id, label, url }`. */
    setContext: (context: Record<string, unknown>) => push('setContext', context),
    /** Open a ticket without the chat UI. */
    ticket: (body: { subject?: string, body: string, type?: string, fields?: Record<string, unknown> }) =>
      $fetch<{ id: string }>('/api/helpbites/ticket', { method: 'POST', body, headers: { 'Idempotency-Key': crypto.randomUUID() } })
  }
}
