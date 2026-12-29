// Running the Synapse binaries: only the subcommands listed here, never a shell.

import { execFile } from 'node:child_process'
import { delimiter } from 'node:path'
import type { AppConfig, CliBinary, CliResult } from '../shared/transport.ts'
import { sendInput } from './stdin.ts'

// What `cli` may run. Starting a run is `startRun`, not a subcommand of this.
const ALLOWED_SUBCOMMANDS: Record<CliBinary, readonly string[]> = {
  'synapse-pipeline': [
    'check',
    'show',
    'definitions',
    'list',
    'info',
    'changes',
    'cleanup',
    'name',
    'export',
    'import',
  ],
  synapse: [
    'brain',
    'callers',
    'config',
    'index',
    'personality',
    'projects',
    'schema',
    'vault-check',
    'vault-list',
    'vault-read',
    'vault-search',
    'vault-search-text',
    'vault-links',
    'vault-backlinks',
    'vault-doc-map',
  ],
}

const MAX_ARGS = 32
// `import` names each definition it replaces in an argument of its own.
const MAX_IMPORT_ARGS = 1000
const MAX_ARG_LENGTH = 4096
const TIMEOUT_MS = 30_000
const MAX_OUTPUT_BYTES = 8 * 1024 * 1024

// A setting's name: capitals, digits and underscores.
const SETTING_KEY = /^[A-Z][A-Z0-9_]*$/

// `config list [--format json|text]`, `config set <KEY> <value>` and
// `config unset <KEY>`, and nothing else of `synapse config`.
function refuseConfig(args: readonly string[]): string | null {
  const [, action, ...rest] = args
  if (action === 'list') {
    const plain = rest.length === 0
    const formatted =
      rest.length === 2 && rest[0] === '--format' && ['json', 'text'].includes(rest[1] ?? '')
    return plain || formatted ? null : 'config list takes only --format json or text'
  }
  if (action === 'set') {
    return rest.length === 2 && SETTING_KEY.test(rest[0] ?? '')
      ? null
      : 'config set takes a setting name and a value'
  }
  if (action === 'unset') {
    return rest.length === 1 && SETTING_KEY.test(rest[0] ?? '')
      ? null
      : 'config unset takes a setting name'
  }
  return 'config takes list, set or unset'
}

// `projects [list] [--format json|text]` and `projects add <name> <prefix>`, and nothing else.
function refuseProjects(args: readonly string[]): string | null {
  const [, ...rest] = args
  if (rest.length === 0 || (rest[0] === 'list' && rest.length === 1)) return null
  const formatted = (flags: readonly string[]) =>
    flags.length === 2 && flags[0] === '--format' && ['json', 'text'].includes(flags[1] ?? '')
  if (formatted(rest) || (rest[0] === 'list' && formatted(rest.slice(1)))) return null
  if (rest[0] === 'add') {
    const [, name, prefix] = rest
    return rest.length === 3 && plain(name, 64) && plain(prefix, 32)
      ? null
      : 'projects add takes a name and a prefix'
  }
  return 'projects takes list or add'
}

// The name of a definition, such as a pipeline, an agent or a view.
const DEFINITION_NAME = /^[A-Za-z][A-Za-z0-9_]*$/

// The options of `vault-search` and `vault-check`, each at most once, by name; a flag without a
// value maps to ''. Null when an option is unknown, repeated or lacks its value.
function vaultOptions(
  rest: readonly string[],
  takesValue: readonly string[],
  flags: readonly string[],
): Map<string, string> | null {
  const options = new Map<string, string>()
  for (let at = 0; at < rest.length; at++) {
    const name = rest[at] ?? ''
    if (options.has(name)) return null
    if (flags.includes(name)) {
      options.set(name, '')
    } else if (takesValue.includes(name) && at + 1 < rest.length) {
      options.set(name, rest[++at] ?? '')
    } else {
      return null
    }
  }
  return options
}

const FIELD_LIST = /^[A-Za-z0-9_.,-]{1,200}$/

