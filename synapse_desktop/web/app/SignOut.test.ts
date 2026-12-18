import { createElement, type ReactElement } from 'react'
import { renderToStaticMarkup } from 'react-dom/server'
import { describe, expect, it } from 'vitest'
import {
  AccountButton,
  AccountMenu,
  AccountSettings,
  GatewayLoginProvider,
  SignOutButton,
} from './SignOut.tsx'
import type { GatewayLogin } from './sign-out.ts'

const within = (login: GatewayLogin | null, child: ReactElement) =>
  renderToStaticMarkup(createElement(GatewayLoginProvider, { login, children: child }))

const button = (signingOut: boolean, failed: boolean) =>
  renderToStaticMarkup(createElement(SignOutButton, { signingOut, failed, onSignOut: () => {} }))

describe('account controls', () => {
  it('show nothing without a gateway login, as in the desktop app', () => {
    expect(within(null, createElement(AccountButton))).toBe('')
    expect(within(null, createElement(AccountSettings))).toBe('')
  })

  it('put an account button, closed, at the foot of the rail', () => {
    const html = within({ userId: 'alice' }, createElement(AccountButton))
    expect(html).toContain('class="rail-account"')
    expect(html).toContain('aria-label="Account"')
    expect(html).toContain('title="Account: alice"')
    expect(html).toContain('aria-expanded="false"')
    expect(html).not.toContain('Sign out')
  })

  it('say who is signed in, with a sign-out button, in the menu and in Settings', () => {
    const menu = renderToStaticMarkup(
      createElement(AccountMenu, { login: { userId: 'alice' }, onClose: () => {} }),
    )
    const settings = within({ userId: 'alice' }, createElement(AccountSettings))
    for (const html of [menu, settings]) {
      expect(html).toContain('Signed in as <strong>alice</strong>')
      expect(html).toContain('<button class="secondary">Sign out</button>')
    }
    expect(menu).toContain('role="dialog" aria-label="Account"')
    expect(settings).toContain('<h3 class="account-heading">Account</h3>')
  })

  it('say only "Signed in" when the gateway gives no user name', () => {
    expect(within({ userId: null }, createElement(AccountSettings))).toContain(
      '<p class="account-who">Signed in</p>',
    )
  })

  it('disable the button while signing out', () => {
    expect(button(true, false)).toBe(
      '<div class="sign-out"><button class="secondary" disabled="">Sign out</button></div>',
    )
  })

  it('keep the button usable after a failure, with the error said', () => {
    expect(button(false, true)).toBe(
      '<div class="sign-out"><button class="secondary">Sign out</button><span role="alert">Sign out failed. Please retry.</span></div>',
    )
  })
})
