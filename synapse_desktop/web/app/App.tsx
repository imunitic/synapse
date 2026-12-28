import { useEffect, useState } from 'react'
import { bus } from '../transport/index.ts'
import { socketConnection } from '../transport/socket-link.ts'
import { ActivityReporter, type ConnectionState } from '../transport/connection.ts'
import { ConfigProvider } from '../state/ConfigProvider.tsx'
import { DiagnosisProvider } from '../state/DiagnosisProvider.tsx'
import { Shell } from '../layout/Shell.tsx'
import { ConnectionNotice, SessionExpiredDialog } from './SessionPrompt.tsx'
import { GatewayLoginProvider, useGatewayLogin } from './SignOut.tsx'

// The whole app: the shell inside the providers of the settings and of the setup's diagnosis.
export function App() {
  const login = useGatewayLogin()
  const privateSession = login !== null
  const userId = login?.userId ?? null
  const [connection, setConnection] = useState<ConnectionState>('connected')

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

  const expired = privateSession && connection === 'expired'
  return (
    <>
      {/* While the login has ended, the app behind the dialog can be neither
          read nor reached by keyboard or screen reader. */}
      <div className="app-root" inert={expired} aria-hidden={expired || undefined}>
        {privateSession && (
          <ConnectionNotice state={connection} onUseHere={() => socketConnection()?.useHere()} />
        )}
        <GatewayLoginProvider login={login}>
          <ConfigProvider>
            <DiagnosisProvider>
              <Shell />
            </DiagnosisProvider>
          </ConfigProvider>
        </GatewayLoginProvider>
      </div>
      {expired && (
        <SessionExpiredDialog userId={userId} onResumed={() => socketConnection()?.resume()} />
      )}
    </>
  )
}
