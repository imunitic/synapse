// The terminal sessions of the host. A session is held here and not by a connection: a client that
// is gone leaves it running, and one that attaches later gets the screen as the program drew it and
// then what the program prints. A session ends when its program exits and its tab is closed, or
// when no client has been attached to it for DETACHED_TTL_MS.

import { randomBytes } from 'node:crypto'
import { rm } from 'node:fs/promises'
import { join, sep } from 'node:path'
import serializePackage from '@xterm/addon-serialize'
import unicodePackage from '@xterm/addon-unicode11'
import headlessPackage from '@xterm/headless'
import type { TerminalHostStream, TerminalInfo, TerminalStartParams } from '../shared/terminal.ts'
import { HostError } from '../shared/dispatch.ts'
import { prepare, type GivenRun, type Pty, type TerminalDeps } from './terminal.ts'
import { batchLines, TranscriptTail, type PageQuery } from './transcript-batches.ts'
import { watchTranscripts, type Watcher } from './transcripts.ts'

// A session with no client attached for this long is ended. A fixed value.
export const DETACHED_TTL_MS = 12 * 60 * 60 * 1000

// How often a shutdown looks whether the sessions it ended have exited.
const SHUTDOWN_POLL_MS = 50

const sleep = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms))

// What the screen keeps above what shows, which a client that attaches is given.
const SCROLLBACK_LINES = 100

// What the screen sent on attach may be, as JSON: well under the gateway's 1 MiB message.
const MAX_SCREEN_BYTES = 512 * 1024

// The size of a terminal no page has shown yet.
const UNSHOWN_SIZE = { cols: 120, rows: 32 }

interface Headless {
  write(data: string, done?: () => void): void
  resize(cols: number, rows: number): void
  loadAddon(addon: unknown): void
  unicode: { activeVersion: string }
  buffer: {
    active: {
      length: number
      getLine(
        at: number,
      ): { isWrapped: boolean; translateToString(trimRight: boolean): string } | undefined
    }
  }
  dispose(): void
}

interface Serializer {
  serialize(options: { scrollback: number }): string
}

const { Terminal: HeadlessTerminal } = headlessPackage as unknown as {
  Terminal: new (options: {
    cols: number
    rows: number
    scrollback: number
    allowProposedApi: boolean
  }) => Headless
}
const { SerializeAddon } = serializePackage as unknown as { SerializeAddon: new () => Serializer }
const { Unicode11Addon } = unicodePackage as unknown as { Unicode11Addon: new () => object }

// Where a session's output goes: one for each connection that is attached to it.
export interface Sink {
  send(session: string, message: TerminalHostStream): void
}

// What the terminal sessions of a host need.
export interface SessionsDeps extends TerminalDeps {
  // Runs `action` after `ms` and returns what cancels it. The clock of the 12 hours, injected so
  // that the tests do not wait for it.
  schedule?: (action: () => void, ms: number) => () => void
  // Called when the program of a session exits.
  onExit?: () => void
}

interface Attached {
  // Output that arrives while the snapshot is being made waits here, so that it follows it.
  waiting: boolean
  buffer: TerminalHostStream[]
}

interface Session {
  info: Omit<TerminalInfo, 'exited'>
  owner: string
  pty: Pty
  screen: Headless
  serializer: Serializer
  sinks: Map<Sink, Attached>
  exited: number | null
  watcher: Watcher
  sessionsDir: string
  // What the conversations followed in it said, for a client that attaches later.
  sources: Map<string, TerminalHostStream & { type: 'transcript-source' }>
  // Held to sizes that fit the bus; see transcript-batches.ts.
  lines: Map<string, TranscriptTail>
  cancelExpiry: (() => void) | null
}

const defaultSchedule = (action: () => void, ms: number): (() => void) => {
  const timer = setTimeout(action, ms)
  timer.unref()
  return () => clearTimeout(timer)
}

