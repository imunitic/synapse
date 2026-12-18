import { createElement } from 'react'
import { renderToStaticMarkup } from 'react-dom/server'
import { describe, expect, it } from 'vitest'
import { ConnectionNotice, REPLACED_MESSAGE } from './SessionPrompt.tsx'
import type { ConnectionState } from '../transport/connection.ts'

const notice = (state: ConnectionState, onUseHere?: () => void) =>
  renderToStaticMarkup(createElement(ConnectionNotice, { state, onUseHere }))

describe('ConnectionNotice', () => {
  it('shows nothing while connected or once the login has ended', () => {
    expect(notice('connected')).toBe('')
    expect(notice('expired')).toBe('')
  })

  it('offers to use this tab when another one took the connection', () => {
    const html = notice('replaced', () => undefined)
    expect(html).toContain(REPLACED_MESSAGE)
    expect(html).toContain('data-state="replaced"')
    expect(html).toContain('>Use here</button>')
  })

  it('says why when the account has too many connections, without a button', () => {
    const html = notice('too-many', () => undefined)
    expect(html).toContain('too many tabs')
    expect(html).toContain('Reconnecting')
    expect(html).not.toContain('<button')
  })
})
