import { useEffect, useState } from 'react'
import { inTauri } from '../transport/tauri-link.ts'
import { bus } from '../transport/index.ts'
import { socketConnection } from '../transport/socket-link.ts'
import { ActivityReporter, type ConnectionState } from '../transport/connection.ts'
import { ConfigProvider } from '../state/ConfigProvider.tsx'
import { DiagnosisProvider } from '../state/DiagnosisProvider.tsx'
import { Shell } from '../layout/Shell.tsx'
import { ConnectionNotice, SessionExpiredDialog } from './SessionPrompt.tsx'

export function App() {
  const [privateSession, setPrivateSession] = useState(false)
  const [userId, setUserId] = useState<string | null>(null)
  const [connection, setConnection] = useState<ConnectionState>('connected')
  const [logoutError, setLogoutError] = useState(false)
  const [signingOut, setSigningOut] = useState(false)

  useEffect(() => {
    if (inTauri()) return
    let current = true
    void fetch('/auth/me', { cache: 'no-store' })
      .then(async (response) => {
        if (!response.ok) return
        const result = (await response.json()) as { authenticated?: boolean; userId?: unknown }
        if (!current || result.authenticated !== true) return
        setPrivateSession(true)
        setUserId(typeof result.userId === 'string' ? result.userId : null)
      })
      .catch(() => undefined)
    return () => {
      current = false
    }
  }, [])

  // In a private session: find out why a connection closed, report real use
  // so that the login lasts while it is used, and retry at once when the
  // browser comes back online or the app returns to the foreground.
  useEffect(() => {
    if (!privateSession) return
    bus()
    const reconnector = socketConnection()
    if (reconnector === null) return
    reconnector.setPrivateSession(true)
    setConnection(reconnector.current())
    const stop = reconnector.onChange(setConnection)
    const reporter = new ActivityReporter({
      fetch: (input, init) => fetch(input, init),
      now: () => Date.now(),
      onExpired: () => reconnector.markExpired(),
    })
    const used = () => reporter.activity()
    const returned = () => {
      if (document.visibilityState !== 'visible') return
      reporter.activity()
      reconnector.retryNow()
    }
    const online = () => reconnector.retryNow()
    window.addEventListener('keydown', used, true)
    window.addEventListener('pointerdown', used, true)
    document.addEventListener('visibilitychange', returned)
    window.addEventListener('online', online)
    return () => {
      stop()
      window.removeEventListener('keydown', used, true)
      window.removeEventListener('pointerdown', used, true)
      document.removeEventListener('visibilitychange', returned)
      window.removeEventListener('online', online)
    }
  }, [privateSession])

  async function signOut() {
    if (!window.confirm('Sign out? Any unsent draft comments in this tab will be lost.')) return
    setSigningOut(true)
    setLogoutError(false)
    try {
      const response = await fetch('/auth/logout', { method: 'POST', cache: 'no-store' })
      if (!response.ok) throw new Error('logout failed')
      sessionStorage.clear()
      window.location.replace('/login')
    } catch {
      setLogoutError(true)
      setSigningOut(false)
    }
  }

  const expired = privateSession && connection === 'expired'
  return (
    <>
      {/* While the login has ended, the app behind the dialog can be neither
          read nor reached by keyboard or screen reader. */}
      <div className="app-root" inert={expired} aria-hidden={expired || undefined}>
        {privateSession && (
          <div>
            <button disabled={signingOut} onClick={() => void signOut()}>
              Sign out
            </button>
            {logoutError && <span role="alert">Sign out failed. Please retry.</span>}
          </div>
        )}
        {privateSession && <ConnectionNotice state={connection} />}
        <ConfigProvider>
          <DiagnosisProvider>
            <Shell />
          </DiagnosisProvider>
        </ConfigProvider>
      </div>
      {expired && (
        <SessionExpiredDialog userId={userId} onResumed={() => socketConnection()?.resume()} />
      )}
    </>
  )
}