// The text of a screen and its scrollback, a wrapped line as one, without the empty lines at its end.
function textOf(screen: Headless): string {
  const { active } = screen.buffer
  let text = ''
  for (let at = 0; at < active.length; at++) {
    const line = active.getLine(at)
    if (line === undefined) continue
    if (at > 0 && !line.isWrapped) text += '\n'
    // A line that goes on keeps the spaces at its end.
    text += line.translateToString(active.getLine(at + 1)?.isWrapped !== true)
  }
  const shown = text.trimEnd()
  return shown === '' ? '' : `${shown}\n`
}

// How the program of a run ended, and what its terminal showed then; empty when the session was
// closed before.
export interface Ending {
  code: number
  screen: string
}

// A pipeline run that the host starts in a terminal without a page asking.
export interface StartedRun extends GivenRun {
  session: string
  title: string
  cwd: string
  pipeline?: string | undefined
}

// The terminal sessions of a host, which outlive the pages that show them.
export interface Sessions {
  start(params: TerminalStartParams, owner: string, sink: Sink): Promise<TerminalInfo>
  // Starts a run no page asked for, in a session no page is attached to, and announces it.
  startRun(run: StartedRun, owner: string): Promise<{ ended: Promise<Ending> }>
  // Calls `show` with each session the host starts by itself. Returns what ends the subscription.
  subscribeStarted(show: (info: TerminalInfo) => void): () => void
  // `pages`: the client asks for conversation lines itself; otherwise the kept lines are sent.
  attach(
    id: string,
    owner: string,
    sink: Sink,
    size: { cols: number; rows: number },
    pages?: boolean,
  ): TerminalInfo
  // Ends what a connection had attached, without ending the sessions.
  detachAll(sink: Sink): void
  input(id: string, owner: string, sink: Sink, data: string): void
  // Answers a page of a followed conversation on the stream of the session.
  transcriptPage(id: string, owner: string, sink: Sink, query: { id: string } & PageQuery): void
  resize(id: string, owner: string, sink: Sink, cols: number, rows: number): void
  // Ends a session and its program.
  close(id: string, owner: string): void
  list(owner: string): TerminalInfo[]
  // Ends every session and its process group: SIGHUP, then SIGKILL to what is left after
  // graceMs. Resolves when every session is gone.
  shutdown(graceMs: number): Promise<void>
}

