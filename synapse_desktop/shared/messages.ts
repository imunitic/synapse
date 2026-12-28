// Every request a client can make of a host: its name, the parameters it takes and the result it
// has. The two hosts and the frontend read this table, so a message is defined once. A request
// that has nothing to say answers `null`.

import { z } from 'zod'
import { runIdSchema } from './protocol.ts'
import {
  changedFileBytesSchema,
  commitIdSchema,
  branchListSchema,
  commitLogSchema,
  folderChangesSchema,
  folderPositionSchema,
  objectIdSchema,
  snapshotSchema,
  treeIdSchema,
} from './changes.ts'
import {
  terminalAttachSchema,
  terminalInfoSchema,
  terminalStartSchema,
  sessionIdSchema,
} from './terminal.ts'
import {
  appConfigSchema,
  definitionNameSchema,
  executionIdSchema,
  harnessSchema,
  homeCardIdSchema,
  modelSchema,
  runPauseParamsSchema,
  runReplyParamsSchema,
  runRequestSchema,
  runSelectionSchema,
} from './calls.ts'
import { effortSchema } from './efforts.ts'

const text = z.string()
const path = z.string().min(1).max(4096)
const draftText = z.string().max(200_000)
const viewKindSchema = z.enum(['view', 'report'])
// A note schema's id, such as `meeting-note/v1`: two or more `/`-separated segments of letters,
// digits, `_` and `-`, as `Is_Safe_Schema_Id` of the CLI has it.
const schemaIdSchema = z.string().regex(/^[A-Za-z0-9_-]+(\/[A-Za-z0-9_-]+)+$/)
// What `schema.write` writes: a schema of the vault, or the vault's override of a shipped schema.
const schemaTargetSchema = z.enum(['schema', 'override'])
const nullResult = z.null()

// What a task note's `status` may be.
export const noteStatusSchema = z.enum(['TODO', 'IN-PROGRESS', 'REVIEW', 'DONE', 'CANCELED'])
// The status of a task note.
export type NoteStatus = z.infer<typeof noteStatusSchema>

// What the request says about a model and a harness to run it.
const agentChoice = {
  harness: harnessSchema.optional(),
  model: modelSchema.optional(),
  effort: effortSchema.optional(),
}

// ---------------------------------------------------------------------------------------------
// What the messages answer
// ---------------------------------------------------------------------------------------------

export const dirEntrySchema = z.object({
  name: z.string(),
  isDir: z.boolean(),
  mtimeMs: z.number(),
})

export const cliResultSchema = z.object({
  code: z.number().int(),
  stdout: z.string(),
  stderr: z.string(),
})

// How the code index of a folder's repository stands: `none` without a repository, `missing` without
// an index, `failed` when the host's last refresh failed and there is no index.
export const codeIndexStateSchema = z.object({
  folder: z.string(),
  state: z.enum(['none', 'missing', 'current', 'behind', 'running', 'failed']),
  // The index that can be read, also while it is refreshed.
  namespace: z.string().nullable(),
  // When that index was built and of which commit: another text is another index.
  stamp: z.string().nullable(),
  // The repository's top folder.
  root: z.string().nullable(),
  // Why the last refresh failed, while the index is not current.
  error: z.string().nullable(),
})

export const appPathsSchema = z.object({
  definitionDirs: z.array(z.string()),
  recordsDir: z.string().nullable(),
})

const configAnswerSchema = z.object({ config: appConfigSchema, paths: appPathsSchema })

const projectListSchema = z.object({
  projects: z.array(z.object({ name: z.string(), prefix: z.string() })),
  file: z.string(),
})

const conventionSchema = z.object({
  id: z.string(),
  group: z.enum(['Vault', 'Code graph', 'Prompts']),
  title: z.string(),
  about: z.string(),
  file: z.string(),
  exists: z.boolean(),
  editable: z.boolean(),
  entries: z.array(z.object({ text: z.string(), detail: z.string().optional() })),
  problem: z.string().nullable(),
})

const conventionListSchema = z.object({ conventions: z.array(conventionSchema) })

export const modelCatalogSchema = z.object({
  models: z.array(
    z.object({
      id: z.string(),
      provider: z.string().nullable(),
      available: z.boolean(),
      detail: z.string().nullable(),
    }),
  ),
  note: z.string().nullable(),
  readAt: z.string().nullable(),
})