// `vault-search` in the forms the CLI accepts: a rule on standard input with `--fields`; a view or
// a report by its id, from its file or from standard input with `--source -`; or the list of views
// or reports. Each may add `--format json|text`.
function refuseVaultSearch(rest: readonly string[]): string | null {
  const refusal =
    'vault-search takes only --fields, --view or --report with --source -, --views or --reports, and --format json or text'
  const options = vaultOptions(
    rest,
    ['--fields', '--format', '--view', '--report', '--source'],
    ['--views', '--reports'],
  )
  if (options === null) return refusal
  const format = options.get('--format')
  if (format !== undefined && !['json', 'text'].includes(format)) return refusal
  const source = options.get('--source')
  if (source !== undefined && source !== '-') return refusal
  const modes = ['--view', '--report', '--views', '--reports'].filter((mode) => options.has(mode))
  const fields = options.get('--fields')
  if (modes.length === 0) {
    return fields !== undefined && FIELD_LIST.test(fields) && source === undefined ? null : refusal
  }
  if (modes.length > 1 || fields !== undefined) return refusal
  const [mode] = modes
  if (mode === '--view' || mode === '--report') {
    return DEFINITION_NAME.test(options.get(mode) ?? '') ? null : refusal
  }
  return source === undefined ? null : refusal
}

// `vault-check --format json [--source -]`: the audit as JSON, of the vault or of the view or
// report text on standard input.
function refuseVaultCheck(rest: readonly string[]): string | null {
  const options = vaultOptions(rest, ['--format', '--source'], [])
  const source = options?.get('--source')
  return options?.get('--format') === 'json' && (source === undefined || source === '-')
    ? null
    : 'vault-check takes only --format json and --source -'
}

// The read-only commands of the vault. `vault-list` takes nothing; `vault-search` and
// `vault-check` take their options; each of the others takes one argument that is not a flag, a
// note's path or a search.
function refuseVault(args: readonly string[]): string | null {
  const [subcommand, ...rest] = args
  if (subcommand === 'vault-list') {
    return rest.length === 0 ? null : 'vault-list takes no arguments'
  }
  if (subcommand === 'vault-search') return refuseVaultSearch(rest)
  if (subcommand === 'vault-check') return refuseVaultCheck(rest)
  if (rest.length !== 1 || (rest[0] ?? '').startsWith('-') || (rest[0] ?? '') === '') {
    return `${subcommand ?? 'the command'} takes one argument that is not a flag`
  }
  return null
}

// A search term or a path: one argument that is not a flag.
function plain(arg: string | undefined, max: number): boolean {
  return arg !== undefined && arg !== '' && !arg.startsWith('-') && arg.length <= max
}

// A namespace of the code index, `repo@branch`, which is also the name of a folder. The name of a
// repository without a remote is that of its folder, so it can hold spaces.
const NAMESPACE = /^[^/\\\p{Cc}-][^/\\\p{Cc}]*@[^/\\\p{Cc}]+$/u

// What an argument has to be: this word, or one that passes the test.
type Expected = string | ((arg: string) => boolean)

const term: Expected = (arg) => plain(arg, 1024)
const count: Expected = (arg) => /^[0-9]{1,6}$/.test(arg)
const inNamespace: readonly Expected[] = ['--namespace', (arg) => NAMESPACE.test(arg)]

// The only forms of `index` and `callers` that run: they read an index that is there. A refresh is
// `code.refresh`, which has no time limit.
const INDEX_FORMS: readonly (readonly Expected[])[] = [
  ['index', 'map', '--json', ...inNamespace],
  ['index', 'show', term, '--json', ...inNamespace],
  ['index', 'show', term, '--cluster', '--json', ...inNamespace],
  ['index', 'find', term, '--limit', count, '--json', ...inNamespace],
  ['callers', term, '--json', '--limit', count, ...inNamespace],
  ['callers', term, '--defs', '--json', '--limit', count, ...inNamespace],
]

function refuseIndex(args: readonly string[]): string | null {
  const fits = INDEX_FORMS.some(
    (form) =>
      form.length === args.length &&
      form.every((expected, at) => {
        const arg = args[at] ?? ''
        return typeof expected === 'string' ? arg === expected : expected(arg)
      }),
  )
  return fits
    ? null
    : 'of the code index only map, show, find and callers run, with --json and --namespace'
}

// `export <name>`. It prints the export and the page saves it, so `--out` is not for this host.
function refuseExport(args: readonly string[]): string | null {
  const [, ...rest] = args
  return rest.length === 1 && DEFINITION_NAME.test(rest[0] ?? '')
    ? null
    : 'export takes one pipeline name'
}

