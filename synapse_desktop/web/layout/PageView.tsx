// The page of the tab that is shown.

import { useCallback, useState } from 'react'
import type { RunSelection } from '../../shared/transport.ts'
import { transport } from '../transport/index.ts'
import { useLoad } from '../state/useLoad.ts'
import { useWatch } from '../state/useWatch.ts'
import { BrainEntryPage } from '../pages/BrainEntryPage.tsx'
import { BrainMapPage } from '../pages/BrainMapPage.tsx'
import { DefinitionEditorPage } from '../pages/DefinitionEditorPage.tsx'
import { DefinitionPage } from '../pages/DefinitionPage.tsx'
import { DocsPage } from '../pages/DocsPage.tsx'
import { ExecutionPage } from '../pages/ExecutionPage.tsx'
import { LaunchPage } from '../pages/LaunchPage.tsx'
import { HomePage } from '../pages/HomePage.tsx'
import { NewNotePage } from '../pages/NewNotePage.tsx'
import { NotePage } from '../pages/NotePage.tsx'
import { RunStartingPage } from '../pages/RunStartingPage.tsx'
import { PersonalityPage } from '../pages/PersonalityPage.tsx'
import { PipelinePage } from '../pages/PipelinePage.tsx'
import { NewSchemaPage, SchemaPage } from '../pages/SchemaPage.tsx'
import { NewViewPage, ViewPage } from '../pages/ViewPage.tsx'
import { SettingsPage } from '../pages/SettingsPages.tsx'
import type { Page, Restart, TerminalKind, TerminalSession } from '../state/state.ts'

// A definition's page, which turns into its editor while it is edited. After a
// save the page is read again.
function DefinitionView({
  page,
  onOpen,
  onChanged,
  onStartRun,
}: {
  page: Extract<Page, { kind: 'definition' }>
  onOpen: (page: Page) => void
  onChanged: () => void
  onStartRun: (
    pipeline: string,
    input: unknown,
    folder: string,
    runName?: string,
    selection?: RunSelection,
  ) => void
}) {
  const [editing, setEditing] = useState(false)
  const [version, setVersion] = useState(0)
  const read = useCallback(() => transport.readText(page.path), [page.path])
  // Read again after a save.
  const { state, reload } = useLoad(read, undefined, version)
  // A definition changed on disk is read again, unless it is being edited.
  useWatch('definitions', () => {
    if (!editing) reload()
  })

  if (editing) {
    if (state.status === 'loading') return <p className="muted">Loading…</p>
    if (state.status === 'failed') return <p role="alert">Could not read the file: {state.error}</p>
    return (
      <DefinitionEditorPage
        definition={page.definition}
        existing={{ name: page.name, path: page.path, text: state.data }}
        onCreated={onOpen}
        onSaved={() => {
          setEditing(false)
          setVersion((v) => v + 1)
          onChanged()
        }}
        onCancel={() => setEditing(false)}
      />
    )
  }
  const edit = () => setEditing(true)
  return page.definition === 'pipeline' ? (
    <PipelinePage
      key={version}
      name={page.name}
      path={page.path}
      onOpen={onOpen}
      onEdit={edit}
      onStartInteractive={(input, folder, runName, selection) =>
        onStartRun(page.name, input, folder, runName, selection)
      }
    />
  ) : (
    <DefinitionPage
      key={version}
      definition={page.definition}
      name={page.name}
      path={page.path}
      onOpen={onOpen}
      onEdit={edit}
    />
  )
}

