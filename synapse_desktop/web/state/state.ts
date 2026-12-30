// The shell's state: which section is selected, whether the side panel is open
// and which pages are open in tabs. Pure, so it is tested without a browser.

import type { ActionKind } from '../domain/activity.ts'
import type { RunSelection, TerminalInfo } from '../../shared/transport.ts'
import type { RunPrefill } from '../domain/app-link.ts'
import { titleOf } from '../domain/notes.ts'
import { clampIndex } from '../domain/tabs.ts'

// The sections of the rail.
export type RailSection = 'definitions' | 'executions' | 'vault' | 'brain' | 'docs' | 'settings'

// The kinds of definition that have pages.
export type DefinitionKind = 'pipeline' | 'system' | 'agent' | 'prompt'

// The terminals, without the ended ones of a run that has a live one: its page shows that one.
function withoutReplaced(terminals: TerminalSession[]): TerminalSession[] {
  const live = new Set(
    terminals.filter((t) => t.kind === 'Pipeline' && t.ended !== true).map((t) => t.executionId),
  )
  return terminals.filter(
    (t) =>
      !(
        t.kind === 'Pipeline' &&
        t.ended === true &&
        t.executionId !== undefined &&
        live.has(t.executionId)
      ),
  )
}

// The record without the entry of `key`.
function without<T>(record: Record<string, T>, key: string): Record<string, T> {
  return Object.fromEntries(Object.entries(record).filter(([name]) => name !== key))
}

// The tabs of the Changes sidebar for a terminal session: its changes, the commits of a
// repository's branch, and what its harness did.
export type ChangesTab = 'changes' | 'git' | 'code' | 'activity'

export const DEFINITION_KINDS: readonly DefinitionKind[] = ['pipeline', 'system', 'agent', 'prompt']

export const DEFINITION_LABELS: Record<DefinitionKind, { singular: string; plural: string }> = {
  pipeline: { singular: 'pipeline', plural: 'Pipelines' },
  system: { singular: 'system', plural: 'Systems' },
  agent: { singular: 'agent', plural: 'Agents' },
  prompt: { singular: 'prompt', plural: 'Prompts' },
}

// The categories of the settings, each with a page of its own.
export type SettingsSection =
  | 'general'
  | 'home'
  | 'vault'
  | 'conventions'
  | 'graph'
  | 'brain'
  | 'environment'
  | 'integrations'
  | 'terminals'

export const SETTINGS_SECTIONS: readonly {
  section: SettingsSection
  label: string
  about: string
}[] = [
  {
    section: 'general',
    label: 'General',
    about: 'Work directory, default harness, definition folders',
  },
  { section: 'home', label: 'Home', about: 'Home cards and how often pipeline cards refresh' },
  { section: 'vault', label: 'Vault', about: 'The vault and how it is kept' },
  {
    section: 'conventions',
    label: 'Conventions',
    about: 'Projects, tags, stopwords and the code graph\u2019s rules',
  },
  { section: 'graph', label: 'Code graph', about: 'Grammars, authoring and staleness checks' },
  {
    section: 'brain',
    label: 'Brain',
    about: 'What Synapse remembers by itself, and which parts of it run.',
  },
  { section: 'environment', label: 'Environment', about: 'Variables for what the app runs' },
  {
    section: 'integrations',
    label: 'Integrations',
    about: 'Synapse in Claude Code, Codex and OpenCode',
  },
  { section: 'terminals', label: 'Terminals', about: 'Where a new shell starts' },
]

// A session in the terminals: a shell, a harness, or an interactive run of a pipeline.
export type TerminalKind = 'Shell' | 'Pipeline' | 'Claude' | 'Codex' | 'Opencode'

export const TERMINAL_LABELS: Record<TerminalKind, string> = {
  Shell: 'Shell',
  Pipeline: 'Run',
  Claude: 'Claude Code',
  Codex: 'Codex',
  Opencode: 'OpenCode',
}

// One session in a terminal: a login shell, or a harness started directly.
export interface TerminalSession {
  id: string
  kind: TerminalKind
  title: string
  // Where it was started; empty for the home folder.
  cwd: string
  // A line to run in it as soon as it starts, when it was opened to run one.
  command?: string
  // The id of a session of the harness that it continues.
  resume?: string
  // The pipeline an interactive run is of, the input it was started with, and its name.
  pipeline?: string
  input?: unknown
  runName?: string
  // The harness, model and effort every step of the run uses.
  selection?: RunSelection
  // The id of the run it started, once the server has said.
  executionId?: string
  // It opens the waiting session of the run `executionId`, which was started without a terminal.
  attachRun?: boolean
  // Set when its program has ended, which leaves the tab for the person to read and close.
  ended?: boolean
  // Why the host did not start or lost its program, when it said why.
  failure?: string
  // The host holds the session already: it is attached to, and none is started.
  attach?: boolean
  // The name the person gave it, shown instead of its title.
  name?: string
  // The run whose page shows it, when that is a child run of the run it started; absent, the
  // page of the run it started shows it.
  holder?: string
}

