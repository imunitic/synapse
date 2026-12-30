// The contract between the UI and whatever gives it access to the machine: the
// local Node server in the web phase, Tauri commands later. The UI and the
// domain layer depend on this interface only.

import type { BrainMessage } from './brain.ts'
import type {
  ChangedFileBytes,
  BranchList,
  CommitLog,
  FolderChanges,
  FolderPosition,
  Snapshot,
} from './changes.ts'
import type { NoteStatus } from './messages.ts'
import type { TerminalInfo } from './terminal.ts'
import type { UsageEvent } from './usage.ts'

export type { TerminalInfo }

// Ends a watch or a subscription.
export type Unsubscribe = () => void

// A place whose changes can be watched.
export type WatchPlace = 'work' | 'definitions' | 'vault' | 'config'

// A coding agent the app runs.
export type Harness = 'Claude' | 'Codex' | 'Opencode'

// The harness, and optionally the model and effort, that one run uses for every step instead of
// what its definitions say. A model or an effort is only given with the harness it is for.
export interface RunSelection {
  harness: Harness
  model?: string
  effort?: string
}

// One entry of a folder.
export interface DirEntry {
  name: string
  isDir: boolean
  mtimeMs: number
}

// How the code index of the repository a folder is in stands. `namespace` is the index that can be
// read, `stamp` when it was built and of which commit (another text is another index), `root` the
// repository's top folder, `error` why the last refresh failed; each is null when there is nothing
// to say.
export interface CodeIndexState {
  folder: string
  state: 'none' | 'missing' | 'current' | 'behind' | 'running' | 'failed'
  namespace: string | null
  stamp: string | null
  root: string | null
  error: string | null
}

// The settings of the app.
export interface AppConfig {
  // Where runs keep their records; null until set.
  workDir: string | null
  // Directories of .synapse files besides the default one.
  definitionPaths: string[]
  defaultHarness: Harness | null
  // The model each harness is asked to use when nothing says another; none is its own default.
  defaultModels: Partial<Record<Harness, string>>
  // The effort each harness is asked for when nothing says another; none is its own default.
  defaultEfforts: Partial<Record<Harness, string>>
  // Variables set for every process the app starts, over those it was started
  // with.
  env: Record<string, string>
  // Vaults the app has switched to, newest first.
  recentVaults: string[]
  // Where a new terminal starts; the home folder without one.
  terminalFolder: string | null
  // The Home cards, in the order they show.
  homeCards: HomeCard[]
  // Where the Home cards show, in the wide section and in each column.
  homeLayout: HomeLayout
  // How the width of Home is shared between its two columns.
  homeColumns: HomeColumns
  // How often every Home card is refreshed while the app runs, in hours.
  homeRefreshHours: number
  // CSS font-family lists put before the built-in stack; null uses the built-in stack alone.
  appFont: string | null
  terminalFont: string | null
  // Sizes in pixels at a scale of 100.
  appFontSize: number
  terminalFontSize: number
  // A percentage that multiplies both sizes.
  fontScale: number
  // Whether the app shows a system notification when a run starts waiting for a person.
  notifyWhenWaiting: boolean
  // Whether the icon of the brain glows in the rail when the brain is used.
  brainGlow: boolean
}

// How a Home card shows its pipeline's result: rows of a list, counts, or the summary.
export interface HomeListView {
  layout: 'list'
  items: string // a `list` field of the result's data
  title: string // fields of an item
  subtitle?: string
  link?: string
  badge?: string
  tone?: string // a field of an item: good, bad, warn or neutral
  link2?: string // a field of an item: a second http(s) link
  link2Label?: string // 1 to 40 characters, required when link2 is set
  details?: string // a field of an item: longer text, shown folded under the row
  detailsLabel?: string // 1 to 40 characters, required when details is set
  group?: string
}
// One figure of a tiles card.
export interface HomeTile {
  field: string // an `integer` field of the data
  label: string
  tone?: string // a `string` field of the data: good, bad, warn or neutral
}
// A card that shows figures as tiles.
export interface HomeTilesView {
  layout: 'tiles'
  tiles: HomeTile[]
}
// A card that shows text.
export interface HomeTextView {
  layout: 'text' // the result's summary, as Markdown
}
// How a card shows the result of its run.
export type HomeView = HomeListView | HomeTilesView | HomeTextView

// Where the Home cards show: ids top to bottom, in the wide section and in each column.
export interface HomeLayout {
  wide: string[]
  left: string[]
  right: string[]
}