const pastSessionsSchema = z.object({
  Claude: z.array(
    z.object({
      id: z.string(),
      path: z.string(),
      title: z.string().nullable(),
      lastUsed: z.string().nullable(),
    }),
  ),
  Codex: z.array(
    z.object({
      id: z.string(),
      path: z.string(),
      title: z.string().nullable(),
      lastUsed: z.string().nullable(),
    }),
  ),
  Opencode: z.array(
    z.object({
      id: z.string(),
      path: z.string(),
      title: z.string().nullable(),
      lastUsed: z.string().nullable(),
    }),
  ),
})

const workspaceList = z.array(z.object({ path: z.string(), lastUsed: z.string().nullable() }))

const workspacesSchema = z.object({
  Claude: workspaceList,
  Codex: workspaceList,
  Opencode: workspaceList,
})

const noteEditSchema = z.object({
  before: z.string(),
  after: z.string(),
  touched: z.array(z.string()),
})

const vaultInfoSchema = z.object({
  path: z.string(),
  exists: z.boolean(),
  hasIndex: z.boolean(),
  isGit: z.boolean(),
  notes: z.number().int().nonnegative(),
  capped: z.boolean(),
})

const runAnswerSchema = z.union([
  z.object({ ok: z.literal(true), result: z.unknown() }),
  z.object({ ok: z.literal(false), error: z.string() }),
])

const diagnosisSchema = z.object({
  findings: z.array(
    z.object({
      key: z.string(),
      name: z.string(),
      status: z.enum(['ok', 'warn', 'fail']),
      detail: z.string(),
      value: z.string(),
    }),
  ),
  counts: z.object({
    ok: z.number().int().nonnegative(),
    warn: z.number().int().nonnegative(),
    fail: z.number().int().nonnegative(),
  }),
})

const integrationsSchema = z.object({
  bundled: z.object({
    version: z.string().nullable(),
    hook: z.string().nullable(),
    contentRoot: z.string().nullable(),
    pipelineRoot: z.string().nullable(),
  }),
  harnesses: z.array(
    z.object({
      harness: harnessSchema,
      state: z.enum(['absent', 'current', 'different', 'broken', 'installed', 'newer']),
      hook: z.string().nullable(),
      version: z.string().nullable(),
    }),
  ),
})

// ---------------------------------------------------------------------------------------------
// The table
// ---------------------------------------------------------------------------------------------

interface Message {
  params: z.ZodType
  result: z.ZodType
}

// One version of a file of a repository.
const fileVersionParams = z.object({
  folder: path,
  path,
  at: objectIdSchema.optional(),
  parent: z.boolean().optional(),
})