// What a session's tab and lists show: the name it was given, else its title.
export function terminalName(session: TerminalSession): string {
  return session.name ?? session.title
}

// An interactive run whose program is still going.
export function isLiveRun(session: TerminalSession): boolean {
  return session.kind === 'Pipeline' && session.ended !== true
}

// What a tab shows.
export type Page =
  // The page the app opens on: what needs attention, and where things stand.
  | { kind: 'home' }
  | { kind: 'settings'; section: SettingsSection }
  | { kind: 'create'; definition: DefinitionKind }
  // Describing a note for an agent to write into the vault.
  // With a schema, the note declares that schema; else it is one of the three kinds.
  | { kind: 'new-note'; schema?: string }
  // A definition's .synapse file.
  | { kind: 'definition'; definition: DefinitionKind; name: string; path: string }
  // `records` is the records folder of the Home card whose run it is; none for a run recorded in the
  // work directory.
  | { kind: 'execution'; id: string; records?: string }
  // An interactive run that has started and is not named yet; it gives way to its execution page.
  | { kind: 'run-starting'; session: string }
  // A note of the vault, by its path.
  | { kind: 'note'; path: string }
  // A view or a report of the vault, by its id.
  | { kind: 'view'; id: string }
  | { kind: 'report'; id: string }
  // Writing a new view or report of the vault, by hand or with an agent.
  | { kind: 'new-view'; view: 'view' | 'report' }
  // A note schema, shipped or the vault's own, by its id (`task-note/v1`).
  | { kind: 'schema'; id: string }
  // Writing a new note schema into the vault.
  | { kind: 'new-schema' }
  // An entry of the brain, by its id; the title is its line in the list when it was opened.
  | { kind: 'brain-entry'; id: string; title: string }
  // The map of the brain.
  | { kind: 'brain-map' }
  // The personality of the brain, and how it came to be.
  | { kind: 'personality' }
  // The documentation, at the page with this repository path; none for its first page. A heading
  // is the id of the one the page is shown from.
  | { kind: 'docs'; path?: string; heading?: string }
  // The terminals: one page with a tab for each session.
  | { kind: 'terminals' }
  // Where a shell, or a harness in a folder it works in, is started.
  | { kind: 'launch' }

// An open tab.
export interface Tab {
  id: string
  page: Page
}

// A file chosen in a list of changed files, and the key of what the list showed when it was chosen:
// once the list shows something else, the choice no longer counts.
export interface ChosenFile {
  key: string
  path: string
}

// The state of the app's frame: tabs, panels and what each shows.
export interface ShellState {
  section: RailSection
  panelOpen: boolean
  // The tabs whose sidebar on the right is open, by id. A tab's is shut until it is opened.
  sidebarsOpen: string[]
  // The file, by the whole path an activity names it with, that the sidebar was asked to show.
  changesFile: string | null
  // The sidebar tab shown for a terminal session or a run, by its id, where the person has chosen
  // one.
  changesTabs: Record<string, ChangesTab>
  // The commit the Git tab of a session or a run shows, by its hash; none is the list of commits.
  gitCommits: Record<string, string | null>
  // What the Git tab of a session or a run searches its commits for; none or empty is no search.
  gitQueries: Record<string, string>
  // The kinds of action each session's Activity tab shows; none is all.
  activityKinds: Record<string, ActionKind[]>
  // The file each session's Activity tab shows the actions on; none is every file.
  activityFiles: Record<string, string | null>
  // The repositories and folders shut in the sidebar's lists of files, by the id of the session or
  // the run whose they are; none is all open.
  changesShut: Record<string, string[]>
  // The file chosen in each list of the Changes sidebar, by owner and then by the list's scope, with
  // the key it was chosen under. Kept here so that it stays when the list is taken off the screen.
  changesChosen: Record<string, Record<string, ChosenFile>>
  definitionKind: DefinitionKind
  tabs: Tab[]
  activeId: string | null
  // Changes when a definition is made, so that the lists are read again.
  reloadToken: number
  terminals: TerminalSession[]
  activeTerminal: string | null
  // How many sessions were opened, so that no two have the same title.
  terminalsOpened: number
  // The run dialog that is open over the page; none when it is shut.
  runDialog: OpenRunDialog | null
  // How many run dialogs were opened, so that each opening has a number of its own.
  runDialogsOpened: number
  // The restarts asked for, by the id of the run. They are kept here, so that a start under way and
  // why one failed outlive the page and the panel that asked.
  restarts: Record<string, Restart>
  // The entry of the brain that is marked on the map and in the panel, by its address.
  brainMarked: string | null
}

