import { describe, expect, it } from 'vitest'
import type { Memory } from './recent.ts'
import { rememberVersionsView, versionsView } from './versions-view.ts'

function memory(): Memory {
  const kept = new Map<string, string>()
  return {
    getItem: (key) => kept.get(key) ?? null,
    setItem: (key, value) => void kept.set(key, value),
  }
}

describe('how two versions were last shown', () => {
  it('is side by side until unified was chosen', () => {
    const m = memory()
    expect(versionsView(m)).toBe('side-by-side')
    rememberVersionsView('unified', m)
    expect(versionsView(m)).toBe('unified')
    rememberVersionsView('side-by-side', m)
    expect(versionsView(m)).toBe('side-by-side')
  })

  it('is side by side for something else that was kept', () => {
    const m = memory()
    m.setItem('synapse-desktop.versions-view', 'whatever')
    expect(versionsView(m)).toBe('side-by-side')
  })

  it('is side by side when the browser keeps nothing, or throws', () => {
    expect(versionsView(null)).toBe('side-by-side')
    expect(() => rememberVersionsView('unified', null)).not.toThrow()
    const broken: Memory = {
      getItem: () => {
        throw new Error('blocked')
      },
      setItem: () => {
        throw new Error('blocked')
      },
    }
    expect(versionsView(broken)).toBe('side-by-side')
    expect(() => rememberVersionsView('unified', broken)).not.toThrow()
  })
})