// How the width of Home is shared between the two columns.
export type HomeColumns = 'equal' | 'left-wider' | 'right-wider'

// A Home card: the result of a pipeline's last run, the rows of a vault view, or the rows of a
// vault report.
export type HomeCard = PipelineHomeCard | ViewHomeCard | ReportHomeCard

// A card of the Home page that shows the result of a pipeline.
export interface PipelineHomeCard {
  id: string
  pipeline: string
  title: string
  // The run's input; null when the pipeline declares none.
  input: unknown
  view: HomeView
}

// A card over a view of the vault, read again each time Home shows; it has no run.
export interface ViewHomeCard {
  id: string
  // The view's id.
  vaultView: string
  title: string
  view: HomeView
}

// A card over a report of the vault, its rows grouped under the title of their section; read again
// each time Home shows, like a view card.
export interface ReportHomeCard {
  id: string
  // The report's id.
  vaultReport: string
  title: string
  view: HomeView
}

// What a folder that may be a vault holds.
export interface VaultInfo {
  // The folder asked about, with a leading ~ made the home folder.
  path: string
  // The folder is there.
  exists: boolean
  hasIndex: boolean
  isGit: boolean
  // Markdown files outside the folders that start with a dot.
  notes: number
  // The count stopped before the end of the folder.
  capped: boolean
}

// One image of the vault, as base64.
export interface VaultImage {
  mime: 'image/png' | 'image/jpeg' | 'image/gif' | 'image/webp'
  base64: string
}

// What a running pipeline answers over its socket (a named pipe on Windows):
// one request, one answer.
export type RunRequest =
  | { command: 'info' }
  | { command: 'state' }
  | { command: 'pipeline' }
  | { command: 'events'; after?: number }
  | { command: 'query'; expression: unknown }

// Where the app looks, with only the directories that exist.
export interface AppPaths {
  // Directories of .synapse files.
  definitionDirs: string[]
  // The work directory's pipelines folder, where each run keeps its record.
  recordsDir: string | null
}

// A run's answer about itself: its result, or why there is none.
export type RunAnswer = { ok: true; result: unknown } | { ok: false; error: string }

// Text that is being written and is not saved: a pipeline, a system, an agent or a prompt.
export interface DraftDefinition {
  kind: 'pipeline' | 'system' | 'agent' | 'prompt'
  // The name the text declares, which is the name of its file.
  name: string
  text: string
}

// A definition file to be made.
export interface NewDefinition {
  kind: 'definition'
  name: string
  text: string
}

// A view or report of the vault to write in the vault's `.synapse/` folder: a new file, the text of
// one that was read, or none. Copy to the vault is a new file with the shipped text.
export type ViewWrite =
  | { mode: 'new'; kind: 'view' | 'report'; id: string; text: string }
  | { mode: 'replace'; kind: 'view' | 'report'; id: string; previous: string; text: string }
  | { mode: 'delete'; kind: 'view' | 'report'; id: string }

// A note schema of the vault to write in `<vault>/.synapse/schema/<id>.synapse`, or with the target
// `override` the vault's override of a shipped schema in
// `<vault>/.synapse/schema-overrides/<id>.synapse`: a new override, the text of one that was read,
// or none. A new schema is made by `synapse schema new`.
export type SchemaWrite =
  | { mode: 'create'; target: 'override'; id: string; text: string }
  | {
      mode: 'replace'
      target?: 'schema' | 'override'
      id: string
      previous: string
      text: string
    }
  | { mode: 'delete'; target?: 'schema' | 'override'; id: string }

// A description to have an agent write a definition from. What exists is given
// so that the text reuses it and does not take a name that is used.
export interface GenerateRequest {
  kind: 'pipeline' | 'system' | 'agent' | 'prompt' | 'view' | 'report' | 'schema'
  prompt: string
  // The harness that writes it; the default harness when absent.
  harness?: Harness
  // The model it is asked to use; the default model of the harness when absent.
  model?: string
  // The effort it is asked for; the default effort of the harness when absent.
  effort?: string
  // The text to change, when the prompt asks for a change to a definition that
  // exists and not for a new one.
  current?: string
  definitions: {
    name: string
    kind: 'pipeline' | 'system' | 'agent' | 'prompt' | 'view' | 'report' | 'schema'
  }[]
  // The id the client made for this run, to watch and stop it by.
  run?: string
}

