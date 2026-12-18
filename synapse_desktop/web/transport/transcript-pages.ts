// Which lines of each followed conversation of a terminal the page has, and which page it asks
// the host for, with a host that pages them (`capabilities.transcriptPages`). The page holds one
// unbroken run of each conversation's numbered lines, from `first` up to but not including
// `next`. On attach it asks for the most recent page of a conversation it has none of, and for
// what follows `next` of one it has; lines that come live are added when they follow on, and a
// gap is asked for. The host answers pages in the order they were asked.

import { MAX_KEPT_TRANSCRIPT_LINES } from '../../shared/constants.ts'
import type { TerminalTranscript } from '../../shared/transport.ts'

export interface PageQuery {
  before?: number
  after?: number
}

export interface PageAnswer {
  id: string
  lines: string[]
  from: number
  first: number
  next: number
}

interface Held {
  first: number
  next: number
}

export class ConversationPages {
  // What is held of each conversation; null while its most recent page is awaited.
  private readonly held = new Map<string, Held | null>()
  // What was asked and not yet answered, in order.
  private readonly asked = new Map<string, PageQuery[]>()
  private readonly ask: (id: string, query: PageQuery) => void
  private readonly emit: (event: TerminalTranscript) => void

  constructor(
    ask: (id: string, query: PageQuery) => void,
    emit: (event: TerminalTranscript) => void,
  ) {
    this.ask = ask
    this.emit = emit
  }

  // The host named a conversation and what it keeps of it: on attach, or when it is found.
  source(id: string, first: number, next: number): void {
    const held = this.held.get(id)
    if (held === undefined || held === null) {
      if (!this.awaiting(id, (q) => q.after === undefined && q.before === undefined)) {
        this.latest(id)
      }
      return
    }
    // What the page has is no longer all kept, or the host numbers anew: start again from the end.
    if (held.next < first || held.next > next) {
      this.latest(id)
      return
    }
    if (held.next < next) this.forward(id, held)
  }

  // Lines that came as the conversation grew, the first numbered `from`.
  live(id: string, from: number, lines: string[]): void {
    const held = this.held.get(id)
    // The page that is awaited is made after these were kept, so it has them.
    if (held === undefined || held === null || this.forwarding(id)) return
    const end = from + lines.length
    if (end <= held.next) return
    if (from > held.next) {
      this.forward(id, held)
      return
    }
    this.add(id, held, from, lines)
  }

  answer(page: PageAnswer): void {
    const query = this.asked.get(page.id)?.shift() ?? {}
    const held = this.held.get(page.id)
    if (query.after !== undefined) {
      if (held === undefined || held === null) return
      // The host no longer keeps where the page left off.
      if (page.from > held.next) {
        this.latest(page.id)
        return
      }
      this.add(page.id, held, page.from, page.lines)
      if (held.next < page.next) this.forward(page.id, held)
      return
    }
    if (query.before !== undefined) {
      if (held === undefined || held === null) return
      const older = page.lines.slice(0, Math.max(0, held.first - page.from))
      if (older.length > 0) held.first = page.from
      // Lines the host has dropped since are no longer there to load.
      const earlier = held.first > page.first && page.lines.length > 0
      this.emit({ kind: 'page', id: page.id, lines: older, place: 'before', earlier })
      return
    }
    const next = page.from + page.lines.length
    this.held.set(page.id, { first: page.from, next })
    this.emit({
      kind: 'page',
      id: page.id,
      lines: page.lines,
      place: 'replace',
      earlier: page.from > page.first,
    })
  }

  // A new connection: what was asked on the last one is never answered, and the attach that
  // follows names each conversation again.
  reconnected(): void {
    this.asked.clear()
    for (const [id, held] of [...this.held]) if (held === null) this.held.delete(id)
  }

  // Asks for the page before what is held, once at a time.
  earlier(id: string): void {
    const held = this.held.get(id)
    if (held === undefined || held === null) return
    if (held.first === 0 || this.awaiting(id, (q) => q.before !== undefined)) return
    this.request(id, { before: held.first })
  }

  private add(id: string, held: Held, from: number, lines: string[]): void {
    const fresh = lines.slice(Math.max(0, held.next - from))
    if (fresh.length === 0) return
    held.next = from + lines.length
    // The page holds no more than the host keeps: older lines could not be loaded again.
    held.first = Math.max(held.first, held.next - MAX_KEPT_TRANSCRIPT_LINES)
    this.emit({ kind: 'lines', id, lines: fresh })
  }

  private latest(id: string): void {
    this.held.set(id, null)
    this.request(id, {})
  }

  private forward(id: string, held: Held): void {
    if (!this.forwarding(id)) this.request(id, { after: held.next })
  }

  private forwarding(id: string): boolean {
    return this.awaiting(id, (q) => q.after !== undefined)
  }

  private awaiting(id: string, match: (query: PageQuery) => boolean): boolean {
    return (this.asked.get(id) ?? []).some(match)
  }

  private request(id: string, query: PageQuery): void {
    const asked = this.asked.get(id) ?? []
    asked.push(query)
    this.asked.set(id, asked)
    this.ask(id, query)
  }
}
