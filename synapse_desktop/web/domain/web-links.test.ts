import { describe, expect, it } from 'vitest'
import { appLinksIn, opensTerminalLink, outsideUrl } from './web-links.ts'

describe('outsideUrl', () => {
  it('keeps web addresses, whatever the letter case', () => {
    for (const url of [
      'http://example.com/a',
      'https://example.com/a?b=1#c',
      'HTTP://example.com',
      'HttpS://example.com',
    ]) {
      expect(outsideUrl(url)).toBe(url)
    }
  })

  it('answers an empty string for every other address', () => {
    for (const url of [
      '',
      'docs/page.md',
      './page',
      '/page',
      '//example.com',
      '#section',
      '?q=1',
      'wikilink:Talk',
      'javascript:alert(1)',
      'data:text/html,x',
      'file:///etc/hosts',
      'ftp://example.com',
      'mailto:a@example.com',
      'MAILTO:a@example.com',
      'httpx://example.com',
      ' https://example.com',
      // Without `//` the browser can resolve these against the app's own address.
      'http:',
      'https:',
      'http:docs/page.md',
      'HTTPS:docs/page.md',
      'http:/page',
      'https:/page',
      'http:#top',
      'https:?q=1',
    ]) {
      expect(outsideUrl(url)).toBe('')
    }
  })
})

describe('opensTerminalLink', () => {
  const click = (held: { button?: number; metaKey?: boolean; ctrlKey?: boolean } = {}) => ({
    button: 0,
    metaKey: false,
    ctrlKey: false,
    ...held,
  })

  it('opens with Cmd and the main button on macOS', () => {
    for (const platform of ['MacIntel', 'MacPPC']) {
      expect(opensTerminalLink(click({ metaKey: true }), platform)).toBe(true)
    }
  })

  it('opens with Ctrl and the main button elsewhere', () => {
    for (const platform of ['Win32', 'Linux x86_64', '']) {
      expect(opensTerminalLink(click({ ctrlKey: true }), platform)).toBe(true)
    }
  })

  it('opens nothing without a modifier', () => {
    for (const platform of ['MacIntel', 'Win32', 'Linux x86_64']) {
      expect(opensTerminalLink(click(), platform)).toBe(false)
    }
  })

  it("opens nothing with the other platform's modifier", () => {
    expect(opensTerminalLink(click({ ctrlKey: true }), 'MacIntel')).toBe(false)
    expect(opensTerminalLink(click({ metaKey: true }), 'Win32')).toBe(false)
    expect(opensTerminalLink(click({ metaKey: true }), 'Linux x86_64')).toBe(false)
  })

  it('opens nothing with another button', () => {
    for (const button of [1, 2]) {
      expect(opensTerminalLink(click({ button, metaKey: true }), 'MacIntel')).toBe(false)
      expect(opensTerminalLink(click({ button, ctrlKey: true }), 'Win32')).toBe(false)
    }
  })
})

describe('appLinksIn', () => {
  const links = (line: string) => appLinksIn(line).map(({ link }) => link)

  it('finds a link with where it starts and ends', () => {
    expect(appLinksIn('see synapse-180, synapse://note/synapse-180 now')).toEqual([
      { start: 17, end: 43, link: 'synapse://note/synapse-180' },
    ])
  })

  it('leaves out the punctuation of the sentence after a link', () => {
    expect(links('Open synapse://note/p-1.')).toEqual(['synapse://note/p-1'])
    expect(links('(see synapse://report/Vault_Health)')).toEqual(['synapse://report/Vault_Health'])
    expect(links('"synapse://view/Ready_Without_Task", then')).toEqual([
      'synapse://view/Ready_Without_Task',
    ])
  })

  it('keeps a bracket that the link itself opened', () => {
    expect(links('synapse://note/CORE%20(CORE-1).')).toEqual(['synapse://note/CORE%20(CORE-1)'])
  })

  it('finds every link of a line, and nothing that only starts like one', () => {
    expect(links('synapse://note/a and synapse://schema/vault-task-note/v1')).toEqual([
      'synapse://note/a',
      'synapse://schema/vault-task-note/v1',
    ])
    expect(links('synapse:// and https://example.com')).toEqual([])
  })
})
