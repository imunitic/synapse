import { createContext, useContext, useEffect, useRef, useState, type ReactNode } from 'react'
import { AccountIcon } from '../components/icons.tsx'
import { inTauri } from '../transport/tauri-link.ts'
import {
  clearStoredState,
  gatewayLogin,
  type GatewayLogin,
  LOGIN_UNAVAILABLE,
  loginRetryDelay,
  signOut,
} from './sign-out.ts'

// The gateway login this page runs in: null until the gateway answers, and always in the desktop app.
// While the gateway does not answer (it restarts, or a mobile network drops the request), it asks
// again with growing waits, and at once when the browser comes back online.
export function useGatewayLogin(): GatewayLogin | null {
  const [login, setLogin] = useState<GatewayLogin | null>(null)
  useEffect(() => {
    let current = true
    let attempt = 0
    let timer: ReturnType<typeof setTimeout> | undefined
    let asking = false
    const ask = () => {
      if (!current || asking) return
      clearTimeout(timer)
      timer = undefined
      asking = true
      void gatewayLogin({
        inDesktopApp: inTauri(),
        fetch: (input, init) => fetch(input, init),
      }).then((found) => {
        asking = false
        if (!current) return
        if (found === LOGIN_UNAVAILABLE) {
          timer = setTimeout(ask, loginRetryDelay(attempt))
          attempt += 1
          return
        }
        window.removeEventListener('online', ask)
        setLogin(found)
      })
    }
    window.addEventListener('online', ask)
    ask()
    return () => {
      current = false
      clearTimeout(timer)
      window.removeEventListener('online', ask)
    }
  }, [])
  return login
}

// The login found once by the app, for the places that show it: the rail and Settings.
const LoginContext = createContext<GatewayLogin | null>(null)

export function GatewayLoginProvider(props: {
  readonly login: GatewayLogin | null
  readonly children: ReactNode
}) {
  return <LoginContext.Provider value={props.login}>{props.children}</LoginContext.Provider>
}

export function useSignedIn(): GatewayLogin | null {
  return useContext(LoginContext)
}

export function useSignOut(): { signingOut: boolean; failed: boolean; start: () => void } {
  const [signingOut, setSigningOut] = useState(false)
  const [failed, setFailed] = useState(false)
  const start = () => {
    void (async () => {
      setSigningOut(true)
      setFailed(false)
      const outcome = await signOut({
        confirm: (question) => window.confirm(question),
        fetch: (input, init) => fetch(input, init),
        clearStorage: () => clearStoredState(globalThis),
        openLoginPage: () => window.location.replace('/login'),
      })
      // Signed out, the page is being left; otherwise the button is usable again.
      if (outcome === 'signed-out') return
      setSigningOut(false)
      setFailed(outcome === 'failed')
    })()
  }
  return { signingOut, failed, start }
}

export function SignOutButton(props: {
  readonly signingOut: boolean
  readonly failed: boolean
  readonly onSignOut: () => void
}) {
  return (
    <div className="sign-out">
      <button className="secondary" disabled={props.signingOut} onClick={props.onSignOut}>
        Sign out
      </button>
      {props.failed && <span role="alert">Sign out failed. Please retry.</span>}
    </div>
  )
}

// Who is signed in, said the same way in the menu and in Settings.
export function SignedInLine({ login }: { readonly login: GatewayLogin }) {
  return (
    <p className="account-who">
      {login.userId === null ? (
        'Signed in'
      ) : (
        <>
          Signed in as <strong>{login.userId}</strong>
        </>
      )}
    </p>
  )
}

function SignOutFor({ login }: { readonly login: GatewayLogin }) {
  const state = useSignOut()
  return (
    <>
      <SignedInLine login={login} />
      <SignOutButton signingOut={state.signingOut} failed={state.failed} onSignOut={state.start} />
    </>
  )
}

// The account menu the rail's account button opens. Escape and a click outside close it.
export function AccountMenu(props: { readonly login: GatewayLogin; readonly onClose: () => void }) {
  const menu = useRef<HTMLDivElement>(null)
  const { onClose } = props
  useEffect(() => {
    const keys = (event: KeyboardEvent) => {
      if (event.key === 'Escape') onClose()
    }
    const pointer = (event: PointerEvent) => {
      const target = event.target as Node
      if (menu.current?.contains(target)) return
      // A click on the account button toggles the menu itself.
      if (target instanceof Element && target.closest('.account-button') !== null) return
      onClose()
    }
    document.addEventListener('keydown', keys)
    document.addEventListener('pointerdown', pointer)
    return () => {
      document.removeEventListener('keydown', keys)
      document.removeEventListener('pointerdown', pointer)
    }
  }, [onClose])
  return (
    <div className="account-menu" role="dialog" aria-label="Account" ref={menu}>
      <SignOutFor login={props.login} />
    </div>
  )
}

// The account button at the foot of the rail, for a gateway login only: never in the desktop app.
export function AccountButton() {
  const login = useSignedIn()
  const [open, setOpen] = useState(false)
  if (login === null) return null
  return (
    <div className="rail-account">
      <button
        className="rail-button account-button"
        aria-label="Account"
        title={login.userId === null ? 'Account' : `Account: ${login.userId}`}
        aria-expanded={open}
        aria-pressed={open}
        onClick={() => setOpen((was) => !was)}
      >
        <AccountIcon />
      </button>
      {open && <AccountMenu login={login} onClose={() => setOpen(false)} />}
    </div>
  )
}

// The account group at the top of the Settings panel, for a gateway login only.
export function AccountSettings() {
  const login = useSignedIn()
  if (login === null) return null
  return (
    <section className="account-settings" aria-label="Account">
      <h3 className="account-heading">Account</h3>
      <SignOutFor login={login} />
    </section>
  )
}
