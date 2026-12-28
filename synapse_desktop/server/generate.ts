// Having an agent write the text of a definition from a description. The agent
// is a headless session with no tools: it answers with text, which the editor
// shows and the program then checks like any other text.

import { execFile } from 'node:child_process'
import { access, readFile, realpath } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { delimiter, dirname, join } from 'node:path'
import type { CliResult, GenerateRequest, Harness } from '../shared/transport.ts'
import { modelArgs } from './harness-args.ts'
import { findContentRoot } from './inject.ts'
import { lineSplitter, streamText } from './note-agent.ts'
import { sendInput } from './stdin.ts'

const TIMEOUT_MS = 180_000
const MAX_OUTPUT_BYTES = 1024 * 1024

// One headless session of a harness.
export interface AgentRun {
  // Variables set in the app, over those the server has.
  env?: Record<string, string>
  harness: Harness
  // The model the session is asked to use; the harness's own when absent.
  model?: string
  // The effort the session is asked for; the harness's own when absent.
  effort?: string
  // Added to the session's own instructions.
  system: string
  prompt: string
  // Ends the session when aborted; the result is then code 143.
  signal?: AbortSignal
  // Called with each line the session prints, as it prints it. The session then prints its events
  // as JSON lines, and the stdout of the result is the final text.
  onLine?: (line: string) => void
}

// Runs a headless session and gives its exit code and output.
export type AgentRunner = (run: AgentRun) => Promise<CliResult>

// A skill or reference the prompt is made from is not installed where the program is.
export class SkillNotFound extends Error {}
// The agent gave no usable text, or the skill it is told from has an unknown layout.
export class GenerationFailed extends Error {}

// The program a session is started with, and what it is given.
export interface AgentCommand {
  program: string
  args: string[]
  env: Record<string, string>
  stdin: string
}

// The headless session of a harness that can read and answer but not change
// anything or run anything. Codex and OpenCode have no flag for added
// instructions, so those go in front of the prompt.
export function agentCommand({
  harness,
  model,
  effort,
  system,
  prompt,
  onLine,
}: AgentRun): AgentCommand {
  const together = `${system}\n\n${prompt}`
  switch (harness) {
    case 'Claude':
      return {
        program: 'claude',
        args: [
          '-p',
          '--output-format',
          onLine === undefined ? 'text' : 'stream-json',
          ...(onLine === undefined ? [] : ['--verbose']),
          '--no-session-persistence',
          '--permission-mode',
          'dontAsk',
          '--tools',
          '',
          '--append-system-prompt',
          system,
          ...modelArgs(harness, model, effort),
        ],
        env: {},
        stdin: prompt,
      }
    case 'Codex':
      return {
        program: 'codex',
        args: [
          'exec',
          ...(onLine === undefined ? [] : ['--json']),
          '--ephemeral',
          '--skip-git-repo-check',
          '-s',
          'read-only',
          ...modelArgs(harness, model, effort),
        ],
        env: {},
        stdin: together,
      }
    case 'Opencode':
      return {
        program: 'opencode',
        args: [
          'run',
          '--standalone',
          ...(onLine === undefined ? [] : ['--format', 'json']),
          '--auto',
          '--archived',
          ...modelArgs(harness, model, effort),
          together,
        ],
        env: {
          OPENCODE_CONFIG_CONTENT: JSON.stringify({
            permission: {
              edit: 'deny',
              bash: 'deny',
              webfetch: 'deny',
              external_directory: 'deny',
            },
          }),
        },
        stdin: '',
      }
  }
}

// A non-zero exit is a result, not an error. The session runs in an empty
// directory so that no project instructions are loaded into it.
export const runAgent: AgentRunner = (run) =>
  new Promise((resolve, reject) => {
    const { program, args, env, stdin } = agentCommand(run)
    const lines = run.onLine === undefined ? undefined : lineSplitter(run.onLine)
    const child = execFile(
      program,
      args,
      {
        cwd: tmpdir(),
        env: { ...process.env, ...run.env, ...env },
        timeout: TIMEOUT_MS,
        maxBuffer: MAX_OUTPUT_BYTES,
        ...(run.signal === undefined ? {} : { signal: run.signal }),
      },
      (error, stdout, stderr) => {
        lines?.end()
        if (error === null) resolve({ code: 0, stdout, stderr })
        else if (error.name === 'AbortError') resolve({ code: 143, stdout, stderr })
        else if (typeof error.code === 'number') resolve({ code: error.code, stdout, stderr })
        else reject(new Error(`${program} could not be run: ${error.message}`))
      },
    )
    if (lines !== undefined) child.stdout?.on('data', (chunk) => lines.write(String(chunk)))
    sendInput(child.stdin, stdin)
  })