// A description of the input of a run of a pipeline that declares its Input.
export interface RunInputRequest {
  pipeline: string
  prompt: string
  // The harness that writes it; the default harness when absent.
  harness?: Harness
  // The model it is asked to use; the default model of the harness when absent.
  model?: string
  // The effort it is asked for; the default effort of the harness when absent.
  effort?: string
  // The JSON in the editor now, which the description may add to.
  current?: string
  // The id the client made for this run, to watch and stop it by.
  run?: string
}

// The kinds of note an agent can be asked to write.
export type NoteKind = 'note' | 'task' | 'design'

// What an agent's change to a note left: the note as it was and as it is, to be shown
// and undone, and the other notes that moved, which a change should not touch.
export interface NoteEdit {
  before: string
  after: string
  touched: string[]
}

// A description of a change to a note that is there already.
export interface EditNoteRequest {
  path: string
  prompt: string
  // The harness that changes it; the default harness when absent.
  harness?: Harness
  // The model it is asked to use; the default model of the harness when absent.
  model?: string
  // The effort it is asked for; the default effort of the harness when absent.
  effort?: string
  // The id the client made for this run, to watch and stop it by.
  run?: string
}

// A project of the vault's notes: its name is the folder, its prefix is in each id.
export interface Project {
  name: string
  prefix: string
}

// The projects and the file they are kept in.
export interface ProjectList {
  projects: Project[]
  file: string
}

// One of Synapse's `synapse-*.conf` files, as a card of the Conventions page: what
// Synapse has learned or been told, mostly written by an agent and sometimes by a person.
export type ConventionGroup = 'Vault' | 'Code graph' | 'Prompts'

// One entry of a convention file.
export interface ConventionEntry {
  // A line of the file, or for a file of JSON the key of an entry.
  text: string
  // For a file of JSON, the entry's value as one line.
  detail?: string
}

// One convention file and what it holds.
export interface Convention {
  id: string
  group: ConventionGroup
  title: string
  about: string
  // Where the file is, or where it is made when the first entry is added.
  file: string
  exists: boolean
  // Whether entries can be added and removed here. A file of JSON is shown as it is.
  editable: boolean
  entries: ConventionEntry[]
  // Why the file could not be read, when it could not.
  problem: string | null
}

// All the conventions.
export interface ConventionList {
  conventions: Convention[]
}

// One thing `synapse doctor` found: what was looked at, whether it is fine, what was found or
// is wrong and how to fix it, and for a program or a file where it is.
export interface DoctorFinding {
  // Stable; the name is for a reader and may be reworded.
  key: string
  name: string
  status: 'ok' | 'warn' | 'fail'
  detail: string
  // The path of the program or file found, empty when there is none.
  value: string
}

// The findings on the installation and how many there are of each status.
export interface Diagnosis {
  findings: DoctorFinding[]
  counts: { ok: number; warn: number; fail: number }
}

// A description to have an agent write a note of the vault from.
export interface NoteRequest {
  kind: NoteKind
  prompt: string
  // The project of a task or design note, by name; the agent matches one when absent.
  project?: string
  // The schema the note declares, by id; the note is then written from its starting note.
  schema?: string
  // The harness that writes it; the default harness when absent.
  harness?: Harness
  // The model it is asked to use; the default model of the harness when absent.
  model?: string
  // The effort it is asked for; the default effort of the harness when absent.
  effort?: string
  // The id the client made for this run, to watch and stop it by.
  run?: string
}

// What runs in a terminal.
export type TerminalKind = 'Shell' | 'Pipeline' | Harness

// A folder a harness already works in, and when it was last used there, when it says.
export interface Workspace {
  path: string
  lastUsed: string | null
}

// The folders each harness works in.
export type Workspaces = Record<Harness, Workspace[]>

// A model a harness can be asked to use, as its own list names it.
export interface ModelOption {
  id: string
  // The provider it is served by, when the name says.
  provider: string | null
  // Whether it can be used now: a provider that is not connected has models that are listed and
  // would fail.
  available: boolean
  // A line about it, when its harness gives one: what the model is for.
  detail: string | null
}

// The models of a harness. A harness with no list has none here, and a name is typed.
export interface ModelCatalog {
  models: ModelOption[]
  // What to tell the person about the list, such as why it is empty.
  note: string | null
  // When the list was read from the harness, which is not when it was asked for: it is kept between
  // runs of the app. Null for a list that could not be read.
  readAt: string | null
}

