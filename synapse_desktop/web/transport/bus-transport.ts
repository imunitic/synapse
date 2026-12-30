// The Transport the pages use, over a Bus: each method is one message, or a choice inside one.
// The pages keep the interface they had; what changed is what is behind it.

import { brainMessageSchema, type BrainMessage } from '../../shared/brain.ts'
import { BusError, type Bus } from '../../shared/bus.ts'
import type {
  ChangedFileBytes,
  BranchList,
  CommitLog,
  FolderChanges,
  FolderPosition,
  Snapshot,
} from '../../shared/changes.ts'
import type { NoteStatus } from '../../shared/messages.ts'
import type {
  AppConfig,
  AppPaths,
  CliBinary,
  CliOptions,
  CliResult,
  CodeIndexState,
  ConventionList,
  Diagnosis,
  DirEntry,
  DraftDefinition,
  EditNoteRequest,
  GenerateRequest,
  Harness,
  Integrations,
  ModelCatalog,
  NewDefinition,
  NoteEdit,
  NoteRequest,
  PastSessions,
  ProjectList,
  RunAnswer,
  RunInputRequest,
  RunRequest,
  RunSelection,
  SchemaWrite,
  TerminalHandle,
  TerminalInfo,
  TerminalListener,
  TerminalStart,
  Transport,
  Unsubscribe,
  VaultImage,
  VaultInfo,
  ViewWrite,
  WatchPlace,
  Workspaces,
} from '../../shared/transport.ts'
import { terminalHostStreamSchema, terminalInfoSchema } from '../../shared/terminal.ts'
import { usageEventSchema, type UsageEvent } from '../../shared/usage.ts'
import { ConversationPages } from './transcript-pages.ts'

// How many commits the Git tab asks for at a time.
const COMMIT_PAGE = 50

// What a terminal says when its host no longer has its session: the host restarted (as an update
// does), which ends every running terminal, or the session ended while the app was away.
export const TERMINAL_GONE =
  'This terminal ended because its host restarted, for example after an update. Open a new terminal or resume the conversation.'

const errorText = (error: unknown) => (error instanceof Error ? error.message : String(error))

// The Transport over the bus: each method, as `Transport` describes it, is a call to the host.
export class BusTransport implements Transport {
  private readonly get: () => Bus

  // The bus is asked for when it is first used, so that what only imports the Transport opens
  // no connection.
  constructor(bus: Bus | (() => Bus)) {
    this.get = typeof bus === 'function' ? bus : () => bus
  }

  private get bus(): Bus {
    return this.get()
  }

  async readText(path: string): Promise<string> {
    return (await this.bus.request('fs.read', { path })).text
  }

  async readDir(path: string): Promise<DirEntry[]> {
    return (await this.bus.request('fs.list', { path })).entries
  }

  cli(binary: CliBinary, args: string[], options?: CliOptions): Promise<CliResult> {
    return this.bus.request('cli', { binary, args, stdin: options?.stdin })
  }

  previewDraft(draft: DraftDefinition): Promise<CliResult> {
    return this.bus.request('definition.preview', { draft })
  }

  writeDefinition(item: NewDefinition): Promise<{ path: string }> {
    return this.bus.request('definition.write', { mode: 'create', ...item })
  }

  async saveDefinition(path: string, previous: string, text: string): Promise<void> {
    await this.bus.request('definition.write', { mode: 'replace', path, previous, text })
  }

  async deleteDefinition(path: string): Promise<void> {
    await this.bus.request('definition.write', { mode: 'delete', path })
  }

  writeView(item: ViewWrite): Promise<{ path: string }> {
    return this.bus.request('view.write', item)
  }

  writeSchema(item: SchemaWrite): Promise<{ path: string }> {
    return this.bus.request('schema.write', item)
  }

  snapshotChanges(folder: string): Promise<Snapshot> {
    return this.bus.request('changes.snapshot', { folder })
  }

  folderPosition(folder: string): Promise<FolderPosition> {
    return this.bus.request('changes.position', { folder })
  }

  diffChanges(folder: string, before: string, path?: string): Promise<FolderChanges> {
    return this.bus.request('changes.diff', {
      folder,
      before,
      ...(path === undefined ? {} : { path }),
    })
  }

  // A page of the Git tab: as many commits as it shows at a time.
  listCommits(folder: string, before?: string, query?: string): Promise<CommitLog> {
    return this.bus.request('changes.log', {
      folder,
      limit: COMMIT_PAGE,
      ...(before === undefined ? {} : { before }),
      ...(query === undefined ? {} : { query }),
    })
  }

  listBranches(folder: string): Promise<BranchList> {
    return this.bus.request('changes.branches', { folder })
  }

