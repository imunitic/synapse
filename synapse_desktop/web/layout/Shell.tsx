// The frame of the app: the rail, the side panel, the tabs, the page and the status bar.

import { useEffect, useMemo, useReducer, useRef, useState } from 'react'
import { useConfig } from '../state/config.tsx'
import type { RunSelection } from '../../shared/transport.ts'
import { transport } from '../transport/index.ts'
import { PageView } from './PageView.tsx'
import { PageVisibleProvider } from '../state/page-visible.tsx'
import { ChangesSidebar } from './ChangesSidebar.tsx'
import type { FolderBarProps } from './FolderBar.tsx'
import { ChangesToggle } from './ChangesToggle.tsx'
import { OutlineSidebar } from './OutlineSidebar.tsx'
import { Rail } from './Rail.tsx'
import { SidePanel } from './SidePanel.tsx'
import { StatusBar } from './StatusBar.tsx'
import { RunDialogHost } from './RunDialogHost.tsx'
import { TerminalsPage } from '../pages/TerminalsPage.tsx'
import { LinkDialog } from '../components/LinkDialog.tsx'
import { TerminalView } from '../components/TerminalView.tsx'
import { storedName, storeName } from '../domain/terminal-names.ts'
import {
  sessionFoldersOf,
  changeShown,
  chooseRepository,
  chosenRepository,
  followFolder,
  hideFolder,
  keepSessionFolders,
  onRepositoryChange,
  onSessionFoldersChange,
  showFolder,
  worksIn,
} from '../state/session-folders.ts'
import { isLiveRun, openRunTerminal, reduce, startState, sidebarOf } from '../state/state.ts'
import { BrainProvider } from '../state/BrainProvider.tsx'
import { useAppLinks } from '../state/useAppLinks.ts'
import { fileCount, ownerOf, useChanges, type ChangesSource } from '../state/useChanges.ts'
import { useCodeIndexes } from '../state/useCodeIndexes.ts'
import { useCommits } from '../state/useCommits.ts'
import { clearReview } from '../state/reviews.ts'
import { useNoteReview } from '../state/note-reviews.ts'
import { useWaitingRuns } from '../state/useWaitingRuns.ts'
import { useWaitNotices } from '../state/useWaitNotices.ts'
import { useLiveRun } from '../state/useLiveRun.ts'
import { HomeCardsProvider } from '../state/useHomeCards.ts'
import { TabBar } from './TabBar.tsx'
import { readExecution } from '../domain/executions.ts'
import { childRunsOf } from '../domain/progress.ts'
import '../app/shell.css'
import '../app/docs.css'

// A window this narrow, or narrower, has no room for the side panel beside a page.
const NARROW_PX = 1000
const CHILDREN_POLL_MS = 2500

// The child runs still going on under the runs `ids`, their children included: they run in the
// terminal of the run that started them, so they wait for a person there. Read from each run's
// events while there are any runs to read.
function useRunningChildren(ids: readonly string[]): readonly string[] {
  const key = ids.join(',')
  const wanted = useMemo(() => (key === '' ? [] : key.split(',')), [key])
  const [children, setChildren] = useState<readonly string[]>([])

  useEffect(() => {
    if (wanted.length === 0) {
      setChildren((now) => (now.length === 0 ? now : []))
      return
    }
    let current = true
    const read = async () => {
      const found: string[] = []
      let level = wanted
      while (level.length > 0) {
        const next = await Promise.all(
          level.map((id) =>
            readExecution(transport, id)
              .then((record) =>
                childRunsOf(record.events)
                  .filter((c) => c.ended === null)
                  .map((c) => c.child),
              )
              .catch(() => []),
          ),
        )
        level = [...new Set(next.flat())].filter((id) => !found.includes(id))
        found.push(...level)
      }
      if (!current) return
      setChildren((now) => (now.join(',') === found.join(',') ? now : found))
    }
    void read()
    const timer = setInterval(() => void read(), CHILDREN_POLL_MS)
    return () => {
      current = false
      clearInterval(timer)
    }
  }, [wanted])

  return children
}