// A session a harness has kept, to be resumed in the folder it was held in.
export interface PastSession {
  id: string
  // The folder it was held in.
  path: string
  title: string | null
  lastUsed: string | null
}

// The sessions each harness has kept.
export type PastSessions = Record<Harness, PastSession[]>

// What a terminal is started with, or attached to.
export interface TerminalStart {
  // The session's name, which the host keeps it by, and what its tab is called.
  session: string
  title: string
  // Attach to the session of that name that the host holds, and start none.
  attach?: boolean
  // `Attach` opens the waiting harness session of the run `executionId`.
  kind: TerminalKind | 'Attach'
  executionId?: string
  // Where to start it; the home folder without one.
  cwd?: string
  // The pipeline an interactive run is started for, the input it is given, and its name.
  pipeline?: string
  input?: unknown
  runName?: string
  // The harness, model and effort the run uses for every step.
  selection?: RunSelection
  // The id of a session of that harness to continue, as `listSessions` gives it.
  resume?: string
  cols: number
  rows: number
}

// What a terminal view is told of its session.
export interface TerminalListener {
  // `cwd` is the folder the program works in, as the host resolved it.
  onStarted(info: { loaded: boolean; note: string; cwd: string }): void
  onOutput(data: string): void
  // The screen as the program drew it, to replace what is shown: given when the session is
  // attached to, before any output that follows.
  onSnapshot(data: string): void
  // The run a pipeline terminal started has this id.
  onRun(executionId: string): void
  // The program ended, with its exit code.
  onExit(code: number): void
  // The session could not start, or the connection failed.
  onError(message: string): void
  // After a lost connection the session could not be attached to again, for a reason other than
  // its being gone: the handle's `reconnect` tries again.
  onDetached?(message: string): void
  // The conversation of a harness started in the session: its source is made
  // known, and then lines of its session file come as they are appended.
  onTranscript(event: TerminalTranscript): void
}

// What is told of the conversation of a harness in a terminal.
export type TerminalTranscript =
  | {
      kind: 'source'
      id: string
      harness: 'Claude' | 'Codex' | 'Opencode'
      cwd: string
      // The effort a Claude session was started with, when it is known.
      effort?: string
      // The model a Claude session was started with, when it is known.
      model?: string
    }
  | { kind: 'lines'; id: string; lines: string[] }
  // From a host that pages: the most recent page, which replaces what is shown, or the page before
  // it, and whether the host keeps lines before those.
  | { kind: 'page'; id: string; lines: string[]; place: 'replace' | 'before'; earlier: boolean }

// What a terminal view does with its session.
export interface TerminalHandle {
  write(data: string): void
  resize(cols: number, rows: number): void
  // Stops showing the session here and leaves it running: the view went away, as it does when
  // the page's code is swapped in development. The session is ended with `closeTerminal`.
  detach(): void
  // Whether the terminal is shown. A terminal that is not is attached again after a lost
  // connection only once it is shown, so that the workspace and the shown terminal come first.
  setActive(active: boolean): void
  // Attaches again after `onDetached`.
  reconnect(): void
  // Asks for the page of a conversation before what is shown, from a host that pages.
  loadEarlier(conversation: string): void
}

// Whether a harness has Synapse installed, and from where.
export type IntegrationState =
  // The harness has no hook of Synapse.
  | 'absent'
  // The hook is the one of the Synapse this app runs, or of the same version.
  | 'current'
  // The hook is of another copy, or another version.
  | 'different'
  // The harness names a hook program that is not there.
  | 'broken'
  // There is a hook, and no Synapse of the app's own to compare it with.
  | 'installed'
  // The hook is of a newer version than the Synapse the app has.
  | 'newer'

// What one harness has installed of Synapse.
export interface Integration {
  harness: Harness
  state: IntegrationState
  // The hook program the harness runs, as it names it.
  hook: string | null
  // The version of the Synapse that program belongs to.
  version: string | null
}

// The Synapse this app would install, found as the programs on PATH and the
// packages they belong to.
export interface BundledSynapse {
  version: string | null
  hook: string | null
  contentRoot: string | null
  pipelineRoot: string | null
}

// What the app carries and what each harness has.
export interface Integrations {
  bundled: BundledSynapse
  harnesses: Integration[]
}

// A Synapse program the app runs.
export type CliBinary = 'synapse-pipeline' | 'synapse'