// The run dialog of a pipeline, by the pipeline's name. `opening` tells one opening from the next,
// also for the same pipeline; `prefill` is what a link fills it in with.
export interface OpenRunDialog {
  pipeline: string
  opening: number
  prefill?: RunPrefill
}

// Where restarting a run has got to. Only a row of the Executions sidebar asks before it starts, and
// only for a start asked for there does the question stay while it is under way.
export type Restart =
  | { step: 'confirm' }
  | { step: 'starting'; from: 'page' | 'row' }
  | { step: 'failed'; error: string }

export const initialState: ShellState = {
  section: 'definitions',
  panelOpen: true,
  sidebarsOpen: [],
  changesFile: null,
  changesTabs: {},
  gitCommits: {},
  gitQueries: {},
  activityKinds: {},
  activityFiles: {},
  changesShut: {},
  changesChosen: {},
  definitionKind: 'pipeline',
  tabs: [],
  activeId: null,
  reloadToken: 0,
  terminals: [],
  activeTerminal: null,
  terminalsOpened: 0,
  runDialog: null,
  runDialogsOpened: 0,
  restarts: {},
  brainMarked: null,
}

// The state the app starts in: the home page open.
export const startState: ShellState = {
  ...initialState,
  tabs: [{ id: 'home', page: { kind: 'home' } }],
  activeId: 'home',
}

// The changes that can be made to the frame's state.
export type Action =
  | { type: 'selectSection'; section: RailSection }
  | { type: 'togglePanel' }
  // The panel is put open or shut, as the width of the window asks.
  | { type: 'setPanel'; open: boolean }
  | { type: 'toggleChanges' }
  | { type: 'setChangesTab'; owner: string; tab: ChangesTab }
  // A commit of a session's or a run's Git tab is shown, or, with none, its list.
  | { type: 'setGitCommit'; owner: string; commit: string | null }
  // The commits of a session's or a run's Git tab are searched for a text; empty ends the search.
  | { type: 'setGitQuery'; owner: string; query: string }
  | { type: 'setActivityKinds'; session: string; kinds: ActionKind[] }
  | { type: 'setActivityFile'; session: string; file: string | null }
  // A repository or a folder of a session's or a run's lists is shut, or opened again.
  | { type: 'toggleChangesShut'; owner: string; item: string }
  | { type: 'chooseChangesFile'; owner: string; scope: string; choice: ChosenFile }
  | { type: 'showChanges'; path?: string }
  | { type: 'selectDefinitionKind'; kind: DefinitionKind }
  | { type: 'openPage'; page: Page }
  // The rail's button of the documentation: its tab comes to show, with the panel on its table of
  // contents. Choosing it while both show hides the panel.
  | { type: 'openDocs' }
  | { type: 'activateTab'; id: string }
  | { type: 'closeTab'; id: string }
  // The records of these runs were deleted: the tabs of their execution pages close.
  | { type: 'executionsRemoved'; ids: string[] }
  // A session is added to the terminals page, which shows with it selected.
  | {
      type: 'openTerminal'
      kind: TerminalKind
      cwd: string
      id: string
      // A line to run in it, and the name its tab has instead of `Shell 2`.
      command?: string
      title?: string
      // A session of the harness that it continues.
      resume?: string
      // An interactive run of this pipeline, given this input and this name.
      pipeline?: string
      input?: unknown
      runName?: string
      selection?: RunSelection
    }
  // Sessions the host held when the page began, which are attached to.
  | { type: 'adoptTerminals'; sessions: TerminalInfo[] }
  // A session the host started by itself, such as an agent's interactive run.
  | { type: 'announcedTerminal'; session: TerminalInfo }
  | { type: 'selectTerminal'; id: string }
  // The run a pipeline terminal started has this id.
  | { type: 'terminalRun'; id: string; executionId: string }
  // A run without a terminal that waits is opened in one, on its own page.
  | { type: 'attachRunTerminal'; id: string; executionId: string; title: string }
  // The program of a session ended.
  | { type: 'terminalEnded'; id: string; failure?: string }
  // An ended harness session gives its tab, in its place, to a new session `newId` that resumes
  // the conversation `resume` in the same folder.
  | { type: 'resumeTerminal'; id: string; newId: string; resume: string }
  // The host holds the session now: a view that is made again for it attaches, and starts none.
  | { type: 'terminalClaimed'; id: string }
  // The page of a child run of the session's run takes the terminal, or gives it back.
  | { type: 'attachTerminal'; id: string; executionId: string }
  | { type: 'returnTerminal'; id: string }
  // The person named a session; a blank name gives it back its title.
  | { type: 'renameTerminal'; id: string; name: string }
  // A tab is put at `to`, its index in the list of tabs once it is taken out. The Home tab stays
  // first, and nothing goes before it.
  | { type: 'moveTab'; id: string; to: number }
  // A shell tab is put at `to`, its index in the list of terminals once it is taken out.
  | { type: 'moveTerminal'; id: string; to: number }
  | { type: 'closeTerminal'; id: string }
  // A definition was changed: the lists are read again.
  | { type: 'definitionsChanged' }
  // A definition was made in the tab closeId: that tab gives way to its page.
  | { type: 'definitionCreated'; closeId: string; page: Page }
  // The run dialog of a pipeline opens over the page that is showing, in place of any other.
  | { type: 'openRunDialog'; pipeline: string; prefill?: RunPrefill }
  | { type: 'closeRunDialog' }
  // How far the restart of a run has got; with none, there is no restart of it.
  | { type: 'setRestart'; id: string; restart: Restart | null }
  // An entry of the brain is marked, by its address; with none, the mark is taken away.
  | { type: 'markBrainEntry'; address: string | null }

