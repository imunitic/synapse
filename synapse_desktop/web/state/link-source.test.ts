import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { fragmentLink, LinkSource } from './link-source.ts'

// A transport without watchLinks, so that no test opens a WebSocket to the host: its reconnect
// timer would outlive the test and find the stubbed window.
vi.mock('../transport/index.ts', () => ({ transport: {} }))

// Past the microtasks that are waiting.
const settled = () => new Promise((resolve) => setTimeout(resolve))

describe('LinkSource', () => {
  it('delivers a link that arrives before a handler, once', async () => {
    const source = new LinkSource()
    source.arrive('synapse://note/a')
    await settled()
    const first = vi.fn()
    source.subscribe(first)
    await settled()
    expect(first.mock.calls).toEqual([['synapse://note/a']])

    const second = vi.fn()
    source.subscribe(second)
    await settled()
    expect(first).toHaveBeenCalledTimes(1)
    expect(second).not.toHaveBeenCalled()
  })

  it('delivers each link that arrives while there is a handler', async () => {
    const source = new LinkSource()
    const handler = vi.fn()
    source.subscribe(handler)
    source.arrive('synapse://note/a')
    await settled()
    source.arrive('synapse://note/a')
    await settled()
    expect(handler.mock.calls).toEqual([['synapse://note/a'], ['synapse://note/a']])
  })

  it('delivers only the newer of two links that wait', async () => {
    const source = new LinkSource()
    source.arrive('synapse://note/a')
    source.arrive('synapse://note/b')
    const handler = vi.fn()
    source.subscribe(handler)
    await settled()
    expect(handler.mock.calls).toEqual([['synapse://note/b']])
  })

  it('gives the link to a handler that replaces another at once', async () => {
    const source = new LinkSource()
    source.arrive('synapse://note/a')
    const first = vi.fn()
    const second = vi.fn()
    const leave = source.subscribe(first)
    leave()
    source.subscribe(second)
    await settled()
    expect(first).not.toHaveBeenCalled()
    expect(second.mock.calls).toEqual([['synapse://note/a']])
  })

  it('gives nothing to a handler that left, and keeps the link for the next', async () => {
    const source = new LinkSource()
    const left = vi.fn()
    source.subscribe(left)()
    source.arrive('synapse://note/a')
    await settled()
    expect(left).not.toHaveBeenCalled()

    const next = vi.fn()
    source.subscribe(next)
    await settled()
    expect(next.mock.calls).toEqual([['synapse://note/a']])
  })

  it('keeps a handler when the one before it leaves later', async () => {
    const source = new LinkSource()
    const leave = source.subscribe(vi.fn())
    const handler = vi.fn()
    source.subscribe(handler)
    leave()
    source.arrive('synapse://note/a')
    await settled()
    expect(handler).toHaveBeenCalledTimes(1)
  })
})

describe('fragmentLink', () => {
  it('gives the link of the fragment as it is', () => {
    expect(fragmentLink('#open=synapse://note/synapse-001')).toBe('synapse://note/synapse-001')
    expect(fragmentLink('#open=synapse://note/a%20b%2Fc.md')).toBe('synapse://note/a%20b%2Fc.md')
  })

  it('gives null for another fragment and for none', () => {
    expect(fragmentLink('#top')).toBeNull()
    expect(fragmentLink('')).toBeNull()
  })
})

describe('onAppLink in a browser', () => {
  const page = { hash: '', pathname: '/', search: '?a=1' }
  const replaceState = vi.fn(() => {
    page.hash = ''
  })
  let hashChanged: () => void

  // The page's source lives as long as the module, so each test loads it anew.
  async function loadOnAppLink() {
    vi.resetModules()
    return (await import('./link-source.ts')).onAppLink
  }

  beforeEach(() => {
    replaceState.mockClear()
    const target = new EventTarget()
    hashChanged = () => target.dispatchEvent(new Event('hashchange'))
    vi.stubGlobal('window', target)
    vi.stubGlobal('location', page)
    vi.stubGlobal('history', { replaceState })
  })

  afterEach(() => vi.unstubAllGlobals())

  it('takes the link the page was opened with, and clears the fragment', async () => {
    page.hash = '#open=synapse://note/a'
    const onAppLink = await loadOnAppLink()
    const handler = vi.fn()
    onAppLink(handler)
    await settled()
    expect(handler.mock.calls).toEqual([['synapse://note/a']])
    expect(replaceState.mock.calls).toEqual([[null, '', '/?a=1']])
  })

  it('takes a link set later once, also after a second subscription', async () => {
    const onAppLink = await loadOnAppLink()
    onAppLink(vi.fn())()
    const handler = vi.fn()
    onAppLink(handler)
    page.hash = '#open=synapse://note/b'
    hashChanged()
    await settled()
    expect(handler.mock.calls).toEqual([['synapse://note/b']])
  })

  it('leaves another fragment alone', async () => {
    page.hash = '#top'
    const onAppLink = await loadOnAppLink()
    const handler = vi.fn()
    onAppLink(handler)
    await settled()
    expect(handler).not.toHaveBeenCalled()
    expect(replaceState).not.toHaveBeenCalled()
  })
})

describe('onAppLink in the desktop app', () => {
  afterEach(() => vi.unstubAllGlobals())

  it('listens once, takes the links of the app, and reads no fragment', async () => {
    let send: (message: unknown) => void = () => undefined
    const invoke = vi.fn(() => Promise.resolve())
    const transformCallback = vi.fn((callback: (message: unknown) => void) => {
      send = callback
      return 1
    })
    vi.stubGlobal('window', { __TAURI_INTERNALS__: { invoke, transformCallback } })
    vi.stubGlobal('location', { hash: '#open=synapse://note/a', pathname: '/', search: '' })
    vi.resetModules()
    const { onAppLink } = await import('./link-source.ts')

    onAppLink(vi.fn())()
    const handler = vi.fn()
    onAppLink(handler)
    expect(invoke).toHaveBeenCalledTimes(1)
    expect(invoke).toHaveBeenCalledWith(
      'links_listen',
      { onLink: expect.anything() as unknown },
      undefined,
    )

    send({ index: 0, message: 'synapse://note/b' })
    await settled()
    expect(handler.mock.calls).toEqual([['synapse://note/b']])
  })
})
