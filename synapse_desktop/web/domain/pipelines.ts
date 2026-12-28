// Describing a pipeline: what `synapse-pipeline show --format json` answers, or
// the problems it reports when the pipeline cannot run.

import { z } from 'zod'
import type { CliResult, Transport } from '../../shared/transport.ts'

// `role` and `assignment`: the text, whether written inline or taken from a Prompt definition.
const instructionSchema = z.object({ kind: z.literal('prompt'), text: z.string() }).nullable()

// The text of a step's role or assignment, or where it comes from.
export type Instruction = z.infer<typeof instructionSchema>

// A definition a step is built from: its system, its agent and the prompts it names.
const originSchema = z.object({
  kind: z.enum(['system', 'agent', 'prompt']),
  name: z.string(),
  file: z.string(),
})

// One field of a pipeline's `Input` or a step's `Data`: its rules as written. A list's `items`
// is a type name, or fields of the same shape.
export interface InputField {
  name: string
  type: string
  required: boolean
  description: string
  min_length?: number | undefined
  const?: unknown
  pattern?: string | undefined
  enum?: unknown[] | undefined
  items?: string | { fields: InputField[] } | undefined
}

const inputFieldSchema: z.ZodType<InputField> = z.lazy(() =>
  z.object({
    name: z.string(),
    type: z.string(),
    required: z.boolean(),
    description: z.string(),
    min_length: z.number().optional(),
    const: z.unknown().optional(),
    pattern: z.string().optional(),
    enum: z.array(z.unknown()).optional(),
    items: z.union([z.string(), z.object({ fields: z.array(inputFieldSchema) })]).optional(),
  }),
)

// What a step may end with: the word guards test, what it means, and the fields its result's
// `data` holds with that word, or null when the outcome declares none.
const outcomeSchema = z.object({
  word: z.string(),
  meaning: z.string(),
  data: z.array(inputFieldSchema).nullable().default(null),
})

// An outcome a step declares.
export type StepOutcome = z.infer<typeof outcomeSchema>

// The fields a step's result holds in `data`, whatever its outcome.
const dataDeclarationSchema = z.object({
  fields: z.array(inputFieldSchema),
  checks: z.array(z.unknown()),
})

// A data field a step declares.
export type DataDeclaration = z.infer<typeof dataDeclarationSchema>

// The pipelines a step chooses from: the first case whose condition, a JsonLogic rule over the
// result before the step, is true, else the pipeline under `else`.
export interface PipelineChoice {
  cases: { when: unknown; pipeline: string }[]
  else: string
}

const choiceSchema: z.ZodType<PipelineChoice> = z.object({
  cases: z.array(z.object({ when: z.unknown(), pipeline: z.string() })),
  else: z.string(),
})

const stepSchema = z.object({
  name: z.string(),
  harness: z.string(),
  model: z.string().nullable(),
  permissions: z.string(),
  // The most one session may take; null for no limit.
  timeout_seconds: z.number().nullable(),
  // How long a session without a terminal may print nothing, while no command runs and while one
  // does. Absent from a CLI that does not know these limits.
  idle_timeout_seconds: z.number().nullish(),
  command_timeout_seconds: z.number().nullish(),
  retries: z.number(),
  // Null when the step declares no `Data` and its result's data is not checked.
  data: dataDeclarationSchema.nullable().default(null),
  // Null when the step declares none and may end with any word.
  outcomes: z.array(outcomeSchema).nullable().default(null),
  role: instructionSchema,
  assignment: instructionSchema,
  // The pipeline the step first runs as a child run; null, or absent, for an ordinary step and
  // for one that chooses its pipeline.
  pipeline: z.string().nullish(),
  // The pipelines the step chooses its child run from; null, or absent, when it does not choose.
  choice: choiceSchema.nullish(),
  // The handler step a failure of this step goes to, or `continue`: a failed child run goes to
  // the step's session instead of failing the step. Null, or absent, when the step has neither.
  on_fail: z.string().nullish(),
  // The step is a handler: a step's or the pipeline's `on_fail` names it, and only a failure
  // reaches it. Absent from a CLI that does not know handlers.
  handler: z.boolean().nullish(),
  origins: z.array(originSchema),
})

const edgeSchema = z.object({
  index: z.number(),
  from: z.string(),
  // A step's name, or End.
  to: z.string(),
  // A rule over the step's result: patterns as an array, or JsonLogic as an object; null
  // when the edge is unconditional.
  guard: z.unknown(),
  max_iterations: z.number().nullable(),
  // The data field that has to be lower each time the edge is taken.
  while_decreasing: z.string().nullish(),
  // How many more times the edge may be taken on a person's yes, past its own limit.
  max_extensions: z.number().nullish(),
  // An interactive run asks the person before it takes the edge.
  ask: z.boolean().nullish(),
})

