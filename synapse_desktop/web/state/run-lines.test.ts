import { describe, expect, it, vi } from 'vitest'
import type { AppPaths } from '../../shared/transport.ts'
import { fakeTransport } from '../domain/fake-transport.ts'

const fake = vi.hoisted(() => ({ current: null as ReturnType<typeof fakeTransport> | null }))
const listeners = vi.hoisted(() => ({ count: 0 }))

vi.mock('../transport/index.ts', async () => {
  const { fakeTransport: make } = await import('../domain/fake-transport.ts')
  const made = make({ files: {}, paths: {} as AppPaths })
  fake.current = made
  return {
    transport: {
      ...made,
      watchNoteRun: (run: string, onLine: (line: string) => void) => {
        listeners.count += 1
        const unwatch = made.watchNoteRun(run, onLine)
        return () => {
          listeners.count -= 1
          unwatch()
        }
      },
    },
  }
})

const { followRun } = await import('./run-lines.ts')

describe('followRun', () => {
  it('hands over every line so far, in order, after each line', () => {
    const seen: (readonly string[])[] = []
    const stop = followRun('r1', (lines) => seen.push(lines))
    fake.current?.emitRunLine('r1', 'a')
    fake.current?.emitRunLine('r1', 'b')
    expect(seen).toEqual([['a'], ['a', 'b']])
    stop()
  })

  it('follows only its own run', () => {
    const seen: (readonly string[])[] = []
    const stop = followRun('r2', (lines) => seen.push(lines))
    fake.current?.emitRunLine('other', 'x')
    expect(seen).toEqual([])
    stop()
  })

  it('receives nothing after the unsubscribe and leaves no listener', () => {
    const before = listeners.count
    const seen: (readonly string[])[] = []
    const stop = followRun('r3', (lines) => seen.push(lines))
    expect(listeners.count).toBe(before + 1)
    fake.current?.emitRunLine('r3', 'a')
    stop()
    fake.current?.emitRunLine('r3', 'b')
    expect(seen).toEqual([['a']])
    expect(listeners.count).toBe(before)
  })
})