// The text of the skill that comes with `synapse-pipeline`: it sits in the
// package next to the program's launcher, which is a link on PATH.
export async function findPipelineSkill(pathVariable: string): Promise<string> {
  for (const dir of pathVariable.split(delimiter).filter(Boolean)) {
    const launcher = join(dir, 'synapse-pipeline')
    const real = await realpath(launcher).catch(() => null)
    if (real === null) continue
    const skill = join(dirname(real), '..', 'skills', 'synapse-pipeline', 'SKILL.md')
    if (
      await access(skill).then(
        () => true,
        () => false,
      )
    )
      return readFile(skill, 'utf8')
  }
  throw new SkillNotFound('the synapse-pipeline skill was not found next to the program')
}

// The part of the skill that says what definitions are and how they behave: from
// "Definitions" up to the part about running them.
export function referenceFrom(skill: string): string {
  const start = skill.indexOf('\n## Definitions')
  const end = skill.indexOf('\n## Trying a pipeline without agents')
  if (start === -1 || end === -1 || end < start) {
    throw new GenerationFailed('the synapse-pipeline skill has an unknown layout')
  }
  return skill.slice(start, end).trim()
}

// The text of the skill `synapse-vault` of the installed `synapse` package, which
// says how views and reports are written.
export async function findVaultSkill(env: Record<string, string | undefined>): Promise<string> {
  const root = await findContentRoot(env)
  if (root !== null) {
    const text = await readFile(join(root, 'skills', 'synapse-vault', 'SKILL.md'), 'utf8').catch(
      () => null,
    )
    if (text !== null) return text
  }
  throw new SkillNotFound('the synapse-vault skill was not found in the synapse package')
}

// The part of the vault skill about views and reports: its section "Views and
// reports", up to the next section.
export function viewReferenceFrom(skill: string): string {
  const heading = '\n## Views and reports'
  const start = skill.indexOf(heading)
  const end = start === -1 ? -1 : skill.indexOf('\n## ', start + heading.length)
  if (start === -1) {
    throw new GenerationFailed('the synapse-vault skill has an unknown layout')
  }
  return skill.slice(start, end === -1 ? undefined : end).trim()
}

const REPLY_RULES = `Reply with the text of one file and nothing else: no code fences, no explanation before or after. You cannot run commands or write files here; the text you give is checked afterwards, so it has to be right as written.`

const REVISE_RULES = `You are given the current text of the file. Reply with the whole revised text, with the same name and the same kind of definition, and change only what the description asks for.`

const VIEW_RULES = `The text is checked afterwards with \`synapse vault-check --source -\`, and the rows it gives are shown before the person saves it.`

const SCHEMA_RULES = `The text is checked afterwards with \`synapse schema check -\`, and its problems are shown before the person saves it. Write it in the .synapse language that the reference below describes; the shipped schema at its end is an example of one. When the current text is an Override, it changes a shipped schema: keep it an Override that names only the parts it changes, as the section Schema overrides of the reference says.`

// The two reference pages on note schemas, and a shipped schema as an example of one.
export interface SchemaReference {
  noteSchema: string
  rules: string
  example: string
}

// The reference pages of the installed \`synapse\` package, in its \`reference\` folder; in this
// checkout they are in \`docs/cli\`, two folders up from the package. The example is the shipped
// task note schema.
export async function findSchemaReference(
  env: Record<string, string | undefined>,
): Promise<SchemaReference> {
  const root = await findContentRoot(env)
  if (root !== null) {
    const example = await readFile(
      join(root, 'schema', 'vault-task-note', 'v1.synapse'),
      'utf8',
    ).catch(() => null)
    for (const folder of [join(root, 'reference'), join(root, '..', '..', 'docs', 'cli')]) {
      const read = (name: string) => readFile(join(folder, name), 'utf8').catch(() => null)
      const noteSchema = await read('synapse-note-schema.md')
      const rules = await read('synapse-schema-rules.md')
      if (noteSchema !== null && rules !== null && example !== null) {
        return { noteSchema, rules, example }
      }
    }
  }
  throw new SkillNotFound('the reference on note schemas was not found in the synapse package')
}

// The reference as the instructions give it: each page, then the example.
export function schemaReferenceText(reference: SchemaReference): string {
  return [
    'The reference page synapse-note-schema.md:',
    reference.noteSchema.trim(),
    'The reference page synapse-schema-rules.md:',
    reference.rules.trim(),
    'An example, the shipped schema vault-task-note/v1:',
    reference.example.trim(),
  ].join('\n\n')
}