// An empty set of sessions.
export function createSessions(deps: SessionsDeps): Sessions {
  const schedule = deps.schedule ?? defaultSchedule
  const sessions = new Map<string, Session>()
  // The sessions being started, so that two starts of one id do not both go on.
  const starting = new Set<string>()
  const started = new Set<(info: TerminalInfo) => void>()

  const infoOf = (session: Session): TerminalInfo => ({ ...session.info, exited: session.exited })

  function owned(id: string, owner: string): Session {
    const session = sessions.get(id)
    if (session === undefined) throw new HostError('not_found', `there is no session ${id}`)
    // A session belongs to the user who started it, and only that user can attach.
    if (session.owner !== owner) {
      throw new HostError('forbidden', 'the session belongs to another user')
    }
    return session
  }

  function destroy(session: Session): void {
    session.cancelExpiry?.()
    session.cancelExpiry = null
    if (session.exited === null) session.pty.kill()
    session.watcher.stop()
    session.screen.dispose()
    sessions.delete(session.info.session)
    // The folder is this session's own, inside the folder of the terminals.
    if (session.sessionsDir.startsWith(deps.sessionsRoot + sep)) {
      void rm(session.sessionsDir, { recursive: true, force: true })
    }
  }

  function expireWhenUnattended(session: Session): void {
    if (session.sinks.size > 0 || session.cancelExpiry !== null) return
    session.cancelExpiry = schedule(() => destroy(session), DETACHED_TTL_MS)
  }

  function deliver(session: Session, message: TerminalHostStream): void {
    for (const [sink, attached] of session.sinks) {
      if (attached.waiting) attached.buffer.push(message)
      else sink.send(session.info.session, message)
    }
  }

  // A source as it is sent: with the lines kept of its conversation.
  function sourceOf(
    session: Session,
    source: TerminalHostStream & { type: 'transcript-source' },
  ): TerminalHostStream {
    const tail = session.lines.get(source.id)
    return { ...source, first: tail?.first ?? 0, next: tail?.next ?? 0 }
  }

  // The screen with its scrollback, or without it when that would not fit in one message.
  function screenOf(session: Session): string {
    const full = session.serializer.serialize({ scrollback: SCROLLBACK_LINES })
    if (Buffer.byteLength(JSON.stringify(full)) <= MAX_SCREEN_BYTES) return full
    return session.serializer.serialize({ scrollback: 0 })
  }

  const live = () => [...sessions.values()].filter((s) => s.exited === null).length

  // Starts a session, attached to `sink` when there is one.
  async function open(
    params: TerminalStartParams,
    owner: string,
    sink: Sink | null,
    given?: GivenRun & { pipeline?: string | undefined },
    onEnd?: (ending: Ending) => void,
  ): Promise<Session> {
    if (sessions.has(params.session) || starting.has(params.session)) {
      throw new HostError('conflict', 'the session has started already')
    }
    if (live() + starting.size >= deps.maxTerminals) {
      throw new HostError('conflict', 'too many terminals are open')
    }
    starting.add(params.session)
    // The registrations of the runs in this terminal.
    const sessionsDir = join(deps.sessionsRoot, randomBytes(6).toString('hex'))
    let prepared
    try {
      prepared = await prepare(params, deps, sessionsDir, given)
    } finally {
      starting.delete(params.session)
    }
    const screen = new HeadlessTerminal({
      cols: params.cols,
      rows: params.rows,
      scrollback: SCROLLBACK_LINES,
      allowProposedApi: true,
    })
    const serializer = new SerializeAddon()
    screen.loadAddon(serializer)
    // The widths of characters are those of the terminal that shows the screen.
    screen.loadAddon(new Unicode11Addon())
    screen.unicode.activeVersion = '11'
    const session: Session = {
      info: {
        session: params.session,
        title: params.title,
        // An attach terminal shows the run it opens, as an interactive run's terminal does.
        kind: params.kind === 'Attach' ? 'Pipeline' : params.kind,
        cwd: prepared.cwd,
        ...((params.pipeline ?? given?.pipeline) === undefined
          ? {}
          : { pipeline: params.pipeline ?? given?.pipeline }),
        ...(prepared.executionId === undefined ? {} : { executionId: prepared.executionId }),
        loaded: prepared.loaded,
        note: prepared.note,
      },
      owner,
      pty: prepared.pty,
      screen,
      serializer,
      sinks: new Map(sink === null ? [] : [[sink, { waiting: false, buffer: [] }]]),
      exited: null,
      watcher: undefined as unknown as Watcher,
      sessionsDir,
      sources: new Map(),
      lines: new Map(),
      cancelExpiry: null,
    }
    sessions.set(params.session, session)
    prepared.pty.onData((data) => {
      screen.write(data)
      deliver(session, { type: 'output', data })
    })
    prepared.pty.onExit(({ exitCode }) => {
      session.exited = exitCode
      session.watcher.stop()
      const held = sessions.get(params.session) === session
      // Asked for before a page hears of the end, and can close the session.
      if (onEnd !== undefined) {
        if (held) screen.write('', () => onEnd({ code: exitCode, screen: textOf(screen) }))
        else onEnd({ code: exitCode, screen: '' })
      }
      deliver(session, { type: 'exit', code: exitCode })
      if (held && session.sinks.size === 0) expireWhenUnattended(session)
      deps.onExit?.()
    })
    session.watcher = (deps.watch ?? watchTranscripts)({
      dir: sessionsDir,
      home: deps.environment.home,
      events: {
        onSource: (source) => {
          const message = { type: 'transcript-source', ...source } as const
          session.sources.set(source.id, message)
          deliver(session, sourceOf(session, message))
        },
        onLines: (id, lines) => {
          let tail = session.lines.get(id)
          if (tail === undefined) {
            tail = new TranscriptTail()
            session.lines.set(id, tail)
          }
          // A resumed conversation is read from its start, which can be megabytes at once: only
          // what the tail keeps of it is sent.
          const added = tail.add(lines)
          let from = added.from
          for (const batch of batchLines(added.lines, undefined, added.sizes)) {
            deliver(session, { type: 'transcript', id, lines: batch, from })
            from += batch.length
          }
        },
      },
    })
    prepared.follow?.(session.watcher)
    return session
  }

  return {
    async start(params, owner, sink) {
      return infoOf(await open(params, owner, sink))
    },

    async startRun(run, owner) {
      let end: (ending: Ending) => void = () => undefined
      const ended = new Promise<Ending>((resolve) => (end = resolve))
      const { session: id, title, cwd, ...given } = run
      const session = await open(
        { session: id, title, kind: 'Pipeline', cwd, ...UNSHOWN_SIZE },
        owner,
        null,
        given,
        end,
      )
      expireWhenUnattended(session)
      for (const show of [...started]) show(infoOf(session))
      return { ended }
    },

    subscribeStarted(show) {
      started.add(show)
      return () => started.delete(show)
    },

    attach(id, owner, sink, size, pages = false) {
      const session = owned(id, owner)
      session.cancelExpiry?.()
      session.cancelExpiry = null
      if (session.exited === null) {
        session.pty.resize(size.cols, size.rows)
        session.screen.resize(size.cols, size.rows)
      }
      const attached: Attached = { waiting: true, buffer: [] }
      session.sinks.set(sink, attached)
      // A write that is done is one after which the screen has all that was printed before it, and
      // none of what is printed after: the snapshot is exactly the line between the two.
      session.screen.write('', () => {
        if (session.sinks.get(sink) !== attached) return
        sink.send(id, { type: 'snapshot', data: screenOf(session) })
        // The conversations are named with what is kept of them; a paging client asks for their
        // lines, and any other is sent them, as it was before paging.
        for (const source of session.sources.values()) sink.send(id, sourceOf(session, source))
        if (!pages) {
          for (const [lineId, tail] of session.lines) {
            const kept = tail.page({ after: tail.first }, Infinity)
            let from = kept.from
            for (const batch of batchLines(kept.lines)) {
              sink.send(id, { type: 'transcript', id: lineId, lines: batch, from })
              from += batch.length
            }
          }
        }
        for (const message of attached.buffer.splice(0)) sink.send(id, message)
        attached.waiting = false
        if (session.exited !== null) sink.send(id, { type: 'exit', code: session.exited })
      })
      return infoOf(session)
    },

    detachAll(sink) {
      for (const session of sessions.values()) {
        if (session.sinks.delete(sink)) expireWhenUnattended(session)
      }
    },

    input(id, owner, sink, data) {
      const session = owned(id, owner)
      if (session.sinks.has(sink) && session.exited === null) session.pty.write(data)
    },

    transcriptPage(id, owner, sink, query) {
      const session = owned(id, owner)
      const attached = session.sinks.get(sink)
      if (attached === undefined) return
      const tail = session.lines.get(query.id)
      const page = tail?.page(query) ?? { lines: [], from: 0, first: 0, next: 0 }
      const message = { type: 'transcript-page', id: query.id, ...page } as const
      // Asked while the screen is being made: it follows the screen, as live lines do.
      if (attached.waiting) attached.buffer.push(message)
      else sink.send(id, message)
    },

    resize(id, owner, sink, cols, rows) {
      const session = owned(id, owner)
      if (!session.sinks.has(sink) || session.exited !== null) return
      session.pty.resize(cols, rows)
      session.screen.resize(cols, rows)
    },

    close(id, owner) {
      destroy(owned(id, owner))
    },

    list(owner) {
      return [...sessions.values()].filter((s) => s.owner === owner).map(infoOf)
    },

    async shutdown(graceMs) {
      const all = [...sessions.values()]
      const running = (session: Session) => session.exited === null
      const ending = all.filter(running)
      for (const session of ending) session.pty.signal('terminate')
      const deadline = Date.now() + graceMs
      while (ending.some(running) && Date.now() < deadline) await sleep(SHUTDOWN_POLL_MS)
      for (const session of ending.filter(running)) session.pty.signal('kill')
      for (const session of all) destroy(session)
    },
  }
}
