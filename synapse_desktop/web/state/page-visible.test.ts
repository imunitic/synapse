import { createElement } from 'react'
import { renderToStaticMarkup } from 'react-dom/server'
import { describe, expect, it } from 'vitest'
import { PageVisibleProvider, usePageVisible } from './page-visible.tsx'

function Probe() {
  return String(usePageVisible())
}

function within(visible: boolean): string {
  return renderToStaticMarkup(
    createElement(PageVisibleProvider, { visible, children: createElement(Probe) }),
  )
}

describe('usePageVisible', () => {
  it('is true with no provider', () => {
    expect(renderToStaticMarkup(createElement(Probe))).toBe('true')
  })

  it('follows the provider', () => {
    expect(within(false)).toBe('false')
    expect(within(true)).toBe('true')
  })
})
