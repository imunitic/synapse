// Loads the app's settings from the server, again whenever their file changes, and shares them
// through ConfigContext.

import { useCallback, useEffect, useRef, useState, type ReactNode } from 'react'
import type { AppConfig } from '../../shared/transport.ts'
import { transport } from '../transport/index.ts'
import { BUILT_IN_FONT, appRootPixels, fontStack } from '../domain/fonts.ts'
import { ConfigContext, type ConfigState } from './config.tsx'
import { useConnected } from './reconnected.ts'
import { useWatch } from './useWatch.ts'

// Reads the app's settings, follows their changes and saves them.
export function ConfigProvider({ children }: { children: ReactNode }) {
  const [state, setState] = useState<ConfigState>({ status: 'loading' })

  const [reloadError, setReloadError] = useState<string | null>(null)
  // Counts the reads and the saves, so that an answer which a later one has overtaken is dropped.
  const turn = useRef(0)

  const accept = useCallback((config: AppConfig) => {
    setReloadError(null)
    // The app's own save is told as a change too: the same settings keep their identity, so that
    // nothing that depends on them runs again.
    setState((now) =>
      now.status === 'ready' && JSON.stringify(now.config) === JSON.stringify(config)
        ? now
        : { status: 'ready', config },
    )
  }, [])

  const load = useCallback(() => {
    const mine = ++turn.current
    transport
      .getConfig()
      .then((config) => {
        if (mine === turn.current) accept(config)
      })
      .catch((error: unknown) => {
        if (mine !== turn.current) return
        const reason = String(error)
        setReloadError(reason)
        setState((now) => (now.status === 'ready' ? now : { status: 'failed', error: reason }))
      })
  }, [accept])

  useEffect(load, [load])
  useWatch('config', load)
  // Settings that could not be read, or that changed while the connection was down, are read when a
  // connection is made. `turn` keeps such a read from overtaking a save.
  useConnected((reconnect) => {
    if (reconnect || state.status === 'failed') load()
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
    turn.current++
    accept(config)
  }

  return <ConfigContext value={{ state, reloadError, save }}>{children}</ConfigContext>
}