// The instructions of the session. \`skill\` is the skill the kind is written by:
// synapse-vault for a view or a report, synapse-pipeline for the others; for a schema it is the
// reference of \`schemaReferenceText\`.
export function systemFor(request: GenerateRequest, skill: string): string {
  const revising = request.current === undefined ? '' : `\n\n${REVISE_RULES}`
  if (request.kind === 'schema') {
    return `You write note schemas for Synapse Vault. Write a Schema: the fields, sections and checks a note of one kind must have.\n\n${REPLY_RULES} ${SCHEMA_RULES}${revising}\n\n${skill}`
  }
  if (request.kind === 'view' || request.kind === 'report') {
    const wanted =
      request.kind === 'view'
        ? 'a View: one saved vault-search, with its Description, Where and Fields.'
        : 'a Report: a named set of sections, each naming a View in the list below or giving its own Where and Fields.'
    return `You write view and report files for Synapse Vault. Write ${wanted}\n\n${REPLY_RULES} ${VIEW_RULES}${revising}\n\n${viewReferenceFrom(skill)}`
  }
  const wanted = {
    pipeline:
      "a Pipeline: a single file, with each step's role and instructions in its own Prompt. Refer to an existing Agent or System only when one in the list below fits. Give every step a Harness and say in its prompt the exact outcome words it may report. Every back-edge needs Max_Iterations.",
    system: 'a System: one reusable setup that steps can share.',
    agent: 'an Agent: one role, a Prompt that says who the session is.',
    prompt:
      'a Prompt definition: `Prompt Name [Description => "...", Prompt => """..."""];`, one reusable text that steps, systems and agents name in their Prompt.',
  }[request.kind]
  return `You write definition files for synapse-pipeline. Write ${wanted}\n\n${REPLY_RULES}${revising}\n\n${referenceFrom(skill)}`
}

// The prompt asking for a new definition, or for a change to the current text.
export function promptFor(request: GenerateRequest): string {
  const lines =
    request.current === undefined
      ? [`Write a new ${request.kind} as described here.`, '', request.prompt.trim()]
      : [
          `Change this ${request.kind} as described here.`,
          '',
          request.prompt.trim(),
          '',
          'The current text:',
          '',
          request.current,
        ]
  if (request.definitions.length > 0) {
    lines.push(
      '',
      'Definitions that exist (a name is taken by any of them):',
      ...request.definitions.map((d) => `- ${d.kind} ${d.name}`),
    )
  }
  return lines.join('\n')
}

// What the agent answered, as the text of the file: a reply wrapped in a code
// fence has the fence taken off.
export function textOf(answer: string): string {
  const trimmed = answer.trim()
  const fenced = /^```[^\n]*\n([\s\S]*?)\n?```$/.exec(trimmed)
  return `${(fenced?.[1] ?? trimmed).trim()}\n`
}

// The text the agent writes for the request.
export async function generateText(
  request: GenerateRequest,
  deps: {
    pathVariable: string
    // The environment the \`synapse\` package is found in, for a view, a report or a schema.
    contentEnv: Record<string, string | undefined>
    agent: AgentRunner
    harness: Harness
    model?: string
    effort?: string
    env: Record<string, string>
    signal?: AbortSignal
    onLine?: (line: string) => void
  },
): Promise<string> {
  const skill =
    request.kind === 'schema'
      ? schemaReferenceText(await findSchemaReference(deps.contentEnv))
      : request.kind === 'view' || request.kind === 'report'
        ? await findVaultSkill(deps.contentEnv)
        : await findPipelineSkill(deps.pathVariable)
  const result = await deps.agent({
    env: deps.env,
    harness: deps.harness,
    ...(deps.model === undefined ? {} : { model: deps.model }),
    ...(deps.effort === undefined ? {} : { effort: deps.effort }),
    system: systemFor(request, skill),
    prompt: promptFor(request),
    ...(deps.signal === undefined ? {} : { signal: deps.signal }),
    ...(deps.onLine === undefined ? {} : { onLine: deps.onLine }),
  })
  if (result.code === 143 && deps.signal?.aborted === true) {
    throw new GenerationFailed('the run was stopped')
  }
  if (result.code !== 0) {
    const reason = result.stderr.trim().split('\n').pop() ?? ''
    throw new GenerationFailed(`the agent failed${reason === '' ? '' : `: ${reason}`}`)
  }
  const text = textOf(
    deps.onLine === undefined ? result.stdout : streamText(deps.harness, result.stdout),
  )
  if (text.trim() === '') throw new GenerationFailed('the agent answered with nothing')
  return text
}