export const messages = {
  // Files, within the folders the host allows.
  'fs.read': { params: z.object({ path: z.string() }), result: z.object({ text }) },
  'fs.list': {
    params: z.object({ path: z.string() }),
    result: z.object({ entries: z.array(dirEntrySchema) }),
  },

  // A program of Synapse, from the allowlist the host keeps.
  cli: {
    params: z.object({
      binary: z.enum(['synapse-pipeline', 'synapse']),
      args: z.array(z.string()),
      stdin: z.string().optional(),
    }),
    result: cliResultSchema,
  },

  // The settings, and where the app looks.
  'config.get': { params: z.object({}), result: configAnswerSchema },
  'config.set': {
    params: z.object({ patch: appConfigSchema.partial() }),
    result: configAnswerSchema,
  },

  // The projects and the conventions, each a list that is read, added to and taken from.
  'registry.list': {
    params: z.object({ kind: z.enum(['projects', 'conventions']) }),
    result: z.union([
      z.object({ kind: z.literal('projects'), list: projectListSchema }),
      z.object({ kind: z.literal('conventions'), list: conventionListSchema }),
    ]),
  },
  'registry.add': {
    params: z.discriminatedUnion('kind', [
      z.object({
        kind: z.literal('projects'),
        name: z.string().min(1).max(64),
        prefix: z.string().min(1).max(32),
      }),
      z.object({
        kind: z.literal('conventions'),
        id: z.string().min(1).max(64),
        entry: z.string().min(1).max(1000),
      }),
    ]),
    result: z.union([
      z.object({ kind: z.literal('projects'), list: projectListSchema }),
      z.object({ kind: z.literal('conventions'), list: conventionListSchema }),
    ]),
  },
  'registry.remove': {
    params: z.object({
      kind: z.literal('conventions'),
      id: z.string().min(1).max(64),
      entry: z.string().min(1).max(1000),
    }),
    result: z.object({ kind: z.literal('conventions'), list: conventionListSchema }),
  },

  // What the harnesses know: their models, and the sessions and folders they remember.
  'models.get': {
    params: z.object({ harness: harnessSchema, refresh: z.boolean().optional() }),
    result: modelCatalogSchema,
  },
  'history.get': {
    params: z.object({ what: z.enum(['sessions', 'workspaces']) }),
    result: z.union([
      z.object({ what: z.literal('sessions'), sessions: pastSessionsSchema }),
      z.object({ what: z.literal('workspaces'), workspaces: workspacesSchema }),
    ]),
  },

  // An agent writes something: a definition, a note, a change to a note, the input of a run.
  'agent.run': {
    params: z.discriminatedUnion('kind', [
      z.object({
        kind: z.literal('definition'),
        what: z.enum(['pipeline', 'system', 'agent', 'prompt', 'view', 'report', 'schema']),
        prompt: z.string().min(1).max(20_000),
        ...agentChoice,
        current: draftText.optional(),
        definitions: z
          .array(
            z.object({
              name: definitionNameSchema,
              kind: z.enum(['pipeline', 'system', 'agent', 'prompt', 'view', 'report', 'schema']),
            }),
          )
          .max(1000),
        run: runIdSchema.optional(),
      }),
      z.object({
        kind: z.literal('note'),
        what: z.enum(['note', 'task', 'design']),
        prompt: z.string().min(1).max(20_000),
        ...agentChoice,
        project: z.string().min(1).max(64).optional(),
        // The schema the note declares, whose starting note it is written from.
        schema: schemaIdSchema.optional(),
        run: runIdSchema.optional(),
      }),
      z.object({
        kind: z.literal('note-edit'),
        path: z.string().min(1).max(1024),
        prompt: z.string().min(1).max(20_000),
        ...agentChoice,
        run: runIdSchema.optional(),
      }),
      z.object({
        kind: z.literal('run-input'),
        pipeline: definitionNameSchema,
        prompt: z.string().min(1).max(20_000),
        ...agentChoice,
        // The JSON in the editor now, which the description may add to.
        current: draftText.optional(),
        run: runIdSchema.optional(),
      }),
    ]),
    result: z.union([
      z.object({ kind: z.literal('definition'), text }),
      z.object({ kind: z.literal('note'), path: z.string() }),
      z.object({ kind: z.literal('note-edit'), edit: noteEditSchema }),
      z.object({ kind: z.literal('run-input'), text }),
    ]),
  },
  // Ends the run of an agent that has this id; an id that is not running is not an error.
  'agent.stop': { params: z.object({ run: runIdSchema }), result: nullResult },
  // Sets the status of a task note, which only a person does: an agent that changes a note never
  // sets DONE, so this is not one of the things an agent is asked to do.
  'note.status': {
    params: z.object({ path: z.string().min(1).max(1024), status: noteStatusSchema }),
    result: nullResult,
  },
  'note.restore': {
    params: z.object({
      path: z.string().min(1).max(1024),
      before: draftText,
      after: draftText,
    }),
    result: nullResult,
  },

  // Definitions: looked at as a draft, and written as new or in place of what was read.
  'definition.preview': {
    params: z.object({
      draft: z.object({
        kind: z.enum(['pipeline', 'system', 'agent', 'prompt']),
        name: definitionNameSchema,
        text: draftText,
      }),
    }),
    result: cliResultSchema,
  },
  'definition.write': {
    params: z.union([
      z.object({
        mode: z.literal('create'),
        kind: z.literal('definition'),
        name: definitionNameSchema,
        text: draftText,
      }),
      // Refused when the file is not what the caller read.
      z.object({
        mode: z.literal('replace'),
        path: z.string(),
        previous: draftText,
        text: draftText,
      }),
      // A definition file is removed.
      z.object({ mode: z.literal('delete'), path: z.string() }),
    ]),
    result: z.object({ path: z.string() }),
  },
  // A view or report of the vault, in `<vault>/.synapse/views/<id>.synapse` or
  // `<vault>/.synapse/reports/<id>.synapse`: the id is the only part of the path that is given.
  'view.write': {
    params: z.union([
      // Refused when the file is there.
      z.object({
        mode: z.literal('new'),
        kind: viewKindSchema,
        id: definitionNameSchema,
        text: draftText,
      }),
      // Refused when the file is not what the caller read.
      z.object({
        mode: z.literal('replace'),
        kind: viewKindSchema,
        id: definitionNameSchema,
        previous: draftText,
        text: draftText,
      }),
      z.object({ mode: z.literal('delete'), kind: viewKindSchema, id: definitionNameSchema }),
    ]),
    result: z.object({ path: z.string() }),
  },
  // A note schema of the vault, in `<vault>/.synapse/schema/<id>.synapse`, or with the target
  // `override` the vault's override of a shipped schema, in
  // `<vault>/.synapse/schema-overrides/<id>.synapse`: the id is the only part of the path that is
  // given. A new schema is made by `synapse schema new`, never by this message; a new override is.
  'schema.write': {
    params: z.union([
      // Refused when the file is there.
      z.object({
        mode: z.literal('create'),
        target: z.literal('override'),
        id: schemaIdSchema,
        text: draftText,
      }),
      // Refused when the file is not what the caller read.
      z.object({
        mode: z.literal('replace'),
        target: schemaTargetSchema.optional(),
        id: schemaIdSchema,
        previous: draftText,
        text: draftText,
      }),
      z.object({
        mode: z.literal('delete'),
        target: schemaTargetSchema.optional(),
        id: schemaIdSchema,
      }),
    ]),
    result: z.object({ path: z.string() }),
  },

  // Runs of a pipeline.
  'run.start': {
    params: z.object({
      pipeline: z.string().regex(/^[A-Za-z][A-Za-z0-9_]*$/),
      input: z.unknown(),
      folder: z.string().optional(),
      // The run's name; the engine checks it (`run --name`).
      runName: z.string().min(1).max(480).optional(),
      selection: runSelectionSchema.optional(),
      // A Home card's records folder, `<work dir>/home-records/<card id>`: the run is recorded under it.
      records: z.string().min(1).max(4096).optional(),
    }),
    result: z.object({ executionId: z.string() }),
  },
  'run.stop': { params: z.object({ executionId: executionIdSchema }), result: nullResult },
  // A run that waits without a terminal is answered, or told to take its edge; an error carries what
  // `synapse-pipeline answer` said on standard error.
  'run.answer': { params: runReplyParamsSchema, result: z.object({ ok: z.literal(true) }) },
  // A run is held before its next step, or goes on; an error carries what `synapse-pipeline pause`
  // or `resume` said on standard error.
  'run.pause': { params: runPauseParamsSchema, result: z.object({ ok: z.literal(true) }) },
  'run.resume': { params: runPauseParamsSchema, result: z.object({ ok: z.literal(true) }) },
  // A run that failed or was interrupted goes on from the step it was in, as a run this host started;
  // an error carries what `synapse-pipeline run --continue` said on standard error.
  'run.continue': { params: runPauseParamsSchema, result: z.object({ ok: z.literal(true) }) },
  'run.ask': {
    params: z.object({
      executionId: executionIdSchema,
      request: runRequestSchema,
      // The records folder of a Home card whose run this is, as `home.folder` gave it.
      records: z.string().min(1).max(4096).optional(),
    }),
    result: runAnswerSchema,
  },

  // The scratchpad folder of a Home card, `<work dir>/home/<card id>`, and the folder its runs are
  // recorded in, `<work dir>/home-records/<card id>`, each made when it is not there.
  'home.folder': {
    params: z.object({ card: homeCardIdSchema }),
    result: z.object({ path: z.string(), records: z.string() }),
  },

  // The folder of a vault.
  'vault.inspect': { params: z.object({ path }), result: vaultInfoSchema },
  'vault.seed': { params: z.object({ path }), result: vaultInfoSchema },
  // One image of the vault, by its vault-relative path, as base64.
  'vault.image': {
    params: z.object({ path: z.string().min(1).max(4096) }),
    result: z.object({
      mime: z.enum(['image/png', 'image/jpeg', 'image/gif', 'image/webp']),
      base64: z.string(),
    }),
  },

  // Terminal sessions, which the host holds. What is typed and what the program prints go on the
  // stream of the session, which a start or an attach opens.
  'terminal.start': { params: terminalStartSchema, result: terminalInfoSchema },
  'terminal.attach': { params: terminalAttachSchema, result: terminalInfoSchema },
  'terminal.list': {
    params: z.object({}),
    result: z.object({ sessions: z.array(terminalInfoSchema) }),
  },
  // Ends the session and its program.
  'terminal.close': { params: z.object({ session: sessionIdSchema }), result: nullResult },

  // What changed in a folder's working tree. `changes.snapshot` is the tree of the last commit, the
  // empty tree before there is one, so that everything not committed is a change; it is null when
  // the folder is not in a git repository, and comes with where HEAD is. The changes are those since
  // a snapshot.
  'changes.snapshot': { params: z.object({ folder: path }), result: snapshotSchema },
  // Where a folder is, for the bar under a terminal: its repository, HEAD and the lines changed
  // against HEAD.
  'changes.position': { params: z.object({ folder: path }), result: folderPositionSchema },
  'changes.diff': {
    params: z.object({ folder: path, before: treeIdSchema, path: path.optional() }),
    result: folderChangesSchema,
  },
  // The commits of the branch a folder is on, newest first along the first parent, `limit` at a
  // time; `before` is the last one already listed, and the answer starts after it. A `query` that is
  // the name of a local branch lists that branch's commits instead. With any other `query`,
  // only those whose message, author or a changed file's path contains it, ignoring case; the first
  // page also has `named`, the commit the query names as a commit-ish, on the branch or not.
  // Read-only.
  'changes.log': {
    params: z.object({
      folder: path,
      limit: z.number().int().min(1).max(200),
      before: commitIdSchema.optional(),
      query: z.string().min(1).max(200).optional(),
    }),
    result: commitLogSchema,
  },
  // The local branches of the repository a folder is in, at most 500; none outside one. Read-only.
  'changes.branches': { params: z.object({ folder: path }), result: branchListSchema },
  // What a commit changed against its first parent, or against the empty tree for the first
  // commit; with a path, that file's whole patch.
  'changes.commit': {
    params: z.object({ folder: path, commit: commitIdSchema, path: path.optional() }),
    result: folderChangesSchema,
  },
  // The bytes of one version of a file, which `path` names from the root of the repository; a path
  // inside `.git` is refused.
  // With `at`, a commit or a tree, they are that object's, and with `parent` too those of its first
  // parent; without `at`, those of the file on disk. Read-only.
  'changes.file': { params: fileVersionParams, result: changedFileBytesSchema },
  // Opens one version of a PNG, JPEG, GIF or WebP file, named as for `changes.file`, in the
  // system's default application for it. A version in a commit is opened from a temporary file.
  'changes.open': { params: fileVersionParams, result: nullResult },

  // The code index of the repository each folder is in, in the order asked. What an index holds is
  // read through `cli`.
  'code.states': {
    params: z.object({ folders: z.array(path).min(1).max(32) }),
    result: z.object({ states: z.array(codeIndexStateSchema) }),
  },
  // Starts bringing the index of the folder's repository up to date and answers at once; while one
  // runs for that repository nothing more is started. `code.states` says how it goes.
  'code.refresh': { params: z.object({ folder: path }), result: nullResult },

  // The host itself.
  diagnose: { params: z.object({}), result: diagnosisSchema },
  integrations: { params: z.object({}), result: integrationsSchema },
} as const satisfies Record<string, Message>

