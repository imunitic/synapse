// The keys that switch tabs: Cmd on macOS and Ctrl elsewhere, with a digit to go to a tab and with
// Shift and a bracket to go to the one before or after. Pure, so the shell only has to listen.

// What of a key press the shortcuts read. `code` is the key's place on the keyboard, so a digit
// is the same key whatever the layout prints on it.
export interface ShortcutKey {
  code: string
  metaKey: boolean
  ctrlKey: boolean
  shiftKey: boolean
  altKey: boolean
}

function isMac(platform: string): boolean {
  return platform.startsWith('Mac')
}

// Whether the platform's own modifier is held, and only it besides Shift.
function modifierOnly(key: ShortcutKey, platform: string): boolean {
  if (key.altKey) return false
  return isMac(platform) ? key.metaKey && !key.ctrlKey : key.ctrlKey && !key.metaKey
}

// The tab a key press goes to, or null when it is no tab shortcut or names no tab. `tabIds` are
// the tabs in their order, Home first.
//
// - Cmd/Ctrl+0 goes to Home, the first tab.
// - Cmd/Ctrl+1 to 8 go to the first to eighth tab after Home.
// - Cmd/Ctrl+9 goes to the last tab, however many there are.
// - Cmd/Ctrl+Shift+[ and ] go to the tab before and after the active one, round from the ends.
export function tabShortcut(
  key: ShortcutKey,
  platform: string,
  tabIds: readonly string[],
  activeId: string | null,
): string | null {
  if (!modifierOnly(key, platform) || tabIds.length === 0) return null
  if (key.shiftKey) {
    const step = key.code === 'BracketLeft' ? -1 : key.code === 'BracketRight' ? 1 : 0
    if (step === 0) return null
    const at = activeId === null ? -1 : tabIds.indexOf(activeId)
    const from = at === -1 ? 0 : at
    return tabIds[(from + step + tabIds.length) % tabIds.length] ?? null
  }
  const digit = /^Digit([0-9])$/.exec(key.code)
  if (digit === null) return null
  const n = Number(digit[1])
  if (n === 9) return tabIds[tabIds.length - 1] ?? null
  return tabIds[n] ?? null
}

// The shortcut that goes to the tab at `index` of `count` tabs, Home being at 0, as the tooltip
// names it: `⌘3` on macOS, `Ctrl+3` elsewhere; the last tab past the eighth is `⌘9`. Null for a
// tab no digit reaches.
export function shortcutLabel(index: number, count: number, platform: string): string | null {
  const digit = index <= 8 ? index : index === count - 1 ? 9 : null
  if (digit === null) return null
  return isMac(platform) ? `⌘${digit}` : `Ctrl+${digit}`
}