  commitChanges(folder: string, commit: string, path?: string): Promise<FolderChanges> {
    return this.bus.request('changes.commit', {
      folder,
      commit,
      ...(path === undefined ? {} : { path }),
    })
  }

  readChangedFile(
    folder: string,
    path: string,
    version?: { at: string; parent?: boolean },
  ): Promise<ChangedFileBytes> {
    return this.bus.request('changes.file', { folder, path, ...version })
  }

  async openChangedFile(
    folder: string,
    path: string,
    version?: { at: string; parent?: boolean },
  ): Promise<void> {
    await this.bus.request('changes.open', { folder, path, ...version })
  }

  async codeStates(folders: string[]): Promise<CodeIndexState[]> {
    return (await this.bus.request('code.states', { folders })).states
  }

  async refreshCodeIndex(folder: string): Promise<void> {
    await this.bus.request('code.refresh', { folder })
  }

  async generateDefinition(request: GenerateRequest): Promise<{ text: string }> {
    const { kind: what, ...rest } = request
    const answer = await this.bus.request('agent.run', { kind: 'definition', what, ...rest })
    if (answer.kind !== 'definition') throw new Error('the host answered another message')
    return { text: answer.text }
  }

  async createNote(request: NoteRequest): Promise<{ path: string }> {
    const { kind: what, ...rest } = request
    const answer = await this.bus.request('agent.run', { kind: 'note', what, ...rest })
    if (answer.kind !== 'note') throw new Error('the host answered another message')
    return { path: answer.path }
  }

  async editNote(request: EditNoteRequest): Promise<NoteEdit> {
    const answer = await this.bus.request('agent.run', { kind: 'note-edit', ...request })
    if (answer.kind !== 'note-edit') throw new Error('the host answered another message')
    return answer.edit
  }

  async fillRunInput(request: RunInputRequest): Promise<{ text: string }> {
    const answer = await this.bus.request('agent.run', { kind: 'run-input', ...request })
    if (answer.kind !== 'run-input') throw new Error('the host answered another message')
    return { text: answer.text }
  }

  async stopAgentRun(run: string): Promise<void> {
    await this.bus.request('agent.stop', { run })
  }

  // The lines a run publishes, as the host got them from the agent.
  watchNoteRun(run: string, onLine: (line: string) => void): Unsubscribe {
    return this.bus.subscribe(`note-run.${run}`, (data) => {
      const line = (data as { line?: unknown } | null)?.line
      if (typeof line === 'string') onLine(line)
    })
  }

  async setNoteStatus(path: string, status: NoteStatus): Promise<void> {
    await this.bus.request('note.status', { path, status })
  }

  async restoreNote(path: string, before: string, after: string): Promise<void> {
    await this.bus.request('note.restore', { path, before, after })
  }

  async listProjects(): Promise<ProjectList> {
    return this.projects(await this.bus.request('registry.list', { kind: 'projects' }))
  }

  async addProject(name: string, prefix: string): Promise<ProjectList> {
    return this.projects(await this.bus.request('registry.add', { kind: 'projects', name, prefix }))
  }

  async listConventions(): Promise<ConventionList> {
    return this.conventions(await this.bus.request('registry.list', { kind: 'conventions' }))
  }

  async addConvention(id: string, entry: string): Promise<ConventionList> {
    return this.conventions(
      await this.bus.request('registry.add', { kind: 'conventions', id, entry }),
    )
  }

  async removeConvention(id: string, entry: string): Promise<ConventionList> {
    return this.conventions(
      await this.bus.request('registry.remove', { kind: 'conventions', id, entry }),
    )
  }

  getDiagnosis(): Promise<Diagnosis> {
    return this.bus.request('diagnose', {})
  }

  async listWorkspaces(): Promise<Workspaces> {
    const answer = await this.bus.request('history.get', { what: 'workspaces' })
    if (answer.what !== 'workspaces') throw new Error('the host answered another message')
    return answer.workspaces
  }

  async listSessions(): Promise<PastSessions> {
    const answer = await this.bus.request('history.get', { what: 'sessions' })
    if (answer.what !== 'sessions') throw new Error('the host answered another message')
    return answer.sessions
  }

  listModels(harness: Harness): Promise<ModelCatalog> {
    return this.bus.request('models.get', { harness })
  }

  refreshModels(harness: Harness): Promise<ModelCatalog> {
    return this.bus.request('models.get', { harness, refresh: true })
  }

  seedVault(path: string): Promise<VaultInfo> {
    return this.bus.request('vault.seed', { path })
  }

  inspectVault(path: string): Promise<VaultInfo> {
    return this.bus.request('vault.inspect', { path })
  }

