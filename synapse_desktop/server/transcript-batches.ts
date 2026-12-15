// The conversation lines a terminal session keeps and sends, held to sizes that fit the bus. The
// private gateway refuses a WebSocket message over 1 MiB (MAX_FRAME in gateway.ts) and ends the
// connection, so a conversation is sent in batches well under that, and what is kept for a client
// that attaches again is held to a total size as well as a number of lines.

// What one `transcript` message carries at most, measured as its lines are written in JSON.
export const TRANSCRIPT_BATCH_BYTES = 256 * 1024

// A line larger than this is neither sent nor kept: no message could carry it.
export const MAX_TRANSCRIPT_LINE_BYTES = 512 * 1024

// What of a conversation is kept to give a client that attaches again.
export const MAX_KEPT_TRANSCRIPT_LINES = 5000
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

// The last lines of one conversation, within MAX_KEPT_TRANSCRIPT_LINES and
// MAX_KEPT_TRANSCRIPT_BYTES. Lines too large to send are not kept.
export class TranscriptTail {
  private lines: string[] = []
  private sizes: number[] = []
  private total = 0
  private readonly maxLines: number
  private readonly maxBytes: number

  constructor(maxLines = MAX_KEPT_TRANSCRIPT_LINES, maxBytes = MAX_KEPT_TRANSCRIPT_BYTES) {
    this.maxLines = maxLines
    this.maxBytes = maxBytes
  }

  // Keeps the lines and returns those that can be sent, in the order given.
  add(lines: readonly string[]): string[] {
    const added: string[] = []
    for (const line of lines) {
      const size = lineBytes(line)
      if (size > MAX_TRANSCRIPT_LINE_BYTES) continue
      added.push(line)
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
    }
    return added
  }

  // What is kept, in batches that each fit one message.
  batches(budget = TRANSCRIPT_BATCH_BYTES): string[][] {
    return batchLines(this.lines, budget, this.sizes)
  }
}
