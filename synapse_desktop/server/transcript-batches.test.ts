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
  const all = (tail: TranscriptTail) => tail.page({ after: 0 }, Infinity).lines

  it('numbers lines from 0 and keeps the last within the line limit', () => {
    const tail = new TranscriptTail(3, Infinity)
    expect(tail.add(['1', '2'])).toMatchObject({ from: 0, lines: ['1', '2'] })
    // Only what is still kept afterwards is given back to send.
    expect(tail.add(['3', '4', '5'])).toMatchObject({ from: 2, lines: ['3', '4', '5'] })
    expect(all(tail)).toEqual(['3', '4', '5'])
    expect([tail.first, tail.next]).toEqual([2, 5])
    expect(tail.add(['6', '7', '8', '9'])).toEqual({
      from: 6,
      lines: ['7', '8', '9'],
      sizes: [3, 3, 3],
    })
  })

  it('keeps the last lines within the size limit', () => {
    const tail = new TranscriptTail(Infinity, 3 * lineBytes(sized(100)))
    const lines = Array.from({ length: 5 }, (_, i) => sized(100, String(i)))
    expect(tail.add(lines)).toMatchObject({ from: 2, lines: lines.slice(2) })
    expect(all(tail)).toEqual(lines.slice(2))
    expect(tail.first).toBe(2)
  })

  it('gives no number to a line too large to send and keeps it not', () => {
    const tail = new TranscriptTail()
    const tooLarge = sized(MAX_TRANSCRIPT_LINE_BYTES / 1024 + 1)
    expect(tail.add(['a', tooLarge, 'b'])).toMatchObject({ from: 0, lines: ['a', 'b'] })
    expect(tail.next).toBe(2)
  })

  describe('pages', () => {
    const tail = new TranscriptTail()
    // Ten lines of about 100 KiB: two fit in one page of 256 KiB.
    const lines = Array.from({ length: 10 }, (_, i) => `${i}${sized(100)}`)
    tail.add(lines)

    it('gives the most recent lines first', () => {
      expect(tail.page({})).toEqual({ lines: lines.slice(8), from: 8, first: 0, next: 10 })
    })

    it('gives the lines before a number, down to the first', () => {
      expect(tail.page({ before: 8 })).toMatchObject({ lines: lines.slice(6, 8), from: 6 })
      expect(tail.page({ before: 1 })).toMatchObject({ lines: lines.slice(0, 1), from: 0 })
      expect(tail.page({ before: 0 })).toMatchObject({ lines: [], from: 0 })
    })

    it('gives the lines from a number on, and none past the last', () => {
      expect(tail.page({ after: 3 })).toMatchObject({ lines: lines.slice(3, 5), from: 3 })
      expect(tail.page({ after: 10 })).toMatchObject({ lines: [], from: 10 })
    })

    it('starts at the first kept line when asked from one no longer kept', () => {
      const small = new TranscriptTail(2, Infinity)
      small.add(['a', 'b', 'c'])
      expect(small.page({ after: 0 })).toEqual({ lines: ['b', 'c'], from: 1, first: 1, next: 3 })
    })

    it('gives one line larger than the page alone', () => {
      const big = new TranscriptTail()
      const large = sized(300)
      big.add(['a', large])
      expect(big.page({})).toMatchObject({ lines: [large], from: 1 })
      expect(big.page({ after: 1 })).toMatchObject({ lines: [large], from: 1 })
    })
  })
})