// `import - --json [--dry-run] [--replace <name>...]`. The page sends the text of an export, so a
// file is never read here.
function refuseImport(args: readonly string[]): string | null {
  const [, source, format, ...rest] = args
  if (source !== '-') return 'import reads only standard input'
  const options = rest[0] === '--dry-run' ? rest.slice(1) : rest
  const [flag, ...names] = options
  const replaces =
    flag === '--replace' && names.length > 0 && names.every((name) => DEFINITION_NAME.test(name))
  return format === '--json' && (flag === undefined || replaces)
    ? null
    : 'import takes only - and --json, then --dry-run and --replace with names'
}

// A schema's id: two or more `/`-separated segments of letters, digits, `_` and `-`, as
// `Is_Safe_Schema_Id` of the CLI has it.
const SCHEMA_ID = /^[A-Za-z0-9_-]+(\/[A-Za-z0-9_-]+)+$/
// The kind of a new schema: lower case, digits and `-`, starting with a letter.
const SCHEMA_KIND = /^[a-z][a-z0-9-]*$/

// `schema list --json`, `schema show <id> --json`, `schema check - --json` and
// `schema new <kind> --json`, and nothing else of `synapse schema`.
function refuseSchema(args: readonly string[]): string | null {
  const [, action, ...rest] = args
  const fits =
    (action === 'list' && rest.length === 1 && rest[0] === '--json') ||
    (action === 'show' &&
      rest.length === 2 &&
      SCHEMA_ID.test(rest[0] ?? '') &&
      rest[1] === '--json') ||
    (action === 'check' && rest.length === 2 && rest[0] === '-' && rest[1] === '--json') ||
    (action === 'new' &&
      rest.length === 2 &&
      SCHEMA_KIND.test(rest[0] ?? '') &&
      rest[1] === '--json')
  return fits ? null : 'schema takes list, show <id>, check - or new <kind>, each with --json'
}

// The id of a fragment, and that of anything the brain can forget.
const FRAGMENT_ID = /^f-[0-9a-f]{8}$/
const BRAIN_ID = /^[efi]-[0-9a-f]{8}$/
// A time in UTC, such as 2026-01-31T09:00:00Z.
const UTC_TIME = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/

// Five forms and nothing else of `synapse brain`: `brain list --format json`,
// `brain log --since <time> --format json`, `brain pin <fragment>`, `brain unpin <fragment>`
// and `brain forget <fragment, intention or experience>`.
function refuseBrain(args: readonly string[]): string | null {
  const [, action, ...rest] = args
  const [first = '', second] = rest
  const fits =
    (action === 'list' && rest.length === 2 && first === '--format' && second === 'json') ||
    (action === 'log' &&
      rest.length === 4 &&
      first === '--since' &&
      UTC_TIME.test(second ?? '') &&
      rest[2] === '--format' &&
      rest[3] === 'json') ||
    ((action === 'pin' || action === 'unpin') && rest.length === 1 && FRAGMENT_ID.test(first)) ||
    (action === 'forget' && rest.length === 1 && BRAIN_ID.test(first))
  return fits
    ? null
    : 'brain takes only list with --format json, log with --since <time> and --format json, or pin, unpin or forget with an id'
}

// `personality show --format json` and nothing else of `synapse personality`: the app only looks.
function refusePersonality(args: readonly string[]): string | null {
  const [, action, flag, format] = args
  return args.length === 4 && action === 'show' && flag === '--format' && format === 'json'
    ? null
    : 'personality takes only show with --format json'
}

// The reason the call is refused, or null when it may run.
export function refuseCli(binary: CliBinary, args: readonly string[]): string | null {
  const [subcommand] = args
  if (subcommand === undefined) return 'a subcommand is required'
  if (!ALLOWED_SUBCOMMANDS[binary].includes(subcommand)) {
    return `${binary} ${subcommand} is not allowed`
  }
  const importing = binary === 'synapse-pipeline' && subcommand === 'import'
  if (args.length > (importing ? MAX_IMPORT_ARGS : MAX_ARGS)) return 'too many arguments'
  if (args.some((a) => a.length > MAX_ARG_LENGTH || a.includes('\0'))) {
    return 'an argument is too long or holds a NUL'
  }
  if (binary === 'synapse-pipeline') {
    if (subcommand === 'export') return refuseExport(args)
    return importing ? refuseImport(args) : null
  }
  if (subcommand === 'brain') return refuseBrain(args)
  if (subcommand === 'personality') return refusePersonality(args)
  if (subcommand === 'projects') return refuseProjects(args)
  if (subcommand === 'schema') return refuseSchema(args)
  if (subcommand === 'index' || subcommand === 'callers') return refuseIndex(args)
  if (subcommand?.startsWith('vault-')) return refuseVault(args)
  return refuseConfig(args)
}

