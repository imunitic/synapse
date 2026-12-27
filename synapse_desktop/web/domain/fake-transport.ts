// An in-memory Transport for tests: files by path, and the runs that answer.

import type { BrainMessage } from '../../shared/brain.ts'
import type {
  AppConfig,
  AppPaths,
  CliBinary,
  CliOptions,
  CliResult,
  DirEntry,
  RunAnswer,
  Transport,
} from '../../shared/transport.ts'
import type { UsageEvent } from '../../shared/usage.ts'

// What the fake transport of the tests serves.
export interface FakeWorld {
  files: Record<string, string>
  paths: AppPaths
  // Ids of the runs that answer on their socket.
  listening?: string[]
  // The runs that answer on the socket of a Home card's records folder, as `<records>/<id>`.
  listeningIn?: string[]
  // The records folder of each Home card, by card id.
  cardRecords?: Record<string, string>
  // What the CLI answers, for a test that runs it.
  cli?: (binary: CliBinary, args: readonly string[], options?: CliOptions) => CliResult
  // What starting a run without a terminal answers, for a test that starts one.
  startRun?: Transport['startRun']
  // The usage a watcher is given at once.
  usage?: UsageEvent
}

// The fake, with what a test reads of it: the runs that were stopped, and ways to publish a line
// to the watchers of a run, a usage event to those of usage and a message to those of the brain.
export interface FakeTransport extends Transport {
  stoppedRuns: string[]
  emitRunLine(run: string, line: string): void
  publishUsage(event: UsageEvent): void
  publishBrain(message: BrainMessage): void
}

function unavailable(): never {
  throw new Error('not used by the tests')
}

// A Transport over `world` that records what is asked of it.
export function fakeTransport(world: FakeWorld): FakeTransport {
  const stoppedRuns: string[] = []
  const watchers = new Map<string, Set<(line: string) => void>>()
  const usageWatchers = new Set<(event: UsageEvent) => void>()
  const brainWatchers = new Set<(message: BrainMessage) => void>()
  let usage = world.usage
  const paths = Object.keys(world.files)

  function readDir(dir: string): Promise<DirEntry[]> {
    const prefix = dir.endsWith('/') ? dir : `${dir}/`
    const names = new Map<string, boolean>()
    for (const path of paths) {
      if (!path.startsWith(prefix)) continue
      const rest = path.slice(prefix.length)
      const slash = rest.indexOf('/')
      names.set(slash === -1 ? rest : rest.slice(0, slash), slash !== -1)
    }
    if (names.size === 0) return Promise.reject(new Error('not found'))
    return Promise.resolve([...names].map(([name, isDir]) => ({ name, isDir, mtimeMs: 0 })))
  }

  return {
    stoppedRuns,
    emitRunLine(run, line) {
      for (const onLine of watchers.get(run) ?? []) onLine(line)
    },
    publishUsage(event) {
      usage = event
      for (const onEvent of usageWatchers) onEvent(event)
    },
    watchUsage(onEvent) {
      usageWatchers.add(onEvent)
      if (usage !== undefined) onEvent(usage)
      return () => usageWatchers.delete(onEvent)
    },
    publishBrain(message) {
      for (const onMessage of brainWatchers) onMessage(message)
    },
    watchBrain(onMessage) {
      brainWatchers.add(onMessage)
      onMessage({ began: true })
      return () => brainWatchers.delete(onMessage)
    },
    stopAgentRun(run) {
      stoppedRuns.push(run)
      return Promise.resolve()
    },
    watchNoteRun(run, onLine) {
      const held = watchers.get(run) ?? new Set()
      held.add(onLine)
      watchers.set(run, held)
      return () => held.delete(onLine)
    },
    readText(path) {
      const text = world.files[path]
      return text === undefined ? Promise.reject(new Error('not found')) : Promise.resolve(text)
    },
    readDir,
    getPaths: () => Promise.resolve(world.paths),
    runRequest(id, _request, records): Promise<RunAnswer> {
      const listening =
        records === undefined
          ? world.listening?.includes(id)
          : world.listeningIn?.includes(`${records}/${id}`)
      return listening
        ? Promise.resolve({ ok: true, result: {} })
        : Promise.reject(new Error('the run is not listening'))
    },
    watch: unavailable,
    cli: (binary, args, options) =>
      world.cli === undefined ? unavailable() : Promise.resolve(world.cli(binary, args, options)),
    startRun: world.startRun ?? unavailable,
    stopRun: unavailable,
    answerRun: unavailable,
    pauseRun: unavailable,
    resumeRun: unavailable,
    continueRun: unavailable,
    homeCardFolder(card) {
      const records = world.cardRecords?.[card]
      return records === undefined
        ? Promise.reject(new Error('not used by the tests'))
        : Promise.resolve({ path: `${records}/folder`, records })
    },
    previewDraft: unavailable,
    writeDefinition: unavailable,
    saveDefinition: unavailable,
    deleteDefinition: unavailable,
    writeView: unavailable,
    writeSchema: unavailable,
    snapshotChanges: unavailable,
    folderPosition: unavailable,
    diffChanges: unavailable,
    listCommits: unavailable,
    commitChanges: unavailable,
    listBranches: unavailable,
    readChangedFile: unavailable,
    openChangedFile: unavailable,
    codeStates: unavailable,
    refreshCodeIndex: unavailable,
    generateDefinition: unavailable,
    createNote: unavailable,
    editNote: unavailable,
    fillRunInput: unavailable,
    restoreNote: unavailable,
    setNoteStatus: unavailable,
    listProjects: unavailable,
    addProject: unavailable,
    getDiagnosis: unavailable,
    listWorkspaces: unavailable,
    listSessions: unavailable,
    listModels: unavailable,
    refreshModels: unavailable,
    seedVault: unavailable,
    listConventions: unavailable,
    addConvention: unavailable,
    removeConvention: unavailable,
    inspectVault: unavailable,
    readVaultImage: unavailable,
    getIntegrations: unavailable,
    openTerminal: unavailable,
    listTerminals: unavailable,
    closeTerminal: unavailable,
    getConfig: (): Promise<AppConfig> => unavailable(),
    setConfig: unavailable,
  }
}