// What a pipeline declares it is started with. `single_text_field` is the field a plain
// sentence fills, or null when the input must be JSON.
const inputDeclarationSchema = z.object({
  fields: z.array(inputFieldSchema),
  checks: z.array(z.unknown()),
  single_text_field: z.string().nullable(),
})

// An input the pipeline declares.
export type InputDeclaration = z.infer<typeof inputDeclarationSchema>

const descriptionSchema = z.object({
  format: z.literal('synapse-pipeline-description/v1'),
  name: z.string(),
  // Null when the pipeline declares no `Input` and takes any JSON value.
  input: inputDeclarationSchema.nullable().default(null),
  steps: z.array(stepSchema),
  edges: z.array(edgeSchema),
  // The handler step a failure of any step without its own goes to; null, or absent, for none.
  on_fail: z.string().nullish(),
  limits: z.object({
    // Null for no limit.
    default_timeout_seconds: z.number().nullable(),
    // Absent from a CLI that does not know these limits.
    default_idle_timeout_seconds: z.number().nullish(),
    default_command_timeout_seconds: z.number().nullish(),
    // Null for no limit.
    step_ceiling: z.number().nullable(),
    runner: z.string(),
  }),
})

// A pipeline as `synapse-pipeline show` describes it.
export type PipelineDescription = z.infer<typeof descriptionSchema>
// A step of the pipeline.
export type PipelineStep = PipelineDescription['steps'][number]
// An edge between steps.
export type PipelineEdge = PipelineDescription['edges'][number]

// The description a document holds, or null when it is not one this app knows.
export function parseDescription(json: unknown): PipelineDescription | null {
  const parsed = descriptionSchema.safeParse(json)
  return parsed.success ? parsed.data : null
}

// Something wrong with a definition, and where.
export interface Problem {
  severity: 'error' | 'warning'
  file: string | null
  line: number | null
  column: number | null
  message: string
}

// The problems the CLI printed, one per line: `error: <file>:<line>:<column>:
// <message>`. A line of another shape is kept whole as a message.
export function parseProblems(text: string): Problem[] {
  const problems: Problem[] = []
  for (const raw of text.split('\n')) {
    const line = raw.trim()
    if (line === '') continue
    const severity = line.startsWith('warning:') ? 'warning' : 'error'
    const body = line.replace(/^(error|warning):\s*/, '')
    const located = /^(.*?):(\d+):(\d+): (.*)$/.exec(body)
    problems.push(
      located
        ? {
            severity,
            file: located[1] ?? null,
            line: Number(located[2]),
            column: Number(located[3]),
            message: located[4] ?? '',
          }
        : { severity, file: null, line: null, column: null, message: body },
    )
  }
  return problems
}

const outcomeRuleSchema = z.object({
  '==': z.tuple([z.object({ var: z.literal('outcome') }), z.string()]),
})

// The one pattern `[:result, outcome, "Done"]`.
const outcomePatternSchema = z.tuple([
  z.tuple([
    z.object({ variable: z.literal('result') }),
    z.object({ name: z.literal('outcome') }),
    z.string(),
  ]),
])

// The outcome a guard tests, for the usual `outcome == Done` in either form; null for any
// other rule and for no guard.
export function outcomeOf(guard: unknown): string | null {
  const rule = outcomeRuleSchema.safeParse(guard)
  if (rule.success) return rule.data['=='][1]
  const patterns = outcomePatternSchema.safeParse(guard)
  return patterns.success ? patterns.data[0][2] : null
}

const variableSchema = z.object({ variable: z.string() })
const nameSchema = z.object({ name: z.string() })

// Patterns as they are written in a file, on one line, from the JSON that `show` gives for them.
function patternsText(term: unknown): string {
  if (Array.isArray(term)) return `[${term.map(patternsText).join(', ')}]`
  if (typeof term === 'boolean') return term ? 'True' : 'False'
  const variable = variableSchema.safeParse(term)
  if (variable.success) return `:${variable.data.variable}`
  const name = nameSchema.safeParse(term)
  return name.success ? name.data.name : JSON.stringify(term)
}

// A rule as text: patterns as they are written, JsonLogic as compact JSON.
export function ruleText(rule: unknown): string {
  return Array.isArray(rule) ? patternsText(rule) : JSON.stringify(rule)
}

