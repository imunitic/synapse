// The rail at the left edge of the window.

import type { ComponentType, Dispatch } from 'react'
import {
  BrainIcon,
  DefinitionsIcon,
  DocsIcon,
  ExecutionsIcon,
  HomeIcon,
  SettingsIcon,
  SidebarIcon,
  TerminalIcon,
  VaultIcon,
} from '../components/icons.tsx'
import { useBrain } from '../state/brain.ts'
import { useConfig } from '../state/config.tsx'
import type { Action, RailSection, ShellState } from '../state/state.ts'
import { AccountButton } from '../app/SignOut.tsx'

const SECTIONS: { section: RailSection; label: string; icon: ComponentType }[] = [
  { section: 'definitions', label: 'Definitions', icon: DefinitionsIcon },
  { section: 'executions', label: 'Executions', icon: ExecutionsIcon },
  { section: 'vault', label: 'Vault', icon: VaultIcon },
  { section: 'brain', label: 'Brain', icon: BrainIcon },
  { section: 'docs', label: 'Documentation', icon: DocsIcon },
  { section: 'settings', label: 'Settings', icon: SettingsIcon },
]

// A button for each section of the side panel and for the pages reached directly.
export function Rail({ state, dispatch }: { state: ShellState; dispatch: Dispatch<Action> }) {
  const { glows } = useBrain()
  const { state: config } = useConfig()
  const brainGlows = glows.size > 0 && config.status === 'ready' && config.config.brainGlow
  return (
    <nav className="rail" aria-label="Sections">
      <button
        className="rail-button"
        aria-label="Show or hide the side panel"
        title="Show or hide the side panel"
        aria-pressed={state.panelOpen}
        onClick={() => dispatch({ type: 'togglePanel' })}
      >
        <SidebarIcon />
      </button>
      <button
        className="rail-button"
        aria-label="Home"
        title="Home"
        aria-pressed={state.activeId === 'home'}
        onClick={() => dispatch({ type: 'openPage', page: { kind: 'home' } })}
      >
        <HomeIcon />
      </button>
      <button
        className="rail-button"
        aria-label="Terminals"
        title="Terminals"
        aria-pressed={state.activeId === 'launch' || state.activeId === 'terminals'}
        onClick={() => dispatch({ type: 'openPage', page: { kind: 'launch' } })}
      >
        <TerminalIcon />
      </button>
      <div className="rail-divider" />
      {SECTIONS.map(({ section, label, icon: Glyph }) => (
        <button
          key={section}
          className={`rail-button${section === 'brain' ? ' rail-brain' : ''}`}
          data-glow={section === 'brain' && brainGlows ? 'used' : undefined}
          aria-label={label}
          title={label}
          aria-pressed={state.panelOpen && state.section === section}
          onClick={() =>
            dispatch(section === 'docs' ? { type: 'openDocs' } : { type: 'selectSection', section })
          }
        >
          <Glyph />
        </button>
      ))}
      {/* At the foot of the rail; shown only for a gateway login. */}
      <AccountButton />
    </nav>
  )
}
