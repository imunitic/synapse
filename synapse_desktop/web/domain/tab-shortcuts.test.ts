import { describe, expect, it } from 'vitest'
import { shortcutLabel, tabShortcut, type ShortcutKey } from './tab-shortcuts.ts'

const tabs = ['home', 't1', 't2', 't3']
const many = ['home', ...Array.from({ length: 11 }, (_, i) => `t${i + 1}`)]

function key(code: string, held: Partial<ShortcutKey> = {}): ShortcutKey {
  return { code, metaKey: false, ctrlKey: false, shiftKey: false, altKey: false, ...held }
}

const cmd = { metaKey: true }
const ctrl = { ctrlKey: true }

describe('tabShortcut', () => {
  it('goes to Home with 0 and to a tab after Home with its number', () => {
    expect(tabShortcut(key('Digit0', cmd), 'MacIntel', tabs, 't2')).toBe('home')
    expect(tabShortcut(key('Digit1', cmd), 'MacIntel', tabs, 'home')).toBe('t1')
    expect(tabShortcut(key('Digit3', cmd), 'MacIntel', tabs, 'home')).toBe('t3')
  })

  it('goes nowhere for a number past the tabs, and to the last tab with 9', () => {
    expect(tabShortcut(key('Digit5', cmd), 'MacIntel', tabs, 'home')).toBeNull()
    expect(tabShortcut(key('Digit9', cmd), 'MacIntel', tabs, 'home')).toBe('t3')
    expect(tabShortcut(key('Digit9', cmd), 'MacIntel', many, 'home')).toBe('t11')
    expect(tabShortcut(key('Digit8', cmd), 'MacIntel', many, 'home')).toBe('t8')
  })

  it('takes Cmd on macOS and Ctrl elsewhere, and nothing else held', () => {
    expect(tabShortcut(key('Digit1', ctrl), 'MacIntel', tabs, 'home')).toBeNull()
    expect(tabShortcut(key('Digit1', ctrl), 'Win32', tabs, 'home')).toBe('t1')
    expect(tabShortcut(key('Digit1', ctrl), 'Linux x86_64', tabs, 'home')).toBe('t1')
    expect(tabShortcut(key('Digit1', cmd), 'Win32', tabs, 'home')).toBeNull()
    expect(
      tabShortcut(key('Digit1', { ...cmd, altKey: true }), 'MacIntel', tabs, 'home'),
    ).toBeNull()
    expect(
      tabShortcut(key('Digit1', { ...cmd, ctrlKey: true }), 'MacIntel', tabs, 'home'),
    ).toBeNull()
    expect(tabShortcut(key('Digit1'), 'MacIntel', tabs, 'home')).toBeNull()
  })

  it('goes to the tab before and after with Shift and a bracket, round from the ends', () => {
    const shift = { ...cmd, shiftKey: true }
    expect(tabShortcut(key('BracketRight', shift), 'MacIntel', tabs, 't1')).toBe('t2')
    expect(tabShortcut(key('BracketLeft', shift), 'MacIntel', tabs, 't1')).toBe('home')
    expect(tabShortcut(key('BracketRight', shift), 'MacIntel', tabs, 't3')).toBe('home')
    expect(tabShortcut(key('BracketLeft', shift), 'MacIntel', tabs, 'home')).toBe('t3')
    expect(tabShortcut(key('BracketLeft', { ...ctrl, shiftKey: true }), 'Win32', tabs, 't2')).toBe(
      't1',
    )
  })

  it('leaves a bracket without Shift and a digit with Shift alone', () => {
    expect(tabShortcut(key('BracketRight', cmd), 'MacIntel', tabs, 't1')).toBeNull()
    expect(
      tabShortcut(key('Digit1', { ...cmd, shiftKey: true }), 'MacIntel', tabs, 'home'),
    ).toBeNull()
  })
})

describe('shortcutLabel', () => {
  it('names the digit of Home and the first eight tabs, in the platform form', () => {
    expect(shortcutLabel(0, 4, 'MacIntel')).toBe('⌘0')
    expect(shortcutLabel(3, 4, 'MacIntel')).toBe('⌘3')
    expect(shortcutLabel(3, 4, 'Win32')).toBe('Ctrl+3')
  })

  it('names 9 for the last of many tabs and nothing for those between', () => {
    expect(shortcutLabel(11, 12, 'MacIntel')).toBe('⌘9')
    expect(shortcutLabel(9, 12, 'MacIntel')).toBeNull()
  })
})
