// The terminal messages of one connection: its requests start, attach to, list and end sessions of
// the host, and what it streams is typed into and resized.

import { HostError, type Handlers } from '../shared/dispatch.ts'
import { terminalClientStreamSchema } from '../shared/terminal.ts'
import type { Sessions, Sink } from './terminal-sessions.ts'

// The terminal messages of one connection, over the host's sessions.
export function terminalHandlers(sessions: Sessions, owner: string, sink: Sink): Handlers {
  return {
    'terminal.start': (params) => sessions.start(params, owner, sink),
    'terminal.attach': ({ session, cols, rows, pages }) =>
      sessions.attach(session, owner, sink, { cols, rows }, pages === true),
    'terminal.list': () => ({ sessions: sessions.list(owner) }),
    'terminal.close': ({ session }) => {
      sessions.close(session, owner)
      return null
    },
  }
}

// What the page types and the size it gives, for a session it is attached to.
export function terminalStream(
  sessions: Sessions,
  owner: string,
  sink: Sink,
): (session: string, data: unknown) => void {
  return (session, data) => {
    const parsed = terminalClientStreamSchema.safeParse(data)
    if (!parsed.success) return
    try {
      const message = parsed.data
      if (message.type === 'input') sessions.input(session, owner, sink, message.data)
      else if (message.type === 'resize') {
        sessions.resize(session, owner, sink, message.cols, message.rows)
      } else sessions.transcriptPage(session, owner, sink, message)
    } catch (error) {
      // A stream of a session that is not there or not this user's says nothing back.
      if (!(error instanceof HostError)) throw error
    }
  }
}
