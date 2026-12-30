// An interactive run an agent in one of the host's tabs asks for: its `synapse-pipeline` posts the
// arguments to `/agent-runs` with the runs token, and the host runs them in a terminal of its own.
// The answer is what the command would have given: the exit code, and the result or the failure line
// read from the run record. Its status and headers go as soon as the run has its terminal, the body
// when the run ends. A caller that goes away leaves the run going.
//
// The runs token lets its holder start an interactive run and nothing else.

import { randomBytes } from 'node:crypto'
import { readFile, stat } from 'node:fs/promises'
import type { IncomingMessage, ServerResponse } from 'node:http'
import { isAbsolute, join } from 'node:path'
import { z } from 'zod'
import { HostError } from '../shared/dispatch.ts'
import { loadConfig } from './config-store.ts'
import type { Environment } from './roots.ts'
import type { Ending, Sessions } from './terminal-sessions.ts'
import { drawRunId } from './terminal.ts'

const PATH = '/agent-runs'

// The arguments and the input together.
const MAX_BODY_BYTES = 8 * 1024 * 1024

// The options of `synapse-pipeline run` that take the argument after them as their value.
const WITH_VALUE = new Set([
  '--input',
  '--data',
  '--parent',
  '--depth',
  '--wait-limit',
  '--id',
  '--continue',
  '--name',
  '--harness',
  '--model',
  '--effort',
])

const bodySchema = z.object({
  args: z.array(z.string()),
  cwd: z.string().max(4096).refine(isAbsolute),
  input: z.string().optional(),
})

// What answering a request to `/agent-runs` needs.
export interface AgentRunsDeps {
  sessions: Pick<Sessions, 'startRun'>
  owner: string
  token: string
  environment: Environment
  configFile: string
}

// A new random runs token.
export function newAgentRunsToken(): string {
  return randomBytes(24).toString('hex')
}

// The variables a shell or harness tab gets, so that an agent's run in it reaches the host.
// `address` is the one the host listens on, as for the links.
export function agentRunsEnvironment(
  address: string,
  port: number,
  token: string,
): Record<string, string> {
  return {
    SYNAPSE_DESKTOP_RUNS: `http://${address}:${port}${PATH}`,
    SYNAPSE_DESKTOP_RUNS_TOKEN: token,
  }
}

interface RunArgs {
  pipeline?: string | undefined
  id?: string | undefined
  continued?: string | undefined
}

// What the host needs of the arguments of `run --interactive`, null for any other command. The
// program checks everything else and says what it refuses in the run's terminal.
function readArgs(args: string[]): RunArgs | null {
  if (args[0] !== 'run') return null
  const read: RunArgs = {}
  let interactive = false
  for (let at = 1; at < args.length; at++) {
    const arg = args[at] as string
    if (arg === '--interactive') interactive = true
    else if (WITH_VALUE.has(arg)) {
      at++
      if (arg === '--id') read.id = args[at]
      if (arg === '--continue') read.continued = args[at]
    } else if (!arg.startsWith('--')) read.pipeline = arg
  }
  return interactive ? read : null
}

const isRunId = (id: string) => /^[A-Za-z0-9_-]{1,64}$/.test(id)

const summarySchema = z.object({
  pipeline: z.string().optional(),
  status: z.string(),
  state: z.object({
    failure: z
      .object({
        kind: z.string(),
        step: z.string(),
        message: z.string(),
        reset: z.string().nullish(),
      })
      .nullish(),
  }),
})

// The text of the member `key` of the object `json` is, as it is written there, so that a result is
// given as the program prints it: a number keeps its form. `json` must be valid.
export function rawMember(json: string, key: string): string | null {
  // Strings whole, and the marks that open, close and separate.
  const tokens = /"(?:[^"\\]|\\.)*"|[{}[\]:,]/g
  let depth = 0
  let name: string | null = null
  let from: number | null = null
  let last = ''
  for (const match of json.matchAll(tokens)) {
    const token = match[0]
    if (depth === 1 && from !== null && (token === ',' || token === '}')) {
      return json.slice(from, match.index).trim()
    }
    if (token === '{' || token === '[') depth++
    else if (token === '}' || token === ']') depth--
    else if (depth === 1 && token === ':' && name === key) from = match.index + 1
    else if (depth === 1 && token.startsWith('"') && (last === '{' || last === ',')) {
      name = JSON.parse(token) as string
    }
    last = token
  }
  return null
}

// The record of a run, null when there is none that can be read.
async function recordOf(record: string) {
  try {
    const text = await readFile(join(record, 'execution.json'), 'utf8')
    return { text, summary: summarySchema.parse(JSON.parse(text)) }
  } catch {
    return null
  }
}

// What the events of a run have after their first `from` bytes.
async function eventsAfter(record: string, from: number): Promise<string> {
  const events = await readFile(join(record, 'events.jsonl')).catch(() => Buffer.alloc(0))
  return events.subarray(from).toString()
}

interface Outcome {
  code: number
  stdout: string
  stderr: string
}