// One run of a Synapse binary.
export interface CliRun {
  binary: CliBinary
  args: readonly string[]
  stdin?: string
  config: AppConfig
  // Variables set after the others, to point the program somewhere else.
  env?: Record<string, string>
  // The folder to run in, for the commands that work on the repository there.
  cwd?: string
}

// The environment a Synapse binary runs in: the work directory and the
// definition directories the user set up in the app come before those the
// process already had, and the variables the user set are over all of it.
export function cliEnvironment(base: NodeJS.ProcessEnv, config: AppConfig): NodeJS.ProcessEnv {
  const env = { ...base }
  if (config.workDir !== null) env.SYNAPSE_WORK_DIR = config.workDir
  if (config.definitionPaths.length > 0) {
    const inherited = (base.SYNAPSE_PIPELINE_PATH ?? '').split(delimiter)
    env.SYNAPSE_PIPELINE_PATH = [...config.definitionPaths, ...inherited]
      .filter(Boolean)
      .join(delimiter)
  }
  // The variables the user set in the app come last, so that they win.
  return { ...env, ...config.env }
}

// Runs a Synapse binary and gives its exit code and output.
export type CliRunner = (run: CliRun) => Promise<CliResult>

// The binary is looked up on PATH. A non-zero exit is a result, not an error.
export const runCli: CliRunner = ({ binary, args, stdin, config, env: extra, cwd }) =>
  new Promise((resolve, reject) => {
    const env = { ...cliEnvironment(process.env, config), ...extra }
    const child = execFile(
      binary,
      [...args],
      { env, cwd, timeout: TIMEOUT_MS, maxBuffer: MAX_OUTPUT_BYTES },
      (error, stdout, stderr) => {
        if (error === null) {
          resolve({ code: 0, stdout, stderr })
        } else if (typeof error.code === 'number') {
          resolve({ code: error.code, stdout, stderr })
        } else {
          reject(new Error(`${binary} could not be run: ${error.message}`))
        }
      },
    )
    sendInput(child.stdin, stdin ?? '')
  })

// The most an image read from the vault may be.
export const MAX_IMAGE_BYTES = 10 * 1024 * 1024

// What a run gave when its output is kept as bytes.
export interface CliBytesResult {
  code: number
  stdout: Buffer
  stderr: string
  // The output passed MAX_IMAGE_BYTES and the program was stopped.
  tooLarge: boolean
}

// Runs a Synapse binary with no input and keeps its output as bytes.
export type CliBytesRunner = (run: Omit<CliRun, 'stdin'>) => Promise<CliBytesResult>

// Like `runCli`, but the output is kept as bytes, for a file that is not text.
export const runCliBytes: CliBytesRunner = ({ binary, args, config, env: extra, cwd }) =>
  new Promise((resolve, reject) => {
    const env = { ...cliEnvironment(process.env, config), ...extra }
    const child = execFile(
      binary,
      [...args],
      { env, cwd, timeout: TIMEOUT_MS, maxBuffer: MAX_IMAGE_BYTES, encoding: 'buffer' },
      (error, stdout, stderr) => {
        const text = stderr.toString('utf8')
        if (error === null) {
          resolve({ code: 0, stdout, stderr: text, tooLarge: false })
        } else if (error.code === 'ERR_CHILD_PROCESS_STDIO_MAXBUFFER') {
          resolve({ code: 1, stdout: Buffer.alloc(0), stderr: text, tooLarge: true })
        } else if (typeof error.code === 'number') {
          resolve({ code: error.code, stdout, stderr: text, tooLarge: false })
        } else {
          reject(new Error(`${binary} could not be run: ${error.message}`))
        }
      },
    )
    child.stdin?.end()
  })