// Opens the terminal of an interactive run of a pipeline, in `folder`.
export function openRunTerminal(
  id: string,
  pipeline: string,
  input: unknown,
  folder: string,
  runName?: string,
  selection?: RunSelection,
): Action {
  return {
    type: 'openTerminal',
    kind: 'Pipeline',
    id,
    cwd: folder,
    title: pipeline,
    pipeline,
    ...(input === undefined ? {} : { input }),
    ...(runName === undefined ? {} : { runName }),
    ...(selection === undefined ? {} : { selection }),
  }
}

// The id of a page's tab: the same page has the same id, so it opens once.
export function pageId(page: Page): string {
  switch (page.kind) {
    case 'home':
      return 'home'
    case 'settings':
      return `settings:${page.section}`
    case 'create':
      return `create:${page.definition}`
    case 'new-note':
      return page.schema === undefined ? 'new-note' : `new-note:${page.schema}`
    case 'definition':
      return `definition:${page.definition}:${page.name}`
    case 'execution':
      return `execution:${page.id}`
    case 'run-starting':
      return `run-starting:${page.session}`
    case 'note':
      return `note:${page.path}`
    case 'view':
      return `view:${page.id}`
    case 'report':
      return `report:${page.id}`
    case 'new-view':
      return `new-view:${page.view}`
    case 'schema':
      return `schema:${page.id}`
    case 'new-schema':
      return 'new-schema'
    case 'brain-entry':
      return `brain-entry:${page.id}`
    case 'brain-map':
      return 'brain-map'
    case 'personality':
      return 'personality'
    case 'docs':
      return 'docs'
    case 'terminals':
      return 'terminals'
    case 'launch':
      return 'launch'
  }
}

// The title on a page's tab.
export function pageTitle(page: Page): string {
  switch (page.kind) {
    case 'home':
      return 'Home'
    case 'settings':
      return `${SETTINGS_SECTIONS.find((s) => s.section === page.section)?.label ?? 'Settings'} settings`
    case 'create':
      return `New ${DEFINITION_LABELS[page.definition].singular}`
    case 'new-note':
      return page.schema === undefined ? 'New note' : `New ${page.schema} note`
    case 'definition':
      return page.name
    case 'execution':
      return page.id
    // The tab shows the session's pipeline instead: see `tabTitle`.
    case 'run-starting':
      return 'Starting run'
    case 'note':
      return titleOf(page.path)
    case 'view':
    case 'report':
      return page.id
    case 'new-view':
      return `New ${page.view}`
    case 'schema':
      return page.id
    case 'new-schema':
      return 'New schema'
    case 'brain-entry':
      return page.title
    case 'brain-map':
      return 'Brain'
    case 'personality':
      return 'Personality'
    case 'docs':
      return 'Documentation'
    case 'terminals':
      return 'Terminals'
    case 'launch':
      return 'New terminal'
  }
}

// What a tab is called: a page's title, except that a run that is starting is called after its
// pipeline, and a run that has a name is called by it.
export function tabTitle(
  page: Page,
  terminals: readonly TerminalSession[],
  runNames: ReadonlyMap<string, string> = new Map(),
): string {
  if (page.kind === 'execution') return runNames.get(page.id) ?? pageTitle(page)
  if (page.kind !== 'run-starting') return pageTitle(page)
  const session = terminals.find((t) => t.id === page.session)
  return session === undefined ? pageTitle(page) : (session.pipeline ?? terminalName(session))
}