// What the command gives for a run that ended: `record` is null when the command made or continued
// none, which is when it refused and said why in its terminal.
async function outcomeOf(id: string, record: string | null, ending: Ending): Promise<Outcome> {
  const held = record === null ? null : await recordOf(record)
  if (held === null) return { code: ending.code, stdout: '', stderr: ending.screen }
  const { status, state } = held.summary
  if (status === 'completed' && ending.code === 0) {
    const stateText = rawMember(held.text, 'state')
    const result = stateText === null ? null : rawMember(stateText, 'previous_output')
    return { code: 0, stdout: `${result ?? 'null'}\n`, stderr: '' }
  }
  // A program that was ended by a signal can exit with 0.
  const code = ending.code === 0 ? 1 : ending.code
  const failure = state.failure
  if (status === 'failed' && failure) {
    const reset = failure.reset ? ` (resets at ${failure.reset})` : ''
    const line = `error: step ${failure.step} failed: ${failure.kind}: ${failure.message}${reset}`
    return { code, stdout: '', stderr: `${line}\n` }
  }
  return { code, stdout: '', stderr: `error: run ${id} ended before it finished\n` }
}

// Starts the run, and returns what waits for its outcome. A refusal is a HostError.
async function startRun(
  body: z.infer<typeof bodySchema>,
  deps: AgentRunsDeps,
): Promise<() => Promise<Outcome>> {
  const read = readArgs(body.args)
  if (read === null) throw new HostError('bad_request', 'only run --interactive is taken')
  const asked = read.continued ?? read.id
  if (asked !== undefined && !isRunId(asked)) {
    throw new HostError('bad_request', 'a run id is 1 to 64 letters, digits, _ or -')
  }
  const { workDir } = await loadConfig(deps.configFile, deps.environment)
  if (workDir === null) throw new HostError('conflict', 'no work directory is set')
  const id = asked ?? drawRunId()
  const record = join(workDir, 'pipelines', id)
  const before = await recordOf(record)
  const known = (await stat(join(record, 'events.jsonl')).catch(() => null))?.size ?? 0
  const pipeline = read.continued === undefined ? read.pipeline : before?.summary.pipeline
  const { ended } = await deps.sessions.startRun(
    {
      session: `agent-${randomBytes(8).toString('hex')}`,
      title: (pipeline || id).slice(0, 100),
      cwd: body.cwd,
      pipeline,
      args: asked === undefined ? [...body.args, '--id', id] : body.args,
      input: body.input,
      executionId: id,
    },
    deps.owner,
  )
  return async () => {
    const ending = await ended
    // A record that was there is another run's, unless this command continued it.
    const own =
      read.continued === undefined
        ? before === null
        : (await eventsAfter(record, known)).includes('"run.continued"')
    return outcomeOf(id, own ? record : null, ending)
  }
}

function answer(res: ServerResponse, status: number, body: object): void {
  res.writeHead(status, { 'content-type': 'application/json' })
  res.end(JSON.stringify(body))
}

async function serveRun(text: string, res: ServerResponse, deps: AgentRunsDeps): Promise<void> {
  let body: z.infer<typeof bodySchema>
  try {
    body = bodySchema.parse(JSON.parse(text))
  } catch {
    answer(res, 400, { error: 'not a run' })
    return
  }
  let outcome: () => Promise<Outcome>
  try {
    outcome = await startRun(body, deps)
  } catch (error) {
    if (!(error instanceof HostError)) throw error
    answer(res, error.code === 'bad_request' ? 400 : 409, { error: error.message })
    return
  }
  res.writeHead(200, { 'content-type': 'application/json' })
  res.flushHeaders()
  res.end(JSON.stringify(await outcome()))
}

// Handles `POST /agent-runs` and answers true; any other request is left to the caller and answers
// false. A wrong token is 401, a body that is no interactive run 400, and a run the state of the
// host does not allow 409, each with `{"error": "<why>"}`.
export function handleAgentRuns(
  req: IncomingMessage,
  res: ServerResponse,
  deps: AgentRunsDeps,
): boolean {
  if (req.url !== PATH) return false
  if (req.method !== 'POST') {
    answer(res, 405, { error: 'only POST' })
    return true
  }
  if (req.headers.authorization !== `Bearer ${deps.token}`) {
    req.resume()
    answer(res, 401, { error: 'not allowed' })
    return true
  }
  const chunks: Buffer[] = []
  let size = 0
  req.on('data', (chunk: Buffer) => {
    size += chunk.length
    if (size <= MAX_BODY_BYTES) chunks.push(chunk)
  })
  req.on('end', () => {
    if (size > MAX_BODY_BYTES) {
      answer(res, 400, { error: 'the input is too large' })
      return
    }
    serveRun(Buffer.concat(chunks).toString('utf8'), res, deps).catch((error: unknown) => {
      console.error(error)
      // Once the headers are gone, a connection that is cut says the answer is lost.
      if (res.headersSent) res.destroy()
      else answer(res, 500, { error: 'the run could not be started' })
    })
  })
  return true
}
