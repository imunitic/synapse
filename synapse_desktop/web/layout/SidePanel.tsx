// The side panel beside the rail.

import { useEffect, useState, type Dispatch } from 'react'
import { BrainPanel } from './BrainPanel.tsx'
import { DefinitionsPanel } from './DefinitionsPanel.tsx'
import { DocsPanel } from './DocsPanel.tsx'
import { ExecutionsPanel } from './ExecutionsPanel.tsx'
import { ResizeHandle } from './ResizeHandle.tsx'
import { useResizableWidth } from './use-resizable-width.ts'
import { VaultPanel } from './VaultPanel.tsx'
import { SETTINGS_SECTIONS, type Action, type ShellState } from '../state/state.ts'
import { useCapabilities } from '../state/capabilities.ts'
import { AccountSettings } from '../app/SignOut.tsx'

// The Synapse version and release the connected host runs, when it says so.
function ReleaseLine() {
  const { release } = useCapabilities()
  if (release === undefined) return null
  const parts = [
    release.synapse === undefined ? null : `Synapse ${release.synapse}`,
    release.commit === undefined ? null : `release ${release.commit.slice(0, 12)}`,
  ].filter((part) => part !== null)
  return <p className="muted small release-line">{parts.join(' · ')}</p>
}

function SettingsPanel({ dispatch }: { dispatch: Dispatch<Action> }) {
  return (
    <>
      <div className="panel-header">
        <h2 className="panel-title">Settings</h2>
      </div>
      <AccountSettings />
      <div className="menu">
        {SETTINGS_SECTIONS.map(({ section, label, about }) => (
          <button
            key={section}
            className="menu-item settings-item"
            onClick={() => dispatch({ type: 'openPage', page: { kind: 'settings', section } })}
          >
            <span>{label}</span>
            <span className="muted small">{about}</span>
          </button>
        ))}
      </div>
      <ReleaseLine />
    </>
  )
}

// The window's width, read again when the window is resized.
function useWindowWidth(): number {
  const [width, setWidth] = useState(() => window.innerWidth)
  useEffect(() => {
    const onResize = () => setWidth(window.innerWidth)
    window.addEventListener('resize', onResize)
    return () => window.removeEventListener('resize', onResize)
  }, [])
  return width
}

// The root font size in pixels, which the app font size and the scale set.
function remPx(): number {
  return parseFloat(getComputedStyle(document.documentElement).fontSize) || 16
}

// Shows the panel of the chosen section, at a width the person sets.
export function SidePanel({ state, dispatch }: { state: ShellState; dispatch: Dispatch<Action> }) {
  const windowWidth = useWindowWidth()
  const rem = remPx()
  // One width for every section: it starts at 18rem, goes no narrower than 16.5rem and no wider
  // than half the window.
  const { width, handleProps } = useResizableWidth({
    key: 'synapse-desktop.panel-width',
    min: 16.5 * rem,
    max: Math.max(16.5 * rem, windowWidth / 2),
    initial: 18 * rem,
    edge: 'left',
  })
  return (
    <aside className="panel" aria-label="Side panel" style={{ width }}>
      <div className="panel-body">
        {state.section === 'definitions' && <DefinitionsPanel state={state} dispatch={dispatch} />}
        {state.section === 'executions' && <ExecutionsPanel state={state} dispatch={dispatch} />}
        {state.section === 'vault' && <VaultPanel state={state} dispatch={dispatch} />}
        {state.section === 'brain' && <BrainPanel state={state} dispatch={dispatch} />}
        {state.section === 'docs' && <DocsPanel state={state} dispatch={dispatch} />}
        {state.section === 'settings' && <SettingsPanel dispatch={dispatch} />}
      </div>
      <ResizeHandle
        className="panel-resize"
        label="Resize the side panel"
        handleProps={handleProps}
      />
    </aside>
  )
}
