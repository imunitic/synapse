import { useEffect, useState } from 'react'
import { inTauri } from '../transport/tauri-link.ts'
import { gatewayLogin, type GatewayLogin, signOut } from './sign-out.ts'

// The gateway login this page runs in: null until the gateway answers, and always in the desktop app.
export function useGatewayLogin(): GatewayLogin | null {
  const [login, setLogin] = useState<GatewayLogin | null>(null)
  useEffect(() => {
    let current = true
    void gatewayLogin({ inDesktopApp: inTauri(), fetch: (input, init) => fetch(input, init) }).then(
      (found) => {
        if (current) setLogin(found)
      },
    )
    return () => {
      current = false
    }
  }, [])
  return login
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
        clearStorage: () => sessionStorage.clear(),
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
    <div>
      <button disabled={props.signingOut} onClick={props.onSignOut}>
        Sign out
      </button>
      {props.failed && <span role="alert">Sign out failed. Please retry.</span>}
    </div>
  )
}

// Sign-out for a gateway login, and nothing without one: never in the desktop app.
export function SignOut(props: { readonly login: GatewayLogin | null }) {
  const state = useSignOut()
  if (props.login === null) return null
  return (
    <SignOutButton signingOut={state.signingOut} failed={state.failed} onSignOut={state.start} />
  )
}
