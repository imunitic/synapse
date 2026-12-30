import type { ComponentType } from 'react'
import {
  BrainIcon,
  DefinitionsIcon,
  DocsIcon,
  ExecutionsIcon,
  HomeIcon,
  SettingsIcon,
  TerminalIcon,
  VaultIcon,
} from '../components/icons.tsx'
import type { Page } from '../state/state.ts'

// The icon a tab carries, which is the one the rail has for the area its page is in.
export const TAB_ICONS: Record<Page['kind'], ComponentType> = {
  home: HomeIcon,
  terminals: TerminalIcon,
  launch: TerminalIcon,
  definition: DefinitionsIcon,
  create: DefinitionsIcon,
  execution: ExecutionsIcon,
  'run-starting': ExecutionsIcon,
  note: VaultIcon,
  'new-note': VaultIcon,
  view: VaultIcon,
  report: VaultIcon,
  'new-view': VaultIcon,
  schema: VaultIcon,
  'new-schema': VaultIcon,
  'brain-entry': BrainIcon,
  'brain-map': BrainIcon,
  personality: BrainIcon,
  docs: DocsIcon,
  settings: SettingsIcon,
}