// The section of the rail a page belongs to, when it belongs to one: the notes are in the vault,
// the map of the brain, an entry of it and the personality are in the brain, the runs are
// executions, a definition is a definition of its kind. The pages of the rail's own buttons, above
// its divider, belong to no section.
export function sectionOf(page: Page): { section: RailSection; kind?: DefinitionKind } | null {
  switch (page.kind) {
    case 'note':
    case 'new-note':
    case 'view':
    case 'report':
    case 'new-view':
    case 'schema':
    case 'new-schema':
      return { section: 'vault' }
    case 'brain-entry':
    case 'brain-map':
    case 'personality':
      return { section: 'brain' }
    case 'docs':
      return { section: 'docs' }
    case 'execution':
      return { section: 'executions' }
    case 'definition':
    case 'create':
      return { section: 'definitions', kind: page.definition }
    case 'settings':
      return { section: 'settings' }
    default:
      return null
  }
}

// What the sidebar on the right shows beside a page: the changes of its terminal session or run,
// or the outline of its note. A page with neither has no sidebar.
export function sidebarOf(page: Page): 'changes' | 'outline' | null {
  switch (page.kind) {
    case 'terminals':
    case 'execution':
      return 'changes'
    case 'note':
      return 'outline'
    default:
      return null
  }
}

// The side panel follows the page that is showing: when another page comes to show, by being
// opened, chosen or taken over from a closed one, the panel is on the section of that page. Whether
// the panel is open is the person's.
export function reduce(state: ShellState, action: Action): ShellState {
  const next = step(state, action)
  if (next.activeId === state.activeId) return next
  const page = next.tabs.find((t) => t.id === next.activeId)?.page
  const where = page === undefined ? null : sectionOf(page)
  if (where === null) return next
  const kind = where.kind ?? next.definitionKind
  return where.section === next.section && kind === next.definitionKind
    ? next
    : { ...next, section: where.section, definitionKind: kind }
}

