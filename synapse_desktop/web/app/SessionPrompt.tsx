// What a private session shows about its login and connection: a notice
// while the host or the gateway is unavailable, and a sign-in dialog once the
// login has ended. Signing in again reconnects in place, keeping the view and
// unsent text; when another account signs in, stored state is cleared and the
// page reloads so that nothing of the previous user remains.
import { useEffect, useRef, useState, type FormEvent, type KeyboardEvent } from 'react'
import type { ConnectionState } from '../transport/connection.ts'
import { signInError } from '../domain/sign-in.ts'
import { clearStoredState } from './sign-out.ts'

// What "Remember me" changes, on the login page too (server/gateway-login-page.ts): both kinds of
// login outlive the browser, so a shared computer needs a sign-out.
export const REMEMBER_HINT =
  'Either way, this device stays signed in after the browser closes: unticked, for a day after you last use Synapse; ticked, for a month. On a shared computer, sign out when you are done.'

export const EXPIRED_MESSAGE = 'Your session has expired. Please sign in again.'

export const REPLACED_MESSAGE = 'Synapse is open in another tab or window.'

const NOTICES: Partial<Record<ConnectionState, string>> = {
  'host-unavailable': 'Your workspace is not responding. Reconnecting…',
  'gateway-unavailable': 'Synapse cannot be reached. Check your connection. Reconnecting…',
  'too-many':
    'Synapse is open in too many tabs or on too many devices. Close one you no longer use. Reconnecting…',
  replaced: REPLACED_MESSAGE,
}

interface NoticeProps {
  readonly state: ConnectionState
  // Connect this tab again, in place of the one that took its connection.
  readonly onUseHere?: () => void
}

export function ConnectionNotice({ state, onUseHere }: NoticeProps) {
  const text = NOTICES[state]
  if (text === undefined) return null
  return (
    <div className="connection-notice" role="status" data-state={state}>
      {text}
      {state === 'replaced' && onUseHere && (
        <button type="button" className="connection-use-here" onClick={onUseHere}>
          Use here
        </button>
      )}
    </div>
  )
}

interface DialogProps {
  // The account signed in before the login ended.
  readonly userId: string | null
  // Signed in again as the same account: reconnect without reloading.
  readonly onResumed: () => void
}

export function SessionExpiredDialog({ userId, onResumed }: DialogProps) {
  const dialog = useRef<HTMLFormElement>(null)
  const username = useRef<HTMLInputElement>(null)
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)

  useEffect(() => {
    username.current?.focus()
  }, [])

  // Keep keyboard focus inside the dialog.
  function trapFocus(event: KeyboardEvent<HTMLFormElement>) {
    if (event.key !== 'Tab' || dialog.current === null) return
    const items = [...dialog.current.querySelectorAll<HTMLElement>('input, button')].filter(
      (item) => !item.hasAttribute('disabled'),
    )
    const first = items[0]
    const last = items[items.length - 1]
    if (first === undefined || last === undefined) return
    if (event.shiftKey && document.activeElement === first) {
      event.preventDefault()
      last.focus()
    } else if (!event.shiftKey && document.activeElement === last) {
      event.preventDefault()
      first.focus()
    }
  }

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const form = event.currentTarget
    const field = (name: string) => form.elements.namedItem(name) as HTMLInputElement
    const credentials = {
      username: field('username').value,
      password: field('password').value,
      remember: field('remember').checked,
    }
    field('password').value = ''
    setBusy(true)
    setError('')
    try {
      const response = await fetch('/auth/session', {
        method: 'POST',
        credentials: 'same-origin',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(credentials),
        cache: 'no-store',
      })
      if (!response.ok) {
        setError(signInError(response.status, response.headers.get('Retry-After')))
        return
      }
      const me = await fetch('/auth/me', { cache: 'no-store', credentials: 'same-origin' })
      const who = me.ok ? ((await me.json()) as { userId?: unknown }).userId : undefined
      if (typeof who === 'string' && who === userId) {
        onResumed()
        return
      }
      // Another account: nothing of the previous one may stay on screen.
      clearStoredState(globalThis)
      window.location.reload()
    } catch {
      setError('Connection unavailable. Please try again.')
    } finally {
      setBusy(false)
    }
  }

  return (
    <div className="session-expired-backdrop">
      <form
        ref={dialog}
        className="session-expired"
        role="dialog"
        aria-modal="true"
        aria-labelledby="session-expired-title"
        onKeyDown={trapFocus}
        onSubmit={(event) => void submit(event)}
      >
        <h1 id="session-expired-title">{EXPIRED_MESSAGE}</h1>
        <label htmlFor="session-username">Username</label>
        <input
          ref={username}
          id="session-username"
          name="username"
          type="text"
          autoComplete="username"
          maxLength={128}
          required
        />
        <label htmlFor="session-password">Password</label>
        <input
          id="session-password"
          name="password"
          type="password"
          autoComplete="current-password"
          maxLength={1024}
          required
        />
        <label className="session-remember">
          <input name="remember" type="checkbox" /> Remember me
        </label>
        <p className="session-hint">{REMEMBER_HINT}</p>
        <button type="submit" disabled={busy}>
          Sign in
        </button>
        <p role="alert" className="session-error">
          {error}
        </p>
      </form>
    </div>
  )
}