// The name of a message.
export type MessageName = keyof typeof messages

// What a caller gives for a message.
export type Params<N extends MessageName> = z.input<(typeof messages)[N]['params']>

// What a message is answered with.
export type Result<N extends MessageName> = z.output<(typeof messages)[N]['result']>

// Whether a string names a message.
export function isMessageName(name: string): name is MessageName {
  return Object.hasOwn(messages, name)
}

// Where each of the methods of the interface the pages used is now: a message, an event topic or
// a stream. A method that has a place inside a message says which.
export const methodHomes = {
  readText: 'fs.read',
  readDir: 'fs.list',
  watch: 'subscribe',
  watchUsage: 'subscribe',
  watchBrain: 'subscribe',
  runRequest: 'run.ask',
  cli: 'cli',
  previewDraft: 'definition.preview',
  writeDefinition: 'definition.write',
  saveDefinition: 'definition.write',
  deleteDefinition: 'definition.write',
  writeView: 'view.write',
  writeSchema: 'schema.write',
  generateDefinition: 'agent.run',
  createNote: 'agent.run',
  editNote: 'agent.run',
  stopAgentRun: 'agent.stop',
  restoreNote: 'note.restore',
  setNoteStatus: 'note.status',
  listProjects: 'registry.list',
  addProject: 'registry.add',
  getDiagnosis: 'diagnose',
  listWorkspaces: 'history.get',
  listModels: 'models.get',
  refreshModels: 'models.get',
  listSessions: 'history.get',
  seedVault: 'vault.seed',
  listConventions: 'registry.list',
  addConvention: 'registry.add',
  removeConvention: 'registry.remove',
  snapshotChanges: 'changes.snapshot',
  folderPosition: 'changes.position',
  diffChanges: 'changes.diff',
  readChangedFile: 'changes.file',
  openChangedFile: 'changes.open',
  openTerminal: 'terminal.start',
  listTerminals: 'terminal.list',
  startRun: 'run.start',
  stopRun: 'run.stop',
  answerRun: 'run.answer',
  pauseRun: 'run.pause',
  resumeRun: 'run.resume',
  continueRun: 'run.continue',
  homeCardFolder: 'home.folder',
  inspectVault: 'vault.inspect',
  readVaultImage: 'vault.image',
  getIntegrations: 'integrations',
  getConfig: 'config.get',
  getPaths: 'config.get',
  setConfig: 'config.set',
} as const satisfies Record<string, MessageName | 'subscribe'>
