// The app's settings, loaded from the server and shared with every page: the context, and the
// hook that reads it.

import { createContext, useContext } from 'react'
import type { AppConfig } from '../../shared/transport.ts'

// The app's settings as far as they are read.
export type ConfigState =
  | { status: 'loading' }
  | { status: 'ready'; config: AppConfig }
  | { status: 'failed'; error: string }

// What the settings' provider gives.
export interface ConfigApi {
  state: ConfigState
  // Why the settings file could not be read after it changed; `state` then keeps the last settings
  // that could be. Null when the last read worked.
  reloadError: string | null
  save: (patch: Partial<AppConfig>) => Promise<void>
}

// What ConfigProvider (its own file, so that a hot update cannot make a second context) supplies.
export const ConfigContext = createContext<ConfigApi | null>(null)

// The settings of the surrounding provider.
export function useConfig(): ConfigApi {
  const api = useContext(ConfigContext)
  if (api === null) throw new Error('useConfig needs a ConfigProvider')
  return api
}
