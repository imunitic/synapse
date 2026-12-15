import { createElement } from 'react'
import { renderToStaticMarkup } from 'react-dom/server'
import { describe, expect, it } from 'vitest'
import { SignOut, SignOutButton } from './SignOut.tsx'

const button = (signingOut: boolean, failed: boolean) =>
  renderToStaticMarkup(createElement(SignOutButton, { signingOut, failed, onSignOut: () => {} }))

describe('sign-out controls', () => {
  it('show only with a gateway login', () => {
    expect(renderToStaticMarkup(createElement(SignOut, { login: null }))).toBe('')
    expect(renderToStaticMarkup(createElement(SignOut, { login: { userId: 'alice' } }))).toBe(
      '<div><button>Sign out</button></div>',
    )
  })

  it('are disabled while signing out', () => {
    expect(button(true, false)).toBe('<div><button disabled="">Sign out</button></div>')
  })

  it('stay usable after a failure, with the error said', () => {
    expect(button(false, true)).toBe(
      '<div><button>Sign out</button><span role="alert">Sign out failed. Please retry.</span></div>',
    )
  })
})
