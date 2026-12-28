// A terminal session on the page.

import { registerTerminal, setHarness } from '../state/terminal-input.ts'
import {
  registerEarlier,
  setConversations,
  withTranscript,
  type FollowedConversation,
} from '../state/conversations.ts'
import { FitAddon } from '@xterm/addon-fit'
import { SearchAddon } from '@xterm/addon-search'
import { Unicode11Addon } from '@xterm/addon-unicode11'
import { WebLinksAddon } from '@xterm/addon-web-links'
import { BUILT_IN_MONO, fontStack, terminalPixels } from '../domain/fonts.ts'
import { useConfig } from '../state/config.tsx'
import { onThemeChange } from '../state/theme.ts'
import { Terminal } from '@xterm/xterm'
import '@xterm/xterm/css/xterm.css'
import { useEffect, useRef, useState } from 'react'
import type { TerminalHandle, TerminalTranscript } from '../../shared/transport.ts'
import { transport } from '../transport/index.ts'
import { followHarnessFolder, startSessionFolder } from '../state/session-folders.ts'
import { arriveAppLink } from '../state/link-source.ts'
import { openWebAddress } from '../state/open-address.ts'
import { appLinksIn, opensTerminalLink } from '../domain/web-links.ts'
import { opensTerminalSearch } from '../domain/terminal-search.ts'
import { followTouchScrolling } from '../domain/terminal-touch.ts'
import { SEARCH_LIMIT } from '../domain/search.ts'
import { TerminalSearch } from './TerminalSearch.tsx'
import { TerminalBar } from './TerminalBar.tsx'
import { endNotice } from '../domain/terminal-end.ts'
import { osc7Folder, type ConversationStart } from '../domain/terminal-bar.ts'
import type { FollowedHarness } from '../domain/activity.ts'
import { terminalName, type TerminalSession } from '../state/state.ts'

// The kinds of session that run a harness from the start.
export const HARNESS_KINDS: ReadonlySet<string> = new Set(['Claude', 'Codex', 'Opencode'])

// The kinds whose conversation the host names itself, so that an ended tab knows the id to resume.
// A Codex session's id is known only when it was opened to resume one.
const NAMED_KINDS: ReadonlySet<string> = new Set(['Claude', 'Opencode'])

// The conversation an ended session can resume in its tab: the last one of its own harness that it
// followed, else the one it was opened to resume; null when it has none.
export function resumableConversation(
  kind: string,
  followed: readonly { id: string; harness: string }[],
  resume: string | undefined,
): string | null {
  if (!HARNESS_KINDS.has(kind)) return null
  const own = NAMED_KINDS.has(kind) ? followed.findLast((f) => f.harness === kind)?.id : undefined
  return own ?? resume ?? null
}

// One session: an xterm.js terminal and the program in it. The session is asked
// for once the terminal is on the page. When the view goes away it only lets go of
// the session: React does that to every view whose code is swapped in development,
// and the session must not end then. A session is ended where it is closed.
export type TerminalViewProps = {
  session: TerminalSession
  visible: boolean
  onClose: () => void
  // Starts, in this tab, a new session that resumes the conversation; absent where a tab cannot.
  onResume?: (conversation: string) => void
  // The program ended; `failure` is why the host did not start or lost it.
  onEnded: (failure?: string) => void
  // The host holds the session, so that a view made again for it attaches.
  onClaimed: () => void
  onRun: (executionId: string) => void
  // What the agent of an interactive run said when it handed control to the person, when it did.
  waitingFor: string | null
  // Whether the bar under the terminal is shown: on the Terminals page, not on a run's page.
  bar?: boolean
}

