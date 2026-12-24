// What on the map of the brain is under the pointer: an entry, a session or a note.

import { quadtree } from 'd3-quadtree'
import type { Spot } from './brain-layout.ts'

// How far beside a point the pointer still hits it, in units of the map.
const REACH = 4

// Answers the address of the point at a place of the map, null when none is there. Of several the
// one whose centre is nearest wins.
export function hitTester(points: readonly Spot[]): (x: number, y: number) => string | null {
  const tree = quadtree<Spot>(
    [...points],
    (point) => point.x,
    (point) => point.y,
  )
  const farthest = points.reduce((most, { r }) => Math.max(most, r), 0) + REACH
  return (x, y) => {
    let hit: string | null = null
    let nearest = Infinity
    // Not `find`, which gives the nearest centre even when only a larger point behind it is hit.
    tree.visit((node, x0, y0, x1, y1) => {
      if (node.length === undefined) {
        for (let leaf: typeof node | undefined = node; leaf !== undefined; leaf = leaf.next) {
          const { address, x: cx, y: cy, r } = leaf.data
          const distance = Math.hypot(cx - x, cy - y)
          if (distance > r + REACH || distance >= nearest) continue
          hit = address
          nearest = distance
        }
      }
      return x0 > x + farthest || x1 < x - farthest || y0 > y + farthest || y1 < y - farthest
    })
    return hit
  }
}