// A guard as a short label: `Done` for the usual `outcome == Done`, else the
// rule as text; null for no guard.
export function guardLabel(guard: unknown): string | null {
  if (guard === null || guard === undefined) return null
  return outcomeOf(guard) ?? ruleText(guard)
}

// One row per case in order, then the else, whose condition is null.
export function caseRows(choice: PipelineChoice): { condition: string | null; pipeline: string }[] {
  return [
    ...choice.cases.map((c) => ({ condition: guardLabel(c.when), pipeline: c.pipeline })),
    { condition: null, pipeline: choice.else },
  ]
}

// The choice in one line, as `show` prints it.
export function choiceText(choice: PipelineChoice): string {
  return [
    ...choice.cases.map((c) => `${c.pipeline} when ${JSON.stringify(c.when)}`),
    `else ${choice.else}`,
  ].join(', ')
}

// A description, or why there is none.
export type Described =
  { ok: true; description: PipelineDescription } | { ok: false; problems: Problem[] }

// What `show --format json` answered: the pipeline, or why it cannot run.
// Throws when the answer is in a format this app does not know.
export function readShown(result: CliResult): Described {
  if (result.code !== 0) {
    const problems = parseProblems(result.stderr)
    return {
      ok: false,
      problems:
        problems.length > 0
          ? problems
          : [{ severity: 'error', file: null, line: null, column: null, message: 'show failed' }],
    }
  }
  let json: unknown
  try {
    json = JSON.parse(result.stdout)
  } catch {
    throw new Error('show did not answer JSON')
  }
  const description = parseDescription(json)
  if (description === null) throw new Error('show answered a description this app does not know')
  return { ok: true, description }
}

// The pipeline as the CLI resolves it, or why it cannot run. Throws when the
// CLI cannot be run or answers in a format this app does not know.
export async function describePipeline(transport: Transport, name: string): Promise<Described> {
  return readShown(await transport.cli('synapse-pipeline', ['show', name, '--format', 'json']))
}

// A prompt is made of parts: what the author wrote (the role and the assignment) and what the
// program adds to every step.
const partSchema = z.object({
  kind: z.enum(['role', 'assignment', 'protocol', 'input', 'previous', 'contract']),
  authored: z.boolean(),
  text: z.string(),
})

// One part of a step's prompt.
export type PromptPart = z.infer<typeof partSchema>

const promptSchema = z.object({
  format: z.literal('synapse-pipeline-prompt/v1'),
  pipeline: z.string(),
  step: z.string(),
  prompt: z.string(),
  parts: z.array(partSchema),
})

// The prompt of a step, or why there is none.
export type StepPrompt =
  { ok: true; prompt: string; parts: PromptPart[] } | { ok: false; message: string }

// What the author wrote of a prompt, and what the program added, each as the text it makes.
export function splitPrompt(parts: readonly PromptPart[]): { authored: string; added: string } {
  const join = (wanted: boolean) =>
    parts
      .filter((p) => p.authored === wanted)
      .map((p) => p.text)
      .join('\n\n')
  return { authored: join(true), added: join(false) }
}

// The prompt a step is started with, as `show --step` builds it: the same text the
// runner hands the session. A step after the first has a marked slot for what the step
// before reports. `input` is the JSON the run is started with, when there is one. The
// message is the CLI's when it cannot say, such as for an input that is not JSON.
// Throws when the CLI cannot be run or answers in a format this app does not know.
export async function describeStepPrompt(
  transport: Transport,
  pipeline: string,
  step: string,
  input?: string,
  // How a person answers the step: in its terminal, or by answering a question it asks a run
  // without a terminal.
  answering: 'terminal' | 'question' = 'question',
): Promise<StepPrompt> {
  const args = ['show', pipeline, '--step', step, '--format', 'json']
  if (input !== undefined) args.push('--input', '-')
  if (answering === 'terminal') args.push('--interactive')
  const result = await transport.cli(
    'synapse-pipeline',
    args,
    input === undefined ? undefined : { stdin: input },
  )
  if (result.code !== 0) {
    const message = result.stderr
      .split('\n')
      .map((line) => line.replace(/^error:\s*/, '').trim())
      .filter((line) => line !== '')
      .join(' ')
    return { ok: false, message: message === '' ? 'show failed' : message }
  }
  let json: unknown
  try {
    json = JSON.parse(result.stdout)
  } catch {
    throw new Error('show did not answer JSON')
  }
  const parsed = promptSchema.safeParse(json)
  if (!parsed.success) throw new Error('show answered a prompt this app does not know')
  return { ok: true, prompt: parsed.data.prompt, parts: parsed.data.parts }
}
