import { describe, expect, it } from 'vitest'
import { outsideUrl } from './web-links.ts'

describe('outsideUrl', () => {
  it('keeps web and mail addresses, whatever the letter case', () => {
    for (const url of [
      'http://example.com/a',
      'https://example.com/a?b=1#c',
      'HTTP://example.com',
      'HttpS://example.com',
      'mailto:a@example.com',
      'MAILTO:a@example.com',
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