// Holds the shell's state and everything that acts on it from outside a page.
export function Shell() {
  const [state, dispatch] = useReducer(reduce, startState)
  useEffect(() => {
    if (typeof window.matchMedia !== 'function') return
    const narrow = window.matchMedia(`(max-width: ${NARROW_PX}px)`)
    const shut = () => {
      if (narrow.matches) dispatch({ type: 'setPanel', open: false })
    }
    shut()
    narrow.addEventListener('change', shut)
    return () => narrow.removeEventListener('change', shut)
  }, [])
  // The sessions the host held when the page began, such as after a reload, are attached to.
  useEffect(() => {
    let current = true
    transport
      .listTerminals()
      .then((sessions) => {
        if (!current) return
        dispatch({ type: 'adoptTerminals', sessions })
        // The names given to them before the page was reloaded.
        for (const session of sessions) {
          const name = storedName(session.session)
          if (name !== null) dispatch({ type: 'renameTerminal', id: session.session, name })
        }
      })
      .catch(() => undefined)
    return () => {
      current = false
    }
  }, [])
  // The sessions the host starts by itself are adopted as they are announced.
  useEffect(
    () => transport.watchTerminals?.((session) => dispatch({ type: 'announcedTerminal', session })),
    [],
  )
  // A session that leaves the state was closed, by its tab or with the page of the terminals:
  // the host ends it. Its view going away does not, since a view also goes away when its code is
  // swapped in development, and the session has to outlive that.
  const sessionIds = useRef<ReadonlySet<string>>(new Set())
  useEffect(() => {
    const now = new Set(state.terminals.map((t) => t.id))
    for (const id of sessionIds.current) {
      if (now.has(id)) continue
      transport.closeTerminal(id).catch(() => undefined)
      storeName(id, null)
      keepSessionFolders(id, null)
    }
    sessionIds.current = now
  }, [state.terminals])
  const { state: config } = useConfig()
  const links = useAppLinks(dispatch)
  // The interactive runs that wait for a person, which the tabs and the terminals say, and the
  // child runs going on in their terminals, which say it on their own rows and cards.
  const liveRuns = state.terminals.flatMap((t) =>
    isLiveRun(t) && t.executionId !== undefined ? [t.executionId] : [],
  )
  const runningChildren = useRunningChildren(liveRuns)
  const waiting = useWaitingRuns([...liveRuns, ...runningChildren])
  // A system notification when any run in the work directory starts waiting for a person.
  useWaitNotices((id) => dispatch({ type: 'openPage', page: { kind: 'execution', id } }))
  const active = state.tabs.find((tab) => tab.id === state.activeId)
  // The changes shown are those of the terminal session that is showing, or of the run whose page it
  // is.
  const activeSession = state.terminals.find(
    (t) => t.id === state.activeTerminal && t.kind !== 'Pipeline',
  )
  const changesSource: ChangesSource | null =
    active?.page.kind === 'terminals' && activeSession !== undefined
      ? { kind: 'session', session: activeSession.id }
      : active?.page.kind === 'execution'
        ? { kind: 'run', executionId: active.page.id, records: active.page.records }
        : null
  // Whose folders the sidebar shows, and by which what is chosen and shut in it is kept.
  const owner = changesSource === null ? null : ownerOf(changesSource)
  // The terminal session that is looked at, which alone has the Code tab and a review.
  const session = changesSource?.kind === 'session' ? changesSource.session : null
  // The running session of the run whose page shows, followed through its transcript.
  const liveRun = useLiveRun(
    active?.page.kind === 'execution' ? active.page.id : null,
    active?.page.kind === 'execution' ? active.page.records : undefined,
  )
  // The sidebar on the right is the showing tab's own, when its page has one.
  const sidebar = active === undefined ? null : sidebarOf(active.page)
  const sidebarOpen =
    active !== undefined && sidebar !== null && state.sidebarsOpen.includes(active.id)
  const changes = useChanges(changesSource, sidebarOpen, liveRun.calls, liveRun.going)
  // The folder bar is drawn again when the folders kept change.
  const [, setFoldersTick] = useState(0)
  useEffect(() => onSessionFoldersChange(() => setFoldersTick((n) => n + 1)), [])
  // An open commit and a search are of the repository the Git tab was on, so the commit is closed
  // and the search cleared when the tab goes to another.
  useEffect(
    () =>
      onRepositoryChange((id) => {
        dispatch({ type: 'setGitCommit', owner: id, commit: null })
        dispatch({ type: 'setGitQuery', owner: id, query: '' })
      }),
    [],
  )
  // An ended run's saved changes come from its record: it has no folder to move and no Git tab.
  const saved = owner !== null && changes.state.status === 'ready' && changes.state.saved === owner
  // Whose repository the sidebar reads.
  const reading = saved ? null : owner
  const kept = reading === null ? null : sessionFoldersOf(reading)
  // The folder can be moved to another one, and other repositories shown next to it. For a run this
  // changes only what is shown, not where the run works.
  const folders: FolderBarProps | null =
    owner === null || kept === null
      ? null
      : {
          folder: kept.folder,
          works: worksIn(kept),
          worker: session === null ? 'run' : 'session',
          head: kept.head,
          heads: kept.heads ?? {},
          known: kept.known ?? [],
          added: kept.shown ?? [],
          chosen: chosenRepository(kept),
          onChange: (typed) => followFolder(transport, owner, typed),
          onAdd: (typed) => showFolder(transport, owner, typed),
          onChangeAdded: (folder, typed) => changeShown(transport, owner, folder, typed),
          onRemove: (folder) => hideFolder(owner, folder),
          onChoose: (folder) => chooseRepository(owner, folder),
        }
  const changesTab = owner === null ? 'changes' : (state.changesTabs[owner] ?? 'changes')
  const gitCommit = owner === null ? null : (state.gitCommits[owner] ?? null)
  const gitQuery = owner === null ? '' : (state.gitQueries[owner] ?? '')
  const commits = useCommits(reading, sidebarOpen && changesTab === 'git', gitCommit, gitQuery)
  const codeIndexes = useCodeIndexes(
    session === null || folders === null ? null : [folders.folder, ...folders.added],
    sidebarOpen && changesTab === 'code',
  )
  // On a note page the sidebar is the note's outline, with its review comments.
  const notePath = active?.page.kind === 'note' ? active.page.path : null
  const noteComments = useNoteReview(notePath)
  const missingWorkDir = config.status === 'ready' && config.config.workDir === null
  const endTerminal = (id: string, failure?: string) =>
    dispatch({ type: 'terminalEnded', id, ...(failure === undefined ? {} : { failure }) })
  // An interactive run starts in a terminal of its own.
  const startRun = (
    pipeline: string,
    input: unknown,
    folder: string,
    runName?: string,
    selection?: RunSelection,
  ) => {
    const id = Math.random().toString(36).slice(2, 8)
    dispatch(openRunTerminal(id, pipeline, input, folder, runName, selection))
  }

  const shell = (
    // The Home cards' state, and the timer that refreshes them whatever page shows.
    <HomeCardsProvider>
      <div className="shell">
        <div className="shell-body">
          <Rail state={state} dispatch={dispatch} />
          {state.panelOpen && <SidePanel state={state} dispatch={dispatch} />}
          <main className="main">
            {sidebar === 'changes' && (
              <ChangesToggle
                open={sidebarOpen}
                count={fileCount(changes.state)}
                onToggle={() => dispatch({ type: 'toggleChanges' })}
              />
            )}
            {sidebar === 'outline' && (
              <ChangesToggle
                open={sidebarOpen}
                count={noteComments.length}
                onToggle={() => dispatch({ type: 'toggleChanges' })}
                label="Show or hide the outline"
                counted={noteComments.length === 1 ? 'comment' : 'comments'}
              />
            )}
            <TabBar state={state} dispatch={dispatch} waiting={waiting} />
            {missingWorkDir && (
              <div className="banner" role="status">
                <span>
                  There is no home directory to keep Synapse's working files in, so runs leave no
                  record. Set a work directory.
                </span>
                <button
                  className="banner-button"
                  onClick={() =>
                    dispatch({ type: 'openPage', page: { kind: 'settings', section: 'general' } })
                  }
                >
                  Set work directory
                </button>
              </div>
            )}
            <div className="content" role="tabpanel">
              {/* A session goes on while another tab shows, so the terminals stay mounted. */}
              {state.terminals.some((t) => t.kind !== 'Pipeline') && (
                <TerminalsPage
                  sessions={state.terminals}
                  activeId={state.activeTerminal}
                  visible={active?.page.kind === 'terminals'}
                  waiting={waiting}
                  onSelect={(id) => dispatch({ type: 'selectTerminal', id })}
                  onClose={(id) => {
                    // Its review goes with it.
                    clearReview(id)
                    dispatch({ type: 'closeTerminal', id })
                  }}
                  onResume={(id, conversation) => {
                    const newId = Math.random().toString(36).slice(2, 8)
                    // The name the person gave the tab stays with it.
                    const name = state.terminals.find((t) => t.id === id)?.name
                    if (name !== undefined) storeName(newId, name)
                    clearReview(id)
                    dispatch({ type: 'resumeTerminal', id, newId, resume: conversation })
                  }}
                  onEnded={endTerminal}
                  onClaimed={(id) => dispatch({ type: 'terminalClaimed', id })}
                  onRename={(id, name) => {
                    storeName(id, name)
                    dispatch({ type: 'renameTerminal', id, name })
                  }}
                  onMove={(id, to) => dispatch({ type: 'moveTerminal', id, to })}
                  onRun={(id, executionId) => dispatch({ type: 'terminalRun', id, executionId })}
                  onNew={() =>
                    dispatch({
                      type: 'openTerminal',
                      kind: 'Shell',
                      cwd: '',
                      id: Math.random().toString(36).slice(2, 8),
                    })
                  }
                />
              )}
              {/* A run's session starts while its page says "Starting", so its view is mounted out
                of sight until the run is named; the page of the run takes it from there. */}
              {state.terminals
                .filter((t) => t.kind === 'Pipeline' && t.executionId === undefined)
                .map((session) => (
                  <div key={session.id} hidden>
                    <TerminalView
                      session={session}
                      visible={false}
                      onClose={() => {
                        clearReview(session.id)
                        dispatch({ type: 'closeTerminal', id: session.id })
                      }}
                      onEnded={(failure) => endTerminal(session.id, failure)}
                      onClaimed={() => dispatch({ type: 'terminalClaimed', id: session.id })}
                      onRun={(executionId) =>
                        dispatch({ type: 'terminalRun', id: session.id, executionId })
                      }
                      waitingFor={null}
                    />
                  </div>
                ))}
              {/* Every open tab keeps its page mounted, so what was typed and any agent it started stay
                until the tab is closed; the pages of the tabs that are not showing are hidden. */}
              {state.tabs
                .filter((tab) => tab.page.kind !== 'terminals')
                .map((tab) => (
                  <div key={tab.id} className="page-slot" hidden={tab.id !== state.activeId}>
                    <PageVisibleProvider visible={tab.id === state.activeId}>
                      <PageView
                        page={tab.page}
                        onOpen={(page) => dispatch({ type: 'openPage', page })}
                        terminals={state.terminals}
                        waiting={waiting}
                        onStopTerminal={(session) => {
                          clearReview(session)
                          dispatch({ type: 'closeTerminal', id: session })
                        }}
                        onTerminalEnded={endTerminal}
                        onTerminalClaimed={(session) =>
                          dispatch({ type: 'terminalClaimed', id: session })
                        }
                        onTerminalRun={(session, executionId) =>
                          dispatch({ type: 'terminalRun', id: session, executionId })
                        }
                        onAttachTerminal={(session, executionId) =>
                          dispatch({ type: 'attachTerminal', id: session, executionId })
                        }
                        onReturnTerminal={(session) =>
                          dispatch({ type: 'returnTerminal', id: session })
                        }
                        onExecutionsRemoved={(ids) => dispatch({ type: 'executionsRemoved', ids })}
                        restarts={state.restarts}
                        onRestartChange={(id, restart) =>
                          dispatch({ type: 'setRestart', id, restart })
                        }
                        brainMarked={state.brainMarked}
                        onMarkBrainEntry={(address) =>
                          dispatch({ type: 'markBrainEntry', address })
                        }
                        onDismissRun={(session) => {
                          clearReview(session)
                          dispatch({ type: 'closeTerminal', id: session })
                          dispatch({ type: 'closeTab', id: `run-starting:${session}` })
                        }}
                        onSelectTerminal={(id) => {
                          dispatch({ type: 'openPage', page: { kind: 'terminals' } })
                          dispatch({ type: 'selectTerminal', id })
                        }}
                        onStartTerminal={(kind) =>
                          dispatch({
                            type: 'openTerminal',
                            kind,
                            cwd:
                              config.status === 'ready' ? (config.config.terminalFolder ?? '') : '',
                            id: Math.random().toString(36).slice(2, 8),
                          })
                        }
                        onStartIn={(kind, cwd, resume) =>
                          dispatch({
                            type: 'openTerminal',
                            kind,
                            cwd,
                            ...(resume === undefined ? {} : { resume }),
                            id: Math.random().toString(36).slice(2, 8),
                          })
                        }
                        onStartRun={startRun}
                        onRunCommand={(command, title) =>
                          dispatch({
                            type: 'openTerminal',
                            kind: 'Shell',
                            cwd:
                              config.status === 'ready' ? (config.config.terminalFolder ?? '') : '',
                            command,
                            title,
                            id: Math.random().toString(36).slice(2, 8),
                          })
                        }
                        onCreated={(page) =>
                          dispatch({ type: 'definitionCreated', closeId: tab.id, page })
                        }
                        onChanged={() => dispatch({ type: 'definitionsChanged' })}
                        onCancel={() => dispatch({ type: 'closeTab', id: tab.id })}
                      />
                    </PageVisibleProvider>
                  </div>
                ))}
            </div>
          </main>
          {sidebarOpen && notePath !== null && <OutlineSidebar path={notePath} />}
          {sidebarOpen && sidebar === 'changes' && (
            <ChangesSidebar
              state={changes.state}
              onRefresh={changes.refresh}
              focusFile={state.changesFile}
              comments={session}
              folders={folders}
              shut={{
                items: owner === null ? [] : (state.changesShut[owner] ?? []),
                onToggle: (item) =>
                  owner !== null && dispatch({ type: 'toggleChangesShut', owner, item }),
              }}
              chosen={{
                files: owner === null ? {} : (state.changesChosen[owner] ?? {}),
                onChoose: (scope, choice) =>
                  owner !== null && dispatch({ type: 'chooseChangesFile', owner, scope, choice }),
              }}
              activity={
                session === null
                  ? null
                  : {
                      session,
                      kinds: state.activityKinds[session] ?? [],
                      onKinds: (kinds) => dispatch({ type: 'setActivityKinds', session, kinds }),
                      file: state.activityFiles[session] ?? null,
                      onFile: (file) => dispatch({ type: 'setActivityFile', session, file }),
                    }
              }
              runActivity={
                changesSource?.kind === 'run'
                  ? {
                      executionId: changesSource.executionId,
                      records: changesSource.records,
                      onShowChange: (path) => dispatch({ type: 'showChanges', path }),
                      onOpenRun: (id) =>
                        dispatch({
                          type: 'openPage',
                          page: { kind: 'execution', id, records: changesSource.records },
                        }),
                      onOpenInTerminal: (executionId, title) =>
                        dispatch({
                          type: 'attachRunTerminal',
                          id: Math.random().toString(36).slice(2, 8),
                          executionId,
                          title,
                        }),
                    }
                  : null
              }
              tabs={
                owner === null
                  ? null
                  : {
                      tab: changesTab,
                      onTab: (tab) => dispatch({ type: 'setChangesTab', owner, tab }),
                    }
              }
              code={
                session === null
                  ? null
                  : {
                      state: codeIndexes.state,
                      works: kept === null ? null : worksIn(kept),
                      onReadAgain: codeIndexes.readAgain,
                      onRefreshIndex: codeIndexes.refreshIndex,
                    }
              }
              git={
                owner === null || saved
                  ? null
                  : {
                      list: commits.list,
                      view: commits.view,
                      commit: gitCommit,
                      readFile: commits.readFile,
                      imageFiles: commits.imageFiles,
                      onCommit: (commit) => dispatch({ type: 'setGitCommit', owner, commit }),
                      query: gitQuery,
                      searchKey: `${owner}|${folders?.chosen ?? ''}`,
                      onSearch: (query) => dispatch({ type: 'setGitQuery', owner, query }),
                      onLoadMore: commits.loadMore,
                      onRefresh: commits.refresh,
                      loadBranches: commits.loadBranches,
                    }
              }
            />
          )}
        </div>
        {/* The run dialog opened from the definitions list or by a link, over whatever page shows. */}
        {state.runDialog !== null && (
          <RunDialogHost
            key={state.runDialog.opening}
            pipeline={state.runDialog.pipeline}
            link={state.runDialog.prefill}
            page={active?.page}
            terminals={state.terminals}
            activeTerminal={state.activeTerminal}
            onClose={() => dispatch({ type: 'closeRunDialog' })}
            // A run without a terminal needs nothing from the person now: the page that shows
            // stays, and the run is in the Executions list.
            onStarted={() => dispatch({ type: 'closeRunDialog' })}
            onStartInteractive={(input, folder, runName, selection) => {
              const pipeline = state.runDialog?.pipeline
              dispatch({ type: 'closeRunDialog' })
              if (pipeline !== undefined) startRun(pipeline, input, folder, runName, selection)
            }}
          />
        )}
        {links.message !== null && (
          <LinkDialog message={links.message} onShow={links.show} onClose={links.dismiss} />
        )}
        <StatusBar />
      </div>
    </HomeCardsProvider>
  )
  const brainShown =
    (state.panelOpen && state.section === 'brain') ||
    active?.page.kind === 'brain-entry' ||
    active?.page.kind === 'brain-map' ||
    active?.page.kind === 'personality'
  return <BrainProvider listShown={brainShown}>{shell}</BrainProvider>
}
