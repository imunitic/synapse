import { describe, expect, it } from 'vitest'
import type { BrainEntry } from './brain.ts'
import { hitTester } from './brain-hit.ts'
import type { MapPoint } from './brain-layout.ts'

const point = (address: string, x: number, y: number, r = 5): MapPoint => ({
  address,
  entry: { id: address } as BrainEntry,
  region: 'everywhere',
  x,
  y,
  r,
})

describe('hitTester', () => {
  it('hits a point in its centre, on its edge and just beside it', () => {
    const hit = hitTester([point('f-1', 100, 100), point('f-2', 300, 200)])
    expect(hit(100, 100)).toBe('f-1')
    expect(hit(305, 200)).toBe('f-2')
    expect(hit(100, 109)).toBe('f-1')
  })

  it('hits nothing beside all points', () => {
    const hit = hitTester([point('f-1', 100, 100), point('f-2', 300, 200)])
    expect(hit(100, 109.1)).toBeNull()
    expect(hit(200, 150)).toBeNull()
  })

  it('takes the nearest of two that are both hit', () => {
    const hit = hitTester([point('f-1', 100, 100), point('f-2', 112, 100)])
    expect(hit(105, 100)).toBe('f-1')
    expect(hit(107, 100)).toBe('f-2')
  })

  it('takes a large point that is hit before a nearer small one that is not', () => {
    const hit = hitTester([point('small', 100, 100, 1), point('large', 114, 100, 8)])
    expect(hit(106, 100)).toBe('large')
  })

  it('finds each of two points at the same place or of many', () => {
    const same = hitTester([point('f-1', 50, 50, 2), point('f-2', 50, 50, 8)])
    expect(same(60, 50)).toBe('f-2')
    const many = Array.from({ length: 400 }, (_, i) =>
      point(`f-${i}`, 20 * (i % 20), 20 * Math.floor(i / 20)),
    )
    const hit = hitTester(many)
    expect(many.every(({ address, x, y }) => hit(x + 3, y - 3) === address)).toBe(true)
  })

  it('hits nothing when there are no points', () => {
    expect(hitTester([])(100, 100)).toBeNull()
  })
})