// What a run of a program can be given.
export interface CliOptions {
  stdin?: string
}

// What a run of a program gave.
export interface CliResult {
  code: number
  stdout: string
  stderr: string
}

// Everything the frontend asks of its host.
export interface Transport {
  // Files, limited to the allowed roots: the work directory's pipelines folder
  // and the definition directories.
  readText(path: string): Promise<string>
  readDir(path: string): Promise<DirEntry[]>
  // Tells when something under a place changed: where the runs keep their records, the definition
  // directories or the vault.
  watch(place: WatchPlace, onChange: () => void): Unsubscribe
  // How much of each harness's limit is used: the last reading at once, then each new one.
  watchUsage(onEvent: (event: UsageEvent) => void): Unsubscribe
  // What happens in the brain: `began` at once and whenever the host follows it anew, and each event.
  watchBrain(onMessage: (message: BrainMessage) => void): Unsubscribe
  // The app links a program in one of the host's terminals sent to the page; only a host that
  // serves the page in a browser has them.
  watchLinks?(onLink: (link: string) => void): Unsubscribe
  // Each session the host starts by itself, such as an agent's interactive run. After a lost
  // connection the runs the host holds are told again, so a session can come more than once.
  watchTerminals?(onStarted: (session: TerminalInfo) => void): Unsubscribe

  // `records` is the card's records folder when the run is a Home card's.
  runRequest(executionId: string, request: RunRequest, records?: string): Promise<RunAnswer>

  // A typed allowlist of binaries and subcommands, never a generic exec.
  cli(binary: CliBinary, args: string[], options?: CliOptions): Promise<CliResult>
  // What `synapse-pipeline` says about the draft as if it were saved among the
  // definitions: `show --format json` for a pipeline, and `check` of a pipeline
  // that stands for the others, whose warnings name the draft when it is wrong.
  previewDraft(draft: DraftDefinition): Promise<CliResult>
  // Makes the file in the default definition directory. It never replaces one.
  writeDefinition(item: NewDefinition): Promise<{ path: string }>

  // The text of a definition that an agent wrote from
  // the description. Nothing is saved.
  // Replaces the text of a definition file in the
  // definition directories. It is refused when the file no longer holds what
  // `previous` says it did.
  saveDefinition(path: string, previous: string, text: string): Promise<void>
  // Removes a definition file. Whether something still uses it is for the caller to have
  // looked at.
  deleteDefinition(path: string): Promise<void>
  // Writes or removes a view or report in `<vault>/.synapse/views/` or `.synapse/reports/`. A new
  // file never replaces one, and a replace is refused when the file no longer holds `previous`.
  writeView(item: ViewWrite): Promise<{ path: string }>
  // Replaces or removes a note schema in `<vault>/.synapse/schema/`. A replace is refused when the
  // file no longer holds `previous`, and the ids of the shipped schemas are refused.
  writeSchema(item: SchemaWrite): Promise<{ path: string }>

