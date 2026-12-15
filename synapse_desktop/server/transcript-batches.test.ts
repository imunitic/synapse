import { describe, expect, it } from 'vitest'
import {
  batchLines,
  lineBytes,
  MAX_TRANSCRIPT_LINE_BYTES,
  TRANSCRIPT_BATCH_BYTES,
  TranscriptTail,
} from './transcript-batches.ts'

const sized = (kib: number, mark = 'x') => mark.repeat(kib * 1024)

describe('batchLines', () => {
  it('keeps small conversations in one batch', () => {
    expect(batchLines(['{"a":1}', '{"b":2}'])).toEqual([['{"a":1}', '{"b":2}']])
    expect(batchLines([])).toEqual([])
  })

  it('splits in order so that no batch passes the budget', () => {
    const lines = Array.from({ length: 10 }, (_, i) => `${i}${sized(100)}`)
    const batches = batchLines(lines)
    expect(batches.flat()).toEqual(lines)
    expect(batches.length).toBeGreaterThan(1)
    for (const batch of batches) {
      expect(batch.reduce((sum, line) => sum + lineBytes(line), 0)).toBeLessThanOrEqual(
        TRANSCRIPT_BATCH_BYTES,
      )
    }
  })

  it('sends a line over the budget alone and leaves out one too large for any message', () => {
    const large = sized(300)
    const tooLarge = sized(MAX_TRANSCRIPT_LINE_BYTES / 1024 + 1)
    expect(batchLines(['a', large, tooLarge, 'b'])).toEqual([['a'], [large], ['b']])
  })

  it('measures lines as they are escaped in JSON', () => {
    // Every quote doubles in a JSON string, so this line is over the budget once sent.
    const quoted = '"'.repeat(TRANSCRIPT_BATCH_BYTES / 2 + 10)
    expect(lineBytes(quoted)).toBeGreaterThan(TRANSCRIPT_BATCH_BYTES)
    expect(batchLines(['a', quoted])).toEqual([['a'], [quoted]])
  })
})

describe('TranscriptTail', () => {
  it('keeps the last lines within the line limit', () => {
    const tail = new TranscriptTail(3, Infinity)
    tail.add(['1', '2'])
    tail.add(['3', '4', '5'])
    expect(tail.batches().flat()).toEqual(['3', '4', '5'])
  })

  it('keeps the last lines within the size limit', () => {
    const tail = new TranscriptTail(Infinity, 3 * lineBytes(sized(100)))
    const lines = Array.from({ length: 5 }, (_, i) => sized(100, String(i)))
    tail.add(lines)
    expect(tail.batches().flat()).toEqual(lines.slice(2))
  })

  it('returns what can be sent and keeps nothing too large to send', () => {
    const tail = new TranscriptTail()
    const tooLarge = sized(MAX_TRANSCRIPT_LINE_BYTES / 1024 + 1)
    expect(tail.add(['a', tooLarge, 'b'])).toEqual(['a', 'b'])
    expect(tail.batches()).toEqual([['a', 'b']])
  })
})
