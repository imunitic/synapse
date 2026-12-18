import { describe, expect, it } from 'vitest'
import { glideDistances, wheelAction } from './terminal-touch.ts'

describe('glideDistances', () => {
  it('slows down frame by frame in the direction of the swipe', () => {
    const distances = glideDistances(2)
    expect(distances[0]).toBeCloseTo(32)
    expect(distances.length).toBeGreaterThan(10)
    distances.slice(1).forEach((distance, i) => {
      expect(distance).toBeGreaterThan(0)
      expect(distance).toBeLessThan(distances[i] ?? Infinity)
    })
  })

  it('glides towards older lines after a swipe down', () => {
    expect(glideDistances(-2).every((distance) => distance < 0)).toBe(true)
  })

  it('does not glide after a finger that stood still', () => {
    expect(glideDistances(0)).toEqual([])
    expect(glideDistances(0.01)).toEqual([])
  })

  it('ends even after the fastest swipe', () => {
    expect(glideDistances(1_000_000).length).toBeLessThanOrEqual(240)
  })
})

describe('wheelAction', () => {
  const noMouse = { mouseTrackingMode: 'none', applicationCursorKeysMode: false } as const
  const at = { col: 12, row: 5 }

  it('scrolls the history in the normal screen', () => {
    expect(wheelAction(-3, 'normal', noMouse, at)).toEqual({ kind: 'scroll', lines: -3 })
  })

  it('does nothing for no whole line', () => {
    expect(wheelAction(0, 'alternate', noMouse, at)).toEqual({ kind: 'nothing' })
  })

  it('sends a program that asked for the mouse the wheel, once a line, where the finger is', () => {
    const mouse = { mouseTrackingMode: 'any', applicationCursorKeysMode: false } as const
    expect(wheelAction(-2, 'alternate', mouse, at)).toEqual({
      kind: 'send',
      data: '\x1b[<64;12;5M\x1b[<64;12;5M',
    })
    expect(wheelAction(1, 'alternate', mouse, at)).toEqual({ kind: 'send', data: '\x1b[<65;12;5M' })
  })

  it('sends any other full-screen program the arrow keys, in its cursor key mode', () => {
    expect(wheelAction(-1, 'alternate', noMouse, at)).toEqual({ kind: 'send', data: '\x1b[A' })
    const application = { mouseTrackingMode: 'none', applicationCursorKeysMode: true } as const
    expect(wheelAction(2, 'alternate', application, at)).toEqual({
      kind: 'send',
      data: '\x1bOB\x1bOB',
    })
  })
})