  // What is not committed in a folder: the tree of its last commit, which is null when the folder is
  // not in a git repository, and the changes since a tree. Nothing in the repository is touched.
  snapshotChanges(folder: string): Promise<Snapshot>
  // Where a folder is: its repository, where HEAD is and the lines changed against HEAD.
  folderPosition(folder: string): Promise<FolderPosition>
  diffChanges(folder: string, before: string, path?: string): Promise<FolderChanges>
  // The commits of the branch the folder is on, a page at a time, or with `query` those that match
  // it; and what one of them changed.
  listCommits(folder: string, before?: string, query?: string): Promise<CommitLog>
  commitChanges(folder: string, commit: string, path?: string): Promise<FolderChanges>
  listBranches(folder: string): Promise<BranchList>
  // One version of a file, named from the root of the repository: the file on disk, or the
  // one in the commit or tree `at`, or with `parent` in its first parent.
  readChangedFile(
    folder: string,
    path: string,
    version?: { at: string; parent?: boolean },
  ): Promise<ChangedFileBytes>
  // Opens a version of a PNG, JPEG, GIF or WebP file, named as for `readChangedFile`, in the
  // system's default application for it.
  openChangedFile(
    folder: string,
    path: string,
    version?: { at: string; parent?: boolean },
  ): Promise<void>
  // How the code index of each folder's repository stands, in the order asked; and starting to bring
  // one up to date, which does not wait for it.
  codeStates(folders: string[]): Promise<CodeIndexState[]>
  refreshCodeIndex(folder: string): Promise<void>
  generateDefinition(request: GenerateRequest): Promise<{ text: string }>
  // Has an agent write a note of the vault; the note's path when it is written.
  createNote(request: NoteRequest): Promise<{ path: string }>
  // Has an agent change a note that exists, and puts the text from before back.
  editNote(request: EditNoteRequest): Promise<NoteEdit>
  // Has an agent write the input of a run from a description; the JSON it wrote, checked but not run.
  fillRunInput(request: RunInputRequest): Promise<{ text: string }>
  // Ends the run of an agent that has this id. The call that started it then ends as it does
  // after any run; an id that is not running is not an error.
  stopAgentRun(run: string): Promise<void>
  // The lines a note edit run prints, one by one, as the agent works; ends with the returned call.
  watchNoteRun(run: string, onLine: (line: string) => void): Unsubscribe
  restoreNote(path: string, before: string, after: string): Promise<void>
  // Sets the status of a task note. It is not asked of an agent: DONE is set by a person.
  setNoteStatus(path: string, status: NoteStatus): Promise<void>
  // The projects of this machine's synapse-projects.conf, and one more added to it.
  // The file they are in is answered too, for a person who would edit it by hand.
  listProjects(): Promise<ProjectList>
  addProject(name: string, prefix: string): Promise<ProjectList>
  // The configuration files Synapse keeps, with their entries; and one entry added to
  // or removed from a file that can be changed here, which answers with the list again.
  // What `synapse doctor` says of the install, with the PATH of the user's login shell.
  getDiagnosis(): Promise<Diagnosis>
  listWorkspaces(): Promise<Workspaces>
  listModels(harness: Harness): Promise<ModelCatalog>
  // Reads the list from the harness again, as it is now, and keeps it.
  refreshModels(harness: Harness): Promise<ModelCatalog>
  listSessions(): Promise<PastSessions>
  // Makes a folder a vault when it is not one: the folder, and the `Index.md` that the
  // package ships a template of. What is there is left as it is.
  seedVault(path: string): Promise<VaultInfo>
  listConventions(): Promise<ConventionList>
  addConvention(id: string, entry: string): Promise<ConventionList>
  removeConvention(id: string, entry: string): Promise<ConventionList>

  // Starts the user's login shell, or a harness, in a pty. The bundled Synapse is
  // loaded for the session, or for the harnesses started from the shell, unless
  // a harness has it installed. What the program prints comes to the
  // listener; what is typed goes through the handle.
  openTerminal(start: TerminalStart, listener: TerminalListener): TerminalHandle

  // The sessions the host holds, which a page that was reloaded attaches to again.
  listTerminals(): Promise<TerminalInfo[]>
  // Ends a session and the program in it.
  closeTerminal(session: string): Promise<void>

  // The run's agents work in folder; an empty or missing folder is the user's home folder. A run
  // given a name is started with it.
  startRun(
    pipeline: string,
    input: unknown,
    folder?: string,
    runName?: string,
    selection?: RunSelection,
    records?: string,
  ): Promise<{ executionId: string }>
  // Only for runs this app started.
  stopRun(executionId: string): Promise<void>
  // Answers a run without a terminal that waits: with text, or by taking the edge it waits on.
  answerRun(executionId: string, answer: { text: string } | { take: true }): Promise<void>
  // Holds a run before its next step; the step that runs now goes on to its end.
  pauseRun(executionId: string): Promise<void>
  // Lets a run that holds go on, or takes back a pause that has not taken effect yet.
  resumeRun(executionId: string): Promise<void>
  // Goes on with a run that failed or was interrupted, from the step it was in and without a terminal.
  // It is then a run this app started.
  continueRun(executionId: string): Promise<void>

  // The folder a Home card's runs work in and the folder they are recorded in, each made when it is
  // not there yet.
  homeCardFolder(card: string): Promise<{ path: string; records: string }>

  // Looks at a folder, which may be anywhere, and changes nothing.
  inspectVault(path: string): Promise<VaultInfo>

  // One image of the vault, by its vault-relative path, such as `assets/a.png`.
  readVaultImage(path: string): Promise<VaultImage>

  // What each harness has installed of Synapse, and what this app would install.
  getIntegrations(): Promise<Integrations>

  getConfig(): Promise<AppConfig>
  getPaths(): Promise<AppPaths>
  setConfig(patch: Partial<AppConfig>): Promise<AppConfig>
}