// Draws a page by its kind and passes on what it can ask of the shell.
export function PageView({
  page,
  onOpen,
  onCreated,
  onChanged,
  onCancel,
  terminals,
  onSelectTerminal,
  onStartTerminal,
  onStartIn,
  onRunCommand,
  onStartRun,
  onDismissRun,
  waiting,
  onStopTerminal,
  onTerminalEnded,
  onTerminalClaimed,
  onTerminalRun,
  onAttachTerminal,
  onReturnTerminal,
  onExecutionsRemoved,
  restarts,
  onRestartChange,
  brainMarked,
  onMarkBrainEntry,
}: {
  page: Page
  onOpen: (page: Page) => void
  // The home page shows the terminals that are open and can start one.
  terminals: readonly TerminalSession[]
  onSelectTerminal: (id: string) => void
  onStartTerminal: (kind: TerminalKind) => void
  // A terminal is started in a folder.
  onStartIn: (kind: TerminalKind, cwd: string, resume?: string) => void
  // A shell tab is opened, and runs the command; its tab is called the title.
  onRunCommand: (command: string, title: string) => void
  // An interactive run of a pipeline is started in the terminals, with this input.
  onStartRun: (
    pipeline: string,
    input: unknown,
    folder: string,
    runName?: string,
    selection?: RunSelection,
  ) => void
  // A run that did not start is let go: its session and its page.
  onDismissRun: (session: string) => void
  // What the agent of each interactive run that waits for a person said, by execution.
  waiting: ReadonlyMap<string, string>
  // The terminal of a run, shown on its page: closed, ended, held by the host, and named a run.
  onStopTerminal: (session: string) => void
  onTerminalEnded: (session: string, failure?: string) => void
  onTerminalClaimed: (session: string) => void
  onTerminalRun: (session: string, executionId: string) => void
  // The page of a child run takes the terminal of its parent's run, or gives it back.
  onAttachTerminal: (session: string, executionId: string) => void
  onReturnTerminal: (session: string) => void
  // Runs whose records were deleted from their page; their pages are closed.
  onExecutionsRemoved: (ids: string[]) => void
  // Where the restart of each run that was asked for has got to, by the id of the run.
  restarts: Readonly<Record<string, Restart>>
  onRestartChange: (id: string, restart: Restart | null) => void
  // The entry marked on the map of the brain, by its address.
  brainMarked: string | null
  onMarkBrainEntry: (address: string | null) => void
  // A definition was made; this is its page.
  onCreated: (page: Page) => void
  // A definition was changed.
  onChanged: () => void
  onCancel: () => void
}) {
  switch (page.kind) {
    case 'home':
      return (
        <HomePage
          onOpen={onOpen}
          terminals={terminals}
          onSelectTerminal={onSelectTerminal}
          onStartTerminal={onStartTerminal}
        />
      )
    case 'launch':
      return <LaunchPage onStart={onStartIn} />
    case 'note':
      return <NotePage key={page.path} path={page.path} onOpen={onOpen} />
    case 'settings':
      return (
        <SettingsPage section={page.section} onChanged={onChanged} onRunCommand={onRunCommand} />
      )
    case 'create':
      return (
        <DefinitionEditorPage
          definition={page.definition}
          onCreated={onCreated}
          onSaved={onChanged}
          onCancel={onCancel}
        />
      )
    case 'new-note':
      return (
        <NewNotePage
          key={page.schema ?? ''}
          {...(page.schema === undefined ? {} : { schema: page.schema })}
          onCreated={onCreated}
        />
      )
    case 'view':
    case 'report':
      return (
        <ViewPage
          key={`${page.kind}:${page.id}`}
          kind={page.kind}
          id={page.id}
          onOpen={onOpen}
          onChanged={onChanged}
        />
      )
    case 'new-view':
      return (
        <NewViewPage
          key={page.view}
          kind={page.view}
          onCreated={onCreated}
          onOpen={onOpen}
          onCancel={onCancel}
        />
      )
    case 'schema':
      return <SchemaPage key={page.id} id={page.id} onOpen={onOpen} onChanged={onChanged} />
    case 'new-schema':
      return <NewSchemaPage onCreated={onCreated} onCancel={onCancel} />
    case 'definition':
      return (
        <DefinitionView page={page} onOpen={onOpen} onChanged={onChanged} onStartRun={onStartRun} />
      )
    case 'execution':
      return (
        <ExecutionPage
          id={page.id}
          records={page.records}
          terminals={terminals}
          waiting={waiting}
          onStopTerminal={onStopTerminal}
          onTerminalEnded={onTerminalEnded}
          onTerminalClaimed={onTerminalClaimed}
          onTerminalRun={onTerminalRun}
          onAttachTerminal={onAttachTerminal}
          onReturnTerminal={onReturnTerminal}
          onExecutionsRemoved={onExecutionsRemoved}
          onOpen={onOpen}
          onStartRun={onStartRun}
          restart={restarts[page.id]}
          onRestartChange={(restart) => onRestartChange(page.id, restart)}
        />
      )
    case 'run-starting':
      return (
        <RunStartingPage
          session={terminals.find((t) => t.id === page.session)}
          onDismiss={() => onDismissRun(page.session)}
        />
      )
    case 'brain-entry':
      return <BrainEntryPage key={page.id} id={page.id} onOpen={onOpen} />
    case 'docs':
      return <DocsPage path={page.path} heading={page.heading} onOpen={onOpen} />
    case 'brain-map':
      return <BrainMapPage marked={brainMarked} onMark={onMarkBrainEntry} onOpen={onOpen} />
    case 'personality':
      return <PersonalityPage onOpen={onOpen} />
    // The terminals are kept by the shell, which does not unmount them.
    case 'terminals':
      return null
  }
}
