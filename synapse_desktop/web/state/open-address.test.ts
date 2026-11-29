import { openUrl } from '@tauri-apps/plugin-opener'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { openWebAddress } from './open-address.ts'

vi.mock('@tauri-apps/plugin-opener', () => ({ openUrl: vi.fn() }))

const windowOpen = vi.fn()

// A window as `inTauri` sees it: the desktop app's has Tauri's internals.
function stubWindow(desktop: boolean): void {
  vi.stubGlobal('window', {
    open: windowOpen,
    ...(desktop ? { __TAURI_INTERNALS__: {} } : {}),
  })
}

const WEB = ['http://example.com/a', 'https://example.com/a?b=1#c']

const REFUSED = [
  'mailto:a@example.com',
  'file:///etc/hosts',
  'javascript:alert(1)',
  'docs/page.md',
  '#top',
  '',
]

beforeEach(() => {
  vi.mocked(openUrl).mockReset().mockResolvedValue(undefined)
  windowOpen.mockReset()
})

afterEach(() => {
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

describe('openWebAddress in the desktop app', () => {
  beforeEach(() => stubWindow(true))

  it('opens an http and an https address through the plugin', () => {
    for (const url of WEB) openWebAddress(url)
    expect(vi.mocked(openUrl).mock.calls).toEqual(WEB.map((url) => [url]))
    expect(windowOpen).not.toHaveBeenCalled()
  })

  it('gives the plugin the scheme in lower case, and the rest as written', () => {
    openWebAddress('HTTP://Example.com/A')
    openWebAddress('HttpS://Example.com/B')
    expect(vi.mocked(openUrl).mock.calls).toEqual([
      ['http://Example.com/A'],
      ['https://Example.com/B'],
    ])
  })

  it('logs a rejected open and does not throw it', async () => {
    const logged = vi.spyOn(console, 'error').mockImplementation(() => {})
    const refusal = new Error('not allowed')
    vi.mocked(openUrl).mockRejectedValue(refusal)
    expect(() => openWebAddress('https://example.com')).not.toThrow()
    await vi.waitFor(() => expect(logged).toHaveBeenCalledWith(refusal))
  })
})

describe('openWebAddress in a browser', () => {
  beforeEach(() => stubWindow(false))

  it('opens an http and an https address in a new window with no tie to the app', () => {
    for (const url of WEB) openWebAddress(url)
    expect(windowOpen.mock.calls).toEqual(WEB.map((url) => [url, '_blank', 'noopener,noreferrer']))
    expect(openUrl).not.toHaveBeenCalled()
  })
})

describe.each([
  ['the desktop app', true],
  ['a browser', false],
])('openWebAddress of another address in %s', (_, desktop) => {
  it('opens nothing', () => {
    stubWindow(desktop)
    for (const url of REFUSED) openWebAddress(url)
    expect(openUrl).not.toHaveBeenCalled()
    expect(windowOpen).not.toHaveBeenCalled()
  })
})
