import { describe, expect, it } from 'vitest'
import { opensTerminalSearch } from './terminal-search.ts'

const key = (held: Partial<Record<'metaKey' | 'ctrlKey' | 'shiftKey' | 'altKey', boolean>>) => ({
  key: 'f',
  metaKey: false,
  ctrlKey: false,
  shiftKey: false,
  altKey: false,
  ...held,
})

describe('opensTerminalSearch', () => {
  it('opens on Cmd+F on macOS only with no other key held', () => {
    expect(opensTerminalSearch(key({ metaKey: true }), 'MacIntel')).toBe(true)
    expect(opensTerminalSearch(key({}), 'MacIntel')).toBe(false)
    expect(opensTerminalSearch(key({ ctrlKey: true }), 'MacIntel')).toBe(false)
    expect(opensTerminalSearch(key({ metaKey: true, ctrlKey: true }), 'MacIntel')).toBe(false)
    expect(opensTerminalSearch(key({ metaKey: true, shiftKey: true }), 'MacIntel')).toBe(false)
    expect(opensTerminalSearch(key({ metaKey: true, altKey: true }), 'MacIntel')).toBe(false)
  })

  it('opens on Ctrl+Shift+F elsewhere, and leaves Ctrl+F to the program', () => {
    const held = { ctrlKey: true, shiftKey: true }
    expect(opensTerminalSearch({ ...key(held), key: 'F' }, 'Linux x86_64')).toBe(true)
    expect(opensTerminalSearch({ ...key(held), key: 'F' }, 'Win32')).toBe(true)
    expect(opensTerminalSearch(key({ ctrlKey: true }), 'Linux x86_64')).toBe(false)
    expect(opensTerminalSearch(key({ metaKey: true }), 'Win32')).toBe(false)
    expect(opensTerminalSearch(key({ ...held, altKey: true }), 'Win32')).toBe(false)
  })

  it('opens on no other letter', () => {
    expect(opensTerminalSearch({ ...key({ metaKey: true }), key: 'g' }, 'MacIntel')).toBe(false)
  })
})
