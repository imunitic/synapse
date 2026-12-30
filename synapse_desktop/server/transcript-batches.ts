// The conversation lines a terminal session keeps and sends, held to sizes that fit the bus. The
// private gateway refuses a WebSocket message over 1 MiB (MAX_FRAME in gateway.ts) and ends the
// connection, so a conversation is sent in batches well under that, and what is kept for a client
// that attaches again is held to a total size as well as a number of lines.

import { MAX_KEPT_TRANSCRIPT_LINES } from '../shared/constants.ts'

// What one `transcript` message carries at most, measured as its lines are written in JSON.
export const TRANSCRIPT_BATCH_BYTES = 256 * 1024

// A line larger than this is neither sent nor kept: no message could carry it.
export const MAX_TRANSCRIPT_LINE_BYTES = 512 * 1024

// What of a conversation is kept to give a client that attaches again.
export { MAX_KEPT_TRANSCRIPT_LINES }
export const MAX_KEPT_TRANSCRIPT_BYTES = 4 * 1024 * 1024

// The size of a line once it is a JSON string in a bus message.
export function lineBytes(line: string): number {
  return Buffer.byteLength(JSON.stringify(line))
}

// The lines in order, in batches of at most `budget` bytes. A line over the budget goes alone,
// and one over MAX_TRANSCRIPT_LINE_BYTES is left out.
export function batchLines(
  lines: readonly string[],
  budget = TRANSCRIPT_BATCH_BYTES,
  sizes: readonly number[] = lines.map(lineBytes),
): string[][] {
  const batches: string[][] = []
  let batch: string[] = []
  let used = 0
  lines.forEach((line, index) => {
    const size = sizes[index] ?? lineBytes(line)
    if (size > MAX_TRANSCRIPT_LINE_BYTES) return
    if (batch.length > 0 && used + size > budget) {
      batches.push(batch)
      batch = []
      used = 0
    }
    batch.push(line)
    used += size
  })
  if (batch.length > 0) batches.push(batch)
  return batches
}

// What one page of a conversation is: its lines, the number of the first, and what the host
// keeps of the conversation, from `first` up to but not including `next`.
export interface TranscriptPage {
  lines: string[]
  from: number
  first: number
  next: number
}

// Which page: the lines just before `before`, the lines from `after` on, or the most recent.
export interface PageQuery {
  before?: number
  after?: number
}

// The last lines of one conversation, within MAX_KEPT_TRANSCRIPT_LINES and
// MAX_KEPT_TRANSCRIPT_BYTES, each with a number: the first line kept is 0, each later one the
// next. Lines too large to send get no number and are not kept.
export class TranscriptTail {
  private lines: string[] = []
  private sizes: number[] = []
  private total = 0
  // The number of lines[0].
  private start = 0
  private readonly maxLines: number
  private readonly maxBytes: number

  constructor(maxLines = MAX_KEPT_TRANSCRIPT_LINES, maxBytes = MAX_KEPT_TRANSCRIPT_BYTES) {
    this.maxLines = maxLines
    this.maxBytes = maxBytes
  }

  // The number of the oldest line kept.
  get first(): number {
    return this.start
  }

  // The number the next line will get.
  get next(): number {
    return this.start + this.lines.length
  }

  // Keeps the lines and returns those it still holds afterwards, in the order given, with the
  // number of the first and the size of each. A burst larger than what is kept (a resumed
  // conversation read from its start) returns only its end: the rest is neither kept nor sent.
  add(lines: readonly string[]): { from: number; lines: string[]; sizes: number[] } {
    const from = this.next
    const added: string[] = []
    const addedSizes: number[] = []
    for (const line of lines) {
      const size = lineBytes(line)
      if (size > MAX_TRANSCRIPT_LINE_BYTES) continue
      added.push(line)
      addedSizes.push(size)
      this.lines.push(line)
      this.sizes.push(size)
      this.total += size
    }
    let drop = 0
    while (
      drop < this.lines.length &&
      (this.lines.length - drop > this.maxLines || this.total > this.maxBytes)
    ) {
      this.total -= this.sizes[drop] ?? 0
      drop += 1
    }
    if (drop > 0) {
      this.lines.splice(0, drop)
      this.sizes.splice(0, drop)
      this.start += drop
    }
    const gone = Math.max(0, this.start - from)
    return { from: from + gone, lines: added.slice(gone), sizes: addedSizes.slice(gone) }
  }

  // One page of at most `budget` bytes, and at least one line when there is one to give.
  page(query: PageQuery, budget = TRANSCRIPT_BATCH_BYTES): TranscriptPage {
    const clamp = (n: number) => Math.min(Math.max(n - this.start, 0), this.lines.length)
    let begin: number
    let end: number
    if (query.after !== undefined) {
      begin = clamp(query.after)
      end = begin
      let used = 0
      while (end < this.lines.length) {
        const size = this.sizes[end] ?? 0
        if (end > begin && used + size > budget) break
        used += size
        end += 1
      }
    } else {
      end = clamp(query.before ?? this.next)
      begin = end
      let used = 0
      while (begin > 0) {
        const size = this.sizes[begin - 1] ?? 0
        if (begin < end && used + size > budget) break
        used += size
        begin -= 1
      }
    }
    return {
      lines: this.lines.slice(begin, end),
      from: this.start + begin,
      first: this.first,
      next: this.next,
    }
  }
}