  readVaultImage(path: string): Promise<VaultImage> {
    return this.bus.request('vault.image', { path })
  }

  getIntegrations(): Promise<Integrations> {
    return this.bus.request('integrations', {})
  }

  async getConfig(): Promise<AppConfig> {
    return (await this.bus.request('config.get', {})).config
  }

  async getPaths(): Promise<AppPaths> {
    return (await this.bus.request('config.get', {})).paths
  }

  async setConfig(patch: Partial<AppConfig>): Promise<AppConfig> {
    return (await this.bus.request('config.set', { patch })).config
  }

  runRequest(executionId: string, request: RunRequest, records?: string): Promise<RunAnswer> {
    return this.bus.request('run.ask', {
      executionId,
      request,
      ...(records === undefined ? {} : { records }),
    })
  }

  startRun(
    pipeline: string,
    input: unknown,
    folder?: string,
    runName?: string,
    selection?: RunSelection,
    records?: string,
  ): Promise<{ executionId: string }> {
    return this.bus.request('run.start', {
      pipeline,
      input,
      ...(folder === undefined ? {} : { folder }),
      ...(runName === undefined ? {} : { runName }),
      ...(selection === undefined ? {} : { selection }),
      ...(records === undefined ? {} : { records }),
    })
  }

  async stopRun(executionId: string): Promise<void> {
    await this.bus.request('run.stop', { executionId })
  }

  async answerRun(executionId: string, answer: { text: string } | { take: true }): Promise<void> {
    await this.bus.request('run.answer', { id: executionId, ...answer })
  }

  async pauseRun(executionId: string): Promise<void> {
    await this.bus.request('run.pause', { id: executionId })
  }

  async resumeRun(executionId: string): Promise<void> {
    await this.bus.request('run.resume', { id: executionId })
  }

  async continueRun(executionId: string): Promise<void> {
    await this.bus.request('run.continue', { id: executionId })
  }

  homeCardFolder(card: string): Promise<{ path: string; records: string }> {
    return this.bus.request('home.folder', { card })
  }

  watch(place: WatchPlace, onChange: () => void): Unsubscribe {
    return this.bus.subscribe(`files.${place}`, () => onChange())
  }

  // An event that does not parse is dropped: the page keeps the last one it could read.
  watchUsage(onEvent: (event: UsageEvent) => void): Unsubscribe {
    return this.bus.subscribe('usage', (data) => {
      const parsed = usageEventSchema.safeParse(data)
      if (parsed.success) onEvent(parsed.data)
    })
  }

  // A message that does not parse is dropped.
  watchBrain(onMessage: (message: BrainMessage) => void): Unsubscribe {
    return this.bus.subscribe('brain', (data) => {
      const parsed = brainMessageSchema.safeParse(data)
      if (parsed.success) onMessage(parsed.data)
    })
  }

  // A link that is not text is dropped.
  watchLinks(onLink: (link: string) => void): Unsubscribe {
    return this.bus.subscribe('links', (data) => {
      if (typeof data === 'string') onLink(data)
    })
  }

  // A message that does not parse is dropped.
  watchTerminals(onStarted: (session: TerminalInfo) => void): Unsubscribe {
    const stop = this.bus.subscribe('terminals', (data) => {
      const parsed = terminalInfoSchema.safeParse(data)
      if (parsed.success) onStarted(parsed.data)
    })
    // A run announced while there was no connection is in the list of the next one.
    let connected = false
    const stopHello = this.bus.onHello(() => {
      if (!connected) {
        connected = true
        return
      }
      this.listTerminals()
        .then((sessions) => {
          for (const session of sessions) if (session.kind === 'Pipeline') onStarted(session)
        })
        .catch(() => undefined)
    })
    return () => {
      stop()
      stopHello()
    }
  }

  async listTerminals(): Promise<TerminalInfo[]> {
    return (await this.bus.request('terminal.list', {})).sessions
  }

  async closeTerminal(session: string): Promise<void> {
    await this.bus.request('terminal.close', { session })
  }