function step(state: ShellState, action: Action): ShellState {
  switch (action.type) {
    case 'selectSection':
      // Choosing the section that is already showing hides the panel.
      if (state.section === action.section && state.panelOpen) return { ...state, panelOpen: false }
      return { ...state, section: action.section, panelOpen: true }

    case 'togglePanel':
      return { ...state, panelOpen: !state.panelOpen }

    case 'toggleChanges': {
      const id = state.activeId
      if (id === null) return state
      return {
        ...state,
        sidebarsOpen: state.sidebarsOpen.includes(id)
          ? state.sidebarsOpen.filter((one) => one !== id)
          : [...state.sidebarsOpen, id],
      }
    }

    case 'setChangesTab':
      return { ...state, changesTabs: { ...state.changesTabs, [action.owner]: action.tab } }

    case 'setGitCommit':
      return { ...state, gitCommits: { ...state.gitCommits, [action.owner]: action.commit } }

    case 'setGitQuery':
      return { ...state, gitQueries: { ...state.gitQueries, [action.owner]: action.query } }

    case 'setActivityKinds':
      return {
        ...state,
        activityKinds: { ...state.activityKinds, [action.session]: action.kinds },
      }

    case 'setActivityFile':
      return {
        ...state,
        activityFiles: { ...state.activityFiles, [action.session]: action.file },
      }

    case 'chooseChangesFile': {
      const chosen = { ...state.changesChosen[action.owner], [action.scope]: action.choice }
      return { ...state, changesChosen: { ...state.changesChosen, [action.owner]: chosen } }
    }

    case 'toggleChangesShut': {
      const shut = state.changesShut[action.owner] ?? []
      const next = shut.includes(action.item)
        ? shut.filter((one) => one !== action.item)
        : [...shut, action.item]
      return { ...state, changesShut: { ...state.changesShut, [action.owner]: next } }
    }

    case 'showChanges': {
      const id = state.activeId
      const page = state.tabs.find((t) => t.id === id)?.page
      return {
        ...state,
        // A run's page asks from its Activity, so its sidebar comes to its changes.
        changesTabs:
          page?.kind === 'execution' ? without(state.changesTabs, page.id) : state.changesTabs,
        sidebarsOpen:
          id === null || state.sidebarsOpen.includes(id)
            ? state.sidebarsOpen
            : [...state.sidebarsOpen, id],
        changesFile: action.path ?? null,
      }
    }

    case 'setPanel':
      return state.panelOpen === action.open ? state : { ...state, panelOpen: action.open }

    case 'selectDefinitionKind':
      return { ...state, definitionKind: action.kind }

    case 'openPage': {
      const id = pageId(action.page)
      // The documentation has one tab, which goes to the page asked for.
      const moves = action.page.kind === 'docs' && action.page.path !== undefined
      const tabs = !state.tabs.some((t) => t.id === id)
        ? [...state.tabs, { id, page: action.page }]
        : moves
          ? state.tabs.map((t) => (t.id === id ? { id, page: action.page } : t))
          : state.tabs
      return { ...state, tabs, activeId: id }
    }

    case 'openDocs': {
      if (state.activeId === 'docs' && state.section === 'docs' && state.panelOpen) {
        return { ...state, panelOpen: false }
      }
      const opened = step(state, { type: 'openPage', page: { kind: 'docs' } })
      return { ...opened, section: 'docs', panelOpen: true }
    }

    case 'activateTab':
      return state.tabs.some((t) => t.id === action.id) ? { ...state, activeId: action.id } : state

    case 'openTerminal': {
      const opened = state.terminalsOpened + 1
      const session: TerminalSession = {
        id: action.id,
        kind: action.kind,
        title: action.title ?? `${TERMINAL_LABELS[action.kind]} ${opened}`,
        cwd: action.cwd,
        ...(action.command === undefined ? {} : { command: action.command }),
        ...(action.resume === undefined ? {} : { resume: action.resume }),
        ...(action.pipeline === undefined ? {} : { pipeline: action.pipeline }),
        ...(action.input === undefined ? {} : { input: action.input }),
        ...(action.runName === undefined ? {} : { runName: action.runName }),
        ...(action.selection === undefined ? {} : { selection: action.selection }),
      }
      // A run is shown on its own page, until it is named, and not among the terminals.
      if (action.kind === 'Pipeline') {
        return {
          ...reduce(state, {
            type: 'openPage',
            page: { kind: 'run-starting', session: session.id },
          }),
          terminals: [...state.terminals, session],
          terminalsOpened: opened,
        }
      }
      return {
        ...reduce(state, { type: 'openPage', page: { kind: 'terminals' } }),
        terminals: [...state.terminals, session],
        activeTerminal: session.id,
        terminalsOpened: opened,
      }
    }

    case 'attachRunTerminal': {
      const mine = (t: TerminalSession) =>
        t.kind === 'Pipeline' && t.executionId === action.executionId
      if (state.terminals.some((t) => mine(t) && t.ended !== true)) return state
      // A terminal it was opened in before has ended: the page shows the new one.
      const session: TerminalSession = {
        id: action.id,
        kind: 'Pipeline',
        title: action.title,
        cwd: '',
        executionId: action.executionId,
        attachRun: true,
      }
      return {
        ...state,
        terminals: [...state.terminals.filter((t) => !mine(t)), session],
      }
    }

    case 'adoptTerminals': {
      const fresh = action.sessions.filter((s) => !state.terminals.some((t) => t.id === s.session))
      if (fresh.length === 0) return state
      const adopted: TerminalSession[] = fresh.map((s) => ({
        id: s.session,
        kind: s.kind,
        title: s.title,
        cwd: s.cwd,
        ...(s.pipeline === undefined ? {} : { pipeline: s.pipeline }),
        ...(s.executionId === undefined ? {} : { executionId: s.executionId }),
        ...(s.exited === null ? {} : { ended: true }),
        attach: true,
      }))
      // Their page is among the tabs, and the one that shows stays what it is.
      // A run's session is not among the terminals, so it brings no page and is not selected.
      const shells = adopted.filter((t) => t.kind !== 'Pipeline')
      const id = pageId({ kind: 'terminals' })
      return {
        ...state,
        tabs:
          shells.length === 0 || state.tabs.some((t) => t.id === id)
            ? state.tabs
            : [...state.tabs, { id, page: { kind: 'terminals' } }],
        terminals: withoutReplaced([...state.terminals, ...adopted]),
        activeTerminal: state.activeTerminal ?? shells[0]?.id ?? null,
        terminalsOpened: state.terminalsOpened + adopted.length,
      }
    }

    case 'announcedTerminal': {
      const { session } = action
      if (state.terminals.some((t) => t.id === session.session)) return state
      const run = session.executionId
      // A run that goes on again may still have the terminal it ended in, which this one replaces.
      const terminals = state.terminals.filter(
        (t) => !(run !== undefined && t.executionId === run && t.ended === true),
      )
      const adopted = reduce(
        { ...state, terminals },
        { type: 'adoptTerminals', sessions: [session] },
      )
      if (run === undefined) return adopted
      // The run gets a tab, and the page that shows stays what it is.
      const page: Page = { kind: 'execution', id: run }
      const id = pageId(page)
      return adopted.tabs.some((t) => t.id === id)
        ? adopted
        : { ...adopted, tabs: [...adopted.tabs, { id, page }] }
    }

    case 'terminalRun': {
      if (!state.terminals.some((t) => t.id === action.id && t.executionId === undefined)) {
        return state
      }
      const named: ShellState = {
        ...state,
        terminals: state.terminals.map((t) =>
          t.id === action.id ? { ...t, executionId: action.executionId } : t,
        ),
      }
      // Its page, if a tab shows it, becomes the page of the run, where it is.
      const startingId = pageId({ kind: 'run-starting', session: action.id })
      if (!state.tabs.some((t) => t.id === startingId)) return named
      const page: Page = { kind: 'execution', id: action.executionId }
      const id = pageId(page)
      const swapped = state.tabs.some((t) => t.id === id)
        ? state.tabs.filter((t) => t.id !== startingId)
        : state.tabs.map((t) => (t.id === startingId ? { id, page } : t))
      return {
        ...named,
        tabs: swapped,
        activeId: state.activeId === startingId ? id : state.activeId,
      }
    }

    case 'renameTerminal': {
      const session = state.terminals.find((t) => t.id === action.id)
      if (session === undefined) return state
      const name = action.name.trim()
      if ((session.name ?? '') === name) return state
      return {
        ...state,
        terminals: state.terminals.map((t) => {
          if (t.id !== action.id) return t
          if (name !== '') return { ...t, name }
          const unnamed = { ...t }
          delete unnamed.name
          return unnamed
        }),
      }
    }

    case 'terminalClaimed':
      return state.terminals.some((t) => t.id === action.id && t.attach !== true)
        ? {
            ...state,
            terminals: state.terminals.map((t) =>
              t.id === action.id ? { ...t, attach: true } : t,
            ),
          }
        : state

    case 'attachTerminal': {
      const session = state.terminals.find((t) => t.id === action.id)
      if (session === undefined) return state
      // The run the session started takes it back by having no holder.
      if (action.executionId === session.executionId) {
        return reduce(state, { type: 'returnTerminal', id: action.id })
      }
      if (session.holder === action.executionId) return state
      return {
        ...state,
        terminals: state.terminals.map((t) =>
          t.id === action.id ? { ...t, holder: action.executionId } : t,
        ),
      }
    }

    case 'returnTerminal': {
      if (!state.terminals.some((t) => t.id === action.id && t.holder !== undefined)) return state
      return {
        ...state,
        terminals: state.terminals.map((t) => {
          if (t.id !== action.id) return t
          const returned = { ...t }
          delete returned.holder
          return returned
        }),
      }
    }

    case 'terminalEnded': {
      if (!state.terminals.some((t) => t.id === action.id && t.ended !== true)) return state
      const reason = action.failure === undefined ? {} : { failure: action.failure }
      return {
        ...state,
        terminals: state.terminals.map((t) =>
          t.id === action.id ? { ...t, ended: true, ...reason } : t,
        ),
      }
    }

    case 'resumeTerminal': {
      const old = state.terminals.find((t) => t.id === action.id)
      if (old?.ended !== true || old.kind === 'Pipeline' || old.kind === 'Shell') return state
      const session: TerminalSession = {
        id: action.newId,
        kind: old.kind,
        title: old.title,
        cwd: old.cwd,
        resume: action.resume,
        ...(old.name === undefined ? {} : { name: old.name }),
      }
      // What the sidebar showed for the old session goes with it, as when its tab is closed.
      return {
        ...state,
        terminals: state.terminals.map((t) => (t.id === action.id ? session : t)),
        activeTerminal: state.activeTerminal === action.id ? action.newId : state.activeTerminal,
        changesTabs: without(state.changesTabs, action.id),
        gitCommits: without(state.gitCommits, action.id),
        gitQueries: without(state.gitQueries, action.id),
        activityKinds: without(state.activityKinds, action.id),
        activityFiles: without(state.activityFiles, action.id),
        changesShut: without(state.changesShut, action.id),
      }
    }

    case 'moveTab': {
      const from = state.tabs.findIndex((t) => t.id === action.id)
      const moved = state.tabs[from]
      if (moved === undefined || action.id === 'home') return state
      const ids = state.tabs.map((t) => t.id)
      const to = clampIndex(action.to, ids)
      if (to === from) return state
      const tabs = state.tabs.filter((t) => t.id !== action.id)
      tabs.splice(to, 0, moved)
      return { ...state, tabs }
    }

    case 'moveTerminal': {
      const from = state.terminals.findIndex((t) => t.id === action.id)
      if (from === -1) return state
      const to = Math.min(Math.max(action.to, 0), state.terminals.length - 1)
      if (to === from) return state
      const terminals = state.terminals.filter((t) => t.id !== action.id)
      terminals.splice(to, 0, state.terminals[from]!)
      return { ...state, terminals }
    }

    case 'selectTerminal':
      // A run's session is shown on the run's page, not selected among the terminals.
      return state.terminals.some((t) => t.id === action.id && t.kind !== 'Pipeline')
        ? { ...state, activeTerminal: action.id }
        : state

    case 'closeTerminal': {
      const index = state.terminals.findIndex((t) => t.id === action.id)
      if (index === -1) return state
      const terminals = state.terminals.filter((t) => t.id !== action.id)
      // The terminals page lists the sessions that are not runs.
      const shells = terminals.filter((t) => t.kind !== 'Pipeline')
      const activeTerminal =
        state.activeTerminal === action.id
          ? (shells[Math.min(index, shells.length - 1)]?.id ?? null)
          : state.activeTerminal
      // What its sidebar showed goes with it.
      const next = {
        ...state,
        terminals,
        activeTerminal,
        changesTabs: without(state.changesTabs, action.id),
        gitCommits: without(state.gitCommits, action.id),
        gitQueries: without(state.gitQueries, action.id),
        activityKinds: without(state.activityKinds, action.id),
        activityFiles: without(state.activityFiles, action.id),
        changesShut: without(state.changesShut, action.id),
        changesChosen: without(state.changesChosen, action.id),
      }
      // The page has nothing to show without a session.
      return shells.length === 0 ? reduce(next, { type: 'closeTab', id: 'terminals' }) : next
    }

    case 'definitionsChanged':
      return { ...state, reloadToken: state.reloadToken + 1 }

    case 'openRunDialog': {
      const opening = state.runDialogsOpened + 1
      const { pipeline, prefill } = action
      return {
        ...state,
        runDialog: { pipeline, opening, ...(prefill !== undefined && { prefill }) },
        runDialogsOpened: opening,
      }
    }

    case 'closeRunDialog':
      return { ...state, runDialog: null }

    case 'setRestart':
      return {
        ...state,
        restarts:
          action.restart === null
            ? without(state.restarts, action.id)
            : { ...state.restarts, [action.id]: action.restart },
      }

    case 'markBrainEntry':
      return { ...state, brainMarked: action.address }

    case 'definitionCreated': {
      const opened = reduce(reduce(state, { type: 'closeTab', id: action.closeId }), {
        type: 'openPage',
        page: action.page,
      })
      return { ...opened, reloadToken: state.reloadToken + 1 }
    }

    case 'executionsRemoved':
      // Each tab closes as closeTab closes it, so the active tab moves the same way.
      return action.ids.reduce(
        (next, id) => reduce(next, { type: 'closeTab', id: `execution:${id}` }),
        state,
      )

    case 'closeTab': {
      // A run that is starting has no other place: closing its page lets go of its session. The
      // session goes first, so that the tab is closed once, below.
      const closing = state.tabs.find((t) => t.id === action.id)?.page
      if (
        closing?.kind === 'run-starting' &&
        state.terminals.some((t) => t.id === closing.session)
      ) {
        return reduce(reduce(state, { type: 'closeTerminal', id: closing.session }), action)
      }
      // The Home tab is always there: there is a page to come back to, whatever else is closed.
      if (action.id === 'home') return state
      const index = state.tabs.findIndex((t) => t.id === action.id)
      if (index === -1) return state
      const tabs = state.tabs.filter((t) => t.id !== action.id)
      // Whether the tab's sidebar was open goes with it.
      const sidebarsOpen = state.sidebarsOpen.filter((id) => id !== action.id)
      // Closing the active tab moves to the one that took its place, else the last.
      const activeId =
        state.activeId === action.id
          ? (tabs[Math.min(index, tabs.length - 1)]?.id ?? null)
          : state.activeId
      // What the sidebar kept for a run goes with the run's page.
      if (closing?.kind === 'execution')
        return {
          ...state,
          tabs,
          activeId,
          sidebarsOpen,
          changesTabs: without(state.changesTabs, closing.id),
          gitCommits: without(state.gitCommits, closing.id),
          gitQueries: without(state.gitQueries, closing.id),
          changesShut: without(state.changesShut, closing.id),
          changesChosen: without(state.changesChosen, closing.id),
        }
      // The mark is the map's, and goes with it.
      if (action.id === 'brain-map') {
        return { ...state, tabs, activeId, sidebarsOpen, brainMarked: null }
      }
      // Closing the terminals page ends the sessions in it, except an interactive run that is going
      // on: closing the tab is not stopping the run, which stays where it can be shown again.
      if (action.id !== 'terminals') return { ...state, tabs, activeId, sidebarsOpen }
      const terminals = state.terminals.filter(isLiveRun)
      return {
        ...state,
        tabs,
        activeId,
        sidebarsOpen,
        terminals,
        activeTerminal: terminals.some((t) => t.id === state.activeTerminal)
          ? state.activeTerminal
          : (terminals.find((t) => t.kind !== 'Pipeline')?.id ?? null),
      }
    }
  }
}
