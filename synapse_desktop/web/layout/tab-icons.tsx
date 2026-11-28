import type { ComponentType } from 'react'
import {
  DefinitionsIcon,
  ExecutionsIcon,
  GraphIcon,
  HomeIcon,
  SettingsIcon,
  TerminalIcon,
  VaultIcon,
} from '../components/icons.tsx'
import type { Page } from '../state/state.ts'

// The icon a tab carries, which is the one the rail has for the area its page is in.
export const TAB_ICONS: Record<Page['kind'], ComponentType> = {
  home: HomeIcon,
  graph: GraphIcon,
  terminals: TerminalIcon,
  launch: TerminalIcon,
  definition: DefinitionsIcon,
  create: DefinitionsIcon,
  execution: ExecutionsIcon,
  'run-starting': ExecutionsIcon,
  note: VaultIcon,
  'new-note': VaultIcon,
  vault: VaultIcon,
  settings: SettingsIcon,
}