  // A terminal is a session the host holds, and the messages of its stream. Closing it ends the
  // session; a connection that is lost leaves it, and is attached again when there is another.
  openTerminal(start: TerminalStart, listener: TerminalListener): TerminalHandle {
    const bus = this.bus
    const id = start.session
    let ended = false
    let running = false
    // Set once the session was started or attached to, which is when a new connection attaches again.
    let claimed = false
    let size = { cols: start.cols, rows: start.rows }
    // What is typed before the program has started waits, and goes to it then.
    const typed: string[] = []
    // Whether the terminal is shown, and whether a lost connection left it to attach again.
    let active = true
    let stale = false
    // With a host that pages conversations, which lines of each the page has.
    const pages = new ConversationPages(
      (conversation, query) =>
        bus.stream(id, { type: 'transcript-page', id: conversation, ...query }),
      (event) => listener.onTranscript(event),
    )
    const paging = () => bus.capabilities?.transcriptPages === true

    const stopStream = bus.onStream(id, (raw) => {
      const parsed = terminalHostStreamSchema.safeParse(raw)
      if (!parsed.success || ended) return
      const message = parsed.data
      switch (message.type) {
        case 'snapshot':
          listener.onSnapshot(message.data)
          break
        case 'output':
          listener.onOutput(message.data)
          break
        case 'transcript-source':
          listener.onTranscript({
            kind: 'source',
            id: message.id,
            harness: message.harness,
            cwd: message.cwd,
            ...(message.effort === undefined ? {} : { effort: message.effort }),
            ...(message.model === undefined ? {} : { model: message.model }),
          })
          if (paging()) pages.source(message.id, message.first ?? 0, message.next ?? 0)
          break
        case 'transcript':
          if (paging() && message.from !== undefined) {
            pages.live(message.id, message.from, message.lines)
          } else listener.onTranscript({ kind: 'lines', id: message.id, lines: message.lines })
          break
        case 'transcript-page':
          if (paging()) pages.answer(message)
          break
        case 'exit':
          ended = true
          running = false
          listener.onExit(message.code)
          break
      }
    })

    const fail = (error: unknown) => {
      if (ended) return
      ended = true
      running = false
      listener.onError(errorText(error))
    }

    const onClaimed = (info: TerminalInfo) => {
      if (ended) return
      claimed = true
      running = true
      for (const data of typed.splice(0)) bus.stream(id, { type: 'input', data })
      listener.onStarted({ loaded: info.loaded, note: info.note, cwd: info.cwd })
      if (info.executionId !== undefined) listener.onRun(info.executionId)
    }

    // With a paging host the page asks for conversation lines; an older host ignores `pages`.
    const attach = () =>
      bus.request('terminal.attach', { session: id, ...size, ...(paging() ? { pages: true } : {}) })
    const first =
      start.attach === true
        ? attach()
        : bus.request('terminal.start', {
            session: id,
            title: start.title,
            kind: start.kind,
            ...(start.cwd === undefined ? {} : { cwd: start.cwd }),
            ...(start.pipeline === undefined ? {} : { pipeline: start.pipeline }),
            ...(start.input === undefined ? {} : { input: start.input }),
            ...(start.runName === undefined ? {} : { runName: start.runName }),
            ...(start.selection === undefined ? {} : { selection: start.selection }),
            ...(start.resume === undefined ? {} : { resume: start.resume }),
            ...(start.executionId === undefined ? {} : { executionId: start.executionId }),
            ...size,
          })
    first.then(onClaimed, fail)

    // Attaching again fails this terminal alone: a session that is gone ends it, and anything else
    // leaves it to be reconnected.
    const attachAgain = () => {
      attach().then(onClaimed, (error: unknown) => {
        if (ended) return
        const gone = error instanceof BusError && error.code === 'not_found'
        if (gone) fail(new Error(TERMINAL_GONE))
        else if (listener.onDetached === undefined) {
          fail(new Error(`This terminal could not reconnect: ${errorText(error)}`))
        } else listener.onDetached(errorText(error))
      })
    }

    // After a lost connection the host's session is still there: attach to it on the next, at
    // once when the terminal is shown, and otherwise when it is shown.
    const stopHello = bus.onHello(() => {
      if (!claimed || ended) return
      pages.reconnected()
      if (active) attachAgain()
      else stale = true
    })

    return {
      write: (data) => (running ? bus.stream(id, { type: 'input', data }) : typed.push(data)),
      resize: (cols, rows) => {
        size = { cols, rows }
        if (running) bus.stream(id, { type: 'resize', cols, rows })
      },
      detach: () => {
        ended = true
        stopStream()
        stopHello()
      },
      setActive: (shown) => {
        active = shown
        if (!shown || !stale || ended) return
        stale = false
        attachAgain()
      },
      reconnect: () => {
        if (claimed && !ended) attachAgain()
      },
      loadEarlier: (conversation) => {
        if (paging()) pages.earlier(conversation)
      },
    }
  }

  private projects(answer: { kind: string; list: unknown }): ProjectList {
    if (answer.kind !== 'projects') throw new Error('the host answered another message')
    return answer.list as ProjectList
  }

  private conventions(answer: { kind: string; list: unknown }): ConventionList {
    if (answer.kind !== 'conventions') throw new Error('the host answered another message')
    return answer.list as ConventionList
  }
}