// The terminal of one session, with its search and, when `bar` is set, the bar under it.
export function TerminalView({
  session,
  visible,
  onClose,
  onResume,
  onEnded,
  onClaimed,
  onRun,
  waitingFor,
  bar = false,
}: TerminalViewProps) {
  const host = useRef<HTMLDivElement>(null)
  const fit = useRef<FitAddon | null>(null)
  const term = useRef<Terminal | null>(null)
  const [note, setNote] = useState<string | null>(null)
  const [ended, setEnded] = useState(false)
  const [followed, setFollowed] = useState<FollowedConversation[]>([])
  // Why the session could not be attached to again after a lost connection, until it is.
  const [detached, setDetached] = useState<string | null>(null)
  // The session's handle while there is one, for what is done outside the effect that opens it.
  const opened = useRef<TerminalHandle | null>(null)
  const shown = useRef(visible)
  shown.current = visible
  // The effort and the model each followed conversation's source told, by its id.
  const [starts, setStarts] = useState<Record<string, ConversationStart>>({})
  // The folder the terminal works in now: where it started, where a harness in it works, or where
  // the shell said it went with OSC 7.
  const [folder, setFolder] = useState<string | null>(null)
  // The search, while it is open, and how often it has been asked for.
  const [search, setSearch] = useState<{ addon: SearchAddon; asked: number } | null>(null)
  // The font, size and scale of the terminals, as the settings have them.
  const { state: configState } = useConfig()
  const settings = configState.status === 'ready' ? configState.config : null
  const terminalFont = settings?.terminalFont ?? null
  const terminalFontSize = settings?.terminalFontSize ?? 15
  const fontScale = settings?.fontScale ?? 100
  const latestFont = useRef({ terminalFont, terminalFontSize, fontScale })
  latestFont.current = { terminalFont, terminalFontSize, fontScale }

  useEffect(() => {
    const element = host.current
    if (element === null) return
    // A click that selects text or focuses the terminal opens nothing.
    // An app link goes to the page's own link handling; a web address to the browser.
    const openLink = (event: MouseEvent, address: string) => {
      if (!opensTerminalLink(event, navigator.platform)) return
      if (/^synapse:\/\//i.test(address)) arriveAppLink(address)
      else openWebAddress(address)
    }
    const terminal = new Terminal({
      // The widths of characters and the marks of the search need it.
      allowProposedApi: true,
      // For a link that hides its address behind other text (OSC 8).
      linkHandler: { activate: openLink },
      cursorBlink: true,
      fontSize: terminalPixels(latestFont.current.terminalFontSize, latestFont.current.fontScale),
      fontFamily: fontStack(latestFont.current.terminalFont, BUILT_IN_MONO),
      theme: terminalColours(),
    })
    const fitter = new FitAddon()
    terminal.loadAddon(fitter)
    // Makes a web address printed as text a link.
    terminal.loadAddon(new WebLinksAddon(openLink))
    // Makes an app link printed as text a link, such as `synapse://note/synapse-180`.
    const appLinks = terminal.registerLinkProvider({
      provideLinks(y, callback) {
        const line = terminal.buffer.active.getLine(y - 1)?.translateToString(true) ?? ''
        const found = appLinksIn(line)
        callback(
          found.length === 0
            ? undefined
            : found.map(({ start, end, link }) => ({
                range: { start: { x: start + 1, y }, end: { x: end, y } },
                text: link,
                activate: (event: MouseEvent) => openLink(event, link),
              })),
        )
      },
    })
    // Characters such as emoji take the cells that the programs which draw them count.
    terminal.loadAddon(new Unicode11Addon())
    terminal.unicode.activeVersion = '11'
    const finder = new SearchAddon({ highlightLimit: SEARCH_LIMIT })
    terminal.loadAddon(finder)
    terminal.attachCustomKeyEventHandler((event) => {
      if (!opensTerminalSearch(event, navigator.platform)) return true
      if (event.type === 'keydown') {
        event.preventDefault()
        setSearch((open) => ({ addon: finder, asked: (open?.asked ?? 0) + 1 }))
      }
      return false
    })
    // A shell that reports its folder (OSC 7) moves the bar; xterm.js handles the sequence as before.
    terminal.parser.registerOscHandler(7, (data) => {
      const reported = osc7Folder(data)
      if (reported !== null) setFolder(reported)
      return false
    })
    terminal.open(element)
    const stopTouchScrolling = followTouchScrolling(element, terminal)
    term.current = terminal
    fit.current = fitter
    // The Changes sidebar sends a review to this session through it: pasted as a person's paste is,
    // in bracketed paste when the program asks for it, so that its line breaks stay in the prompt.
    // It is submitted with Enter only where the session's program is the harness itself: a harness
    // started in a shell may have ended, and the shell would run the lines as commands.
    const submits = HARNESS_KINDS.has(session.kind)
    const unregister = registerTerminal(session.id, {
      send: (text) => {
        terminal.paste(text)
        if (submits) terminal.input('\r')
        terminal.focus()
      },
      insert: (text) => {
        // A path may hold a line break, which would submit what is before it.
        terminal.paste(text.replace(/\p{Cc}/gu, ' '))
        terminal.focus()
      },
      submits,
      harness: HARNESS_KINDS.has(session.kind),
    })
    let handle: TerminalHandle | null = null
    let gone = false
    // The terminal takes the focus when its session first starts, and not again when it attaches
    // after a lost connection.
    let focused = false
    // What is typed before the session is asked for waits, and goes to it then.
    const typed: string[] = []
    // A session opened to run a command has it typed, and run, when it starts.
    // A view made again for its session does not type it a second time.
    if (session.command !== undefined && session.attach !== true) {
      typed.push(`${session.command}\n`)
    }

    terminal.onData((data) => (handle === null ? typed.push(data) : handle.write(data)))
    terminal.onResize(({ cols, rows }) => handle?.resize(cols, rows))
    // The size follows the page, when it can be seen.
    const observer = new ResizeObserver(() => {
      if (element.offsetParent !== null) fitter.fit()
    })
    observer.observe(element)
    // A terminal draws its own text, so it is told when the colours change.
    const unlistenTheme = onThemeChange(() => {
      terminal.options.theme = terminalColours()
    })

    // The terminal has a size once it is on the page: ask for the session then.
    const frame = requestAnimationFrame(() => {
      if (gone) return
      fitter.fit()
      handle = transport.openTerminal(
        {
          session: session.id,
          title: session.title,
          ...(session.attach === true ? { attach: true } : {}),
          ...(session.attachRun === true && session.executionId !== undefined
            ? { kind: 'Attach' as const, executionId: session.executionId }
            : { kind: session.kind }),
          ...(session.cwd === '' ? {} : { cwd: session.cwd }),
          ...(session.resume === undefined ? {} : { resume: session.resume }),
          ...(session.pipeline === undefined ? {} : { pipeline: session.pipeline }),
          ...(session.input === undefined ? {} : { input: session.input }),
          ...(session.runName === undefined ? {} : { runName: session.runName }),
          ...(session.selection === undefined ? {} : { selection: session.selection }),
          cols: terminal.cols,
          rows: terminal.rows,
        },
        {
          onStarted: (info) => {
            setDetached(null)
            // The folder its changes are read from.
            startSessionFolder(session.id, info.cwd)
            setFolder(info.cwd)
            setNote(info.note)
            if (!focused && focusIsFree(element)) terminal.focus()
            focused = true
            onClaimed()
          },
          onOutput: (data) => terminal.write(data),
          // The screen as it was drawn replaces what is shown: this one is attached to again.
          onSnapshot: (data) => {
            terminal.reset()
            terminal.write(data)
          },
          onRun,
          onExit: (code) => {
            terminal.write(endNotice(`[the program ended with code ${code}]`, 'dim'))
            handle = null
            setEnded(true)
            onEnded()
          },
          onDetached: (message) => setDetached(message),
          onError: (message) => {
            terminal.write(endNotice(message, 'error'))
            handle = null
            setEnded(true)
            onEnded(message)
          },
          onTranscript: (event: TerminalTranscript) => {
            // A harness started in this session works in a folder of its own, which is where its
            // changes are, so that is where they are looked for from now on.
            if (event.kind === 'source' && event.cwd !== '') {
              followHarnessFolder(session.id, event.cwd, event.id, event.harness)
              setFolder(event.cwd)
            }
            if (event.kind === 'source' && (event.effort ?? event.model) !== undefined) {
              const start = { effort: event.effort ?? null, model: event.model ?? null }
              setStarts((all) => ({ ...all, [event.id]: start }))
            }
            setFollowed((all) =>
              event.kind === 'source'
                ? all.some((f) => f.id === event.id)
                  ? all
                  : [...all, { id: event.id, harness: event.harness, cwd: event.cwd, lines: [] }]
                : all.map((f) => (f.id === event.id ? withTranscript(f, event) : f)),
            )
          },
        },
      )
      opened.current = handle
      handle.setActive(shown.current)
      for (const data of typed.splice(0)) handle.write(data)
    })

    return () => {
      gone = true
      cancelAnimationFrame(frame)
      observer.disconnect()
      stopTouchScrolling()
      unlistenTheme()
      handle?.detach()
      opened.current = null
      unregister()
      appLinks.dispose()
      terminal.dispose()
      term.current = null
      fit.current = null
      setSearch(null)
    }
    // A session is started once, with what it was opened with.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  // The conversations this session follows are shown in the Activity tab of the Changes sidebar.
  useEffect(() => setConversations(session.id, followed), [session.id, followed])
  useEffect(() => () => setConversations(session.id, []), [session.id])

  // A shell in which a harness was started has its conversation followed: a review goes to it.
  useEffect(() => {
    setHarness(session.id, HARNESS_KINDS.has(session.kind) || followed.length > 0)
  }, [session.id, session.kind, followed.length])

  // A terminal draws its own text, so it is told when the font, its size or the scale changes.
  useEffect(() => {
    const terminal = term.current
    if (terminal === null) return
    terminal.options.fontFamily = fontStack(terminalFont, BUILT_IN_MONO)
    terminal.options.fontSize = terminalPixels(terminalFontSize, fontScale)
    if (host.current?.offsetParent != null) fit.current?.fit()
  }, [terminalFont, terminalFontSize, fontScale])

  useEffect(() => opened.current?.setActive(visible), [visible])

  // The Activity tab asks for earlier lines of a conversation through the session's handle.
  useEffect(
    () => registerEarlier(session.id, (conversation) => opened.current?.loadEarlier(conversation)),
    [session.id],
  )

  useEffect(() => {
    if (visible) {
      fit.current?.fit()
      if (!ended) term.current?.focus()
    }
  }, [visible, ended])

  // The bar shows the conversation the session followed last.
  const latest = followed.at(-1)
  const resumable =
    ended && onResume !== undefined
      ? resumableConversation(session.kind, followed, session.resume)
      : null

  return (
    <div className="terminal-view" hidden={!visible}>
      {waitingFor !== null && (
        <p className="attention-banner" role="status">
          <strong>Waiting for you.</strong>
          {waitingFor !== '' && <span> {waitingFor}</span>}
        </p>
      )}
      <div className="terminal-body">
        <div
          ref={host}
          className="terminal-host"
          aria-label={`Terminal ${terminalName(session)}`}
        />
        {search !== null && (
          <TerminalSearch
            addon={search.addon}
            asked={search.asked}
            onClose={() => {
              search.addon.clearDecorations()
              setSearch(null)
              term.current?.focus()
            }}
          />
        )}
      </div>
      {bar && (
        <TerminalBar
          folder={folder}
          harness={HARNESS_KINDS.has(session.kind) ? (session.kind as FollowedHarness) : null}
          conversation={
            latest === undefined
              ? null
              : { ...latest, ...(starts[latest.id] ?? { effort: null, model: null }) }
          }
          visible={visible}
        />
      )}
      {note !== null && note !== '' && (
        <p className="terminal-note" role="status">
          {note}
        </p>
      )}
      {detached !== null && !ended && (
        <p className="terminal-ended" role="status">
          <span>This terminal could not reconnect: {detached}</span>
          <button className="link" onClick={() => opened.current?.reconnect()}>
            Reconnect
          </button>
        </p>
      )}
      {ended && (
        <p className="terminal-ended" role="status">
          <span>The session ended.</span>
          {resumable !== null && (
            <button className="link" onClick={() => onResume?.(resumable)}>
              Resume
            </button>
          )}
          <button className="link" onClick={onClose}>
            Close the tab
          </button>
        </p>
      )}
    </div>
  )
}

// A terminal is dark in either theme: the programs in it, Claude Code among them, choose their
// colours for a dark background. Only how dark follows the theme, from --terminal-bg in
// index.css, which xterm.js cannot read itself since it draws on a canvas.
export function terminalColours() {
  const background = getComputedStyle(document.documentElement)
    .getPropertyValue('--terminal-bg')
    .trim()
  return { background: background || '#18181b', foreground: '#e4e4e7', cursor: '#b0a6ff' }
}

// Whether a terminal that has just started may take the focus: not from a text box or a dialog,
// which the person opened while the session was starting and is typing in or answering.
export function focusIsFree(own: HTMLElement): boolean {
  const active = document.activeElement
  if (active === null || active === document.body || own.contains(active)) return true
  if (active.closest('[role="dialog"], [role="alertdialog"]') !== null) return false
  return !(
    active instanceof HTMLInputElement ||
    active instanceof HTMLTextAreaElement ||
    active instanceof HTMLSelectElement ||
    (active instanceof HTMLElement && active.isContentEditable)
  )
}
