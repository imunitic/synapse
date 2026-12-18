// Loads the app's settings once from the server and shares them through ConfigContext.

import { useEffect, useState, type ReactNode } from 'react'
import type { AppConfig } from '../../shared/transport.ts'
import { transport } from '../transport/index.ts'
import { BUILT_IN_FONT, appRootPixels, fontStack } from '../domain/fonts.ts'
import { ConfigContext, type ConfigState } from './config.tsx'
import { useConnected } from './reconnected.ts'

export function ConfigProvider({ children }: { children: ReactNode }) {
  const [state, setState] = useState<ConfigState>({ status: 'loading' })

  const [attempt, setAttempt] = useState(0)
  useEffect(() => {
    transport
      .getConfig()
      .then((config) => setState({ status: 'ready', config }))
      .catch((error: unknown) => setState({ status: 'failed', error: String(error) }))
  }, [attempt])
  // Settings that could not be read, as while the connection was down, are read when a connection
  // is made. Read ones are kept: reading them again could race a save.
  useConnected(() => {
    if (state.status === 'failed') setAttempt((n) => n + 1)
  })

  const config = state.status === 'ready' ? state.config : null
  const appFont = config?.appFont ?? null
  const appFontSize = config?.appFontSize
  const fontScale = config?.fontScale

  useEffect(() => {
    const style = document.documentElement.style
    if (appFont === null) style.removeProperty('--font')
    else style.setProperty('--font', fontStack(appFont, BUILT_IN_FONT))
  }, [appFont])

  useEffect(() => {
    if (appFontSize === undefined || fontScale === undefined) return
    document.documentElement.style.fontSize = `${appRootPixels(appFontSize, fontScale)}px`
  }, [appFontSize, fontScale])

  async function save(patch: Partial<AppConfig>): Promise<void> {
    const config = await transport.setConfig(patch)
    setState({ status: 'ready', config })
  }

  return <ConfigContext value={{ state, save }}>{children}</ConfigContext>
}
