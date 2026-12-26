import { mkdir, mkdtemp, readFile, rm, symlink, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import type { GenerateRequest } from '../shared/transport.ts'
import { handleMessage, type Context } from './calls.ts'
import {
  agentCommand,
  findPipelineSkill,
  findSchemaReference,
  findVaultSkill,
  promptFor,
  referenceFrom,
  schemaReferenceText,
  systemFor,
  textOf,
  viewReferenceFrom,
  type AgentRun,
} from './generate.ts'
import { HostError } from '../shared/dispatch.ts'
import { messages } from '../shared/messages.ts'
import { createNoteRuns } from './note-runs.ts'

const SKILL = [
  '---',
  'name: synapse-pipeline',
  '---',
  '# synapse-pipeline',
  '## Crafting a pipeline',
  'steps about files',
  '## Definitions',
  'A definition file has the extension .synapse.',
  '## Results and routing',
  'Outcomes route.',
  '## Trying a pipeline without agents',
  'scripted',
].join('\n')

const VAULT_SKILL = [
  '---',
  'name: synapse-vault',
  '---',
  '# Synapse Vault',
  '## Search before you answer',
  'search first',
  '## Views and reports',
  'A view is a saved vault-search.',
  'View Tasks_Open [Where => {}, Fields => []];',
  '## Which command changes a note',
  'vault-edit',
].join('\n')

const request: GenerateRequest = {
  kind: 'pipeline',
  prompt: '  Build, then review.  ',
  definitions: [
    { name: 'Reviewer', kind: 'agent' },
    { name: 'Review_Code', kind: 'prompt' },
  ],
}

// What the request asks of agent.run: the message names the kind of definition `what`.
const define = (asked: object, context: Context) => {
  const { kind: what, ...rest } = asked as { kind: string }
  return handleMessage('agent.run', { kind: 'definition', what, ...rest } as never, context)
}

let dir: string

beforeEach(async () => {
  dir = await mkdtemp(join(tmpdir(), 'synapse-desktop-generate-'))
})

afterEach(async () => {
  await rm(dir, { recursive: true, force: true })
})

describe('what the agent is given', () => {
  it('has the reference part of the skill and not the steps about files', () => {
    const system = systemFor(request, SKILL)
    expect(system).toContain('A definition file has the extension .synapse.')
    expect(system).toContain('Outcomes route.')
    expect(system).not.toContain('steps about files')
    expect(system).not.toContain('scripted')
  })

  it('names what exists, so that it is reused and its names are not taken', () => {
    const prompt = promptFor(request)
    expect(prompt).toContain('Build, then review.')
    expect(prompt).toContain('- agent Reviewer')
    expect(prompt).toContain('- prompt Review_Code')
    expect(promptFor({ ...request, kind: 'prompt' })).toContain('- agent Reviewer')
  })

  it('gives the current text and asks for a revision, not a new definition', () => {
    const asked = { ...request, current: 'Pipeline P {}\n' }
    expect(promptFor(asked)).toContain('Change this pipeline')
    expect(promptFor(asked)).toContain('The current text:\n\nPipeline P {}')
    expect(promptFor(request)).toContain('Write a new pipeline')
    expect(systemFor(asked, SKILL)).toContain('same name')
    expect(systemFor(request, SKILL)).not.toContain('same name')
  })

  it('asks for a Prompt definition, with the reference, when the kind is prompt', () => {
    const system = systemFor({ ...request, kind: 'prompt' }, SKILL)
    expect(system).toContain('a Prompt definition: `Prompt Name [Description => "...", Prompt =>')
    expect(system).toContain('A definition file has the extension .synapse.')
    expect(system).not.toContain('SKILL.md')
    expect(promptFor({ ...request, kind: 'prompt' })).toContain('Write a new prompt')
  })

  it('refuses the kind skill, which is no definition', () => {
    expect(
      messages['agent.run'].params.safeParse({
        kind: 'definition',
        what: 'skill',
        prompt: 'p',
        definitions: [],
      }).success,
    ).toBe(false)
    expect(
      messages['agent.run'].params.safeParse({
        kind: 'definition',
        what: 'prompt',
        prompt: 'p',
        definitions: [],
      }).success,
    ).toBe(true)
  })

  it('refuses a skill whose layout it does not know', () => {
    expect(() => referenceFrom('# nothing here')).toThrow(/layout/)
  })

  it('finds the headings in the skill that ships with the program', async () => {
    const real = await readFile(
      join(import.meta.dirname, '../../packages/synapse-pipeline/skills/synapse-pipeline/SKILL.md'),
      'utf8',
    )
    expect(referenceFrom(real)).toContain('## Results and routing')
  })
})

describe('what the agent is given for a view or a report', () => {
  it('cuts exactly the section on views and reports out of the vault skill', () => {
    expect(viewReferenceFrom(VAULT_SKILL)).toBe(
      '## Views and reports\nA view is a saved vault-search.\nView Tasks_Open [Where => {}, Fields => []];',
    )
    expect(viewReferenceFrom(VAULT_SKILL.split('\n## Which')[0] ?? '')).toContain('Tasks_Open')
    expect(() => viewReferenceFrom('# nothing here')).toThrow(/layout/)
  })

  it('writes a view or a report with that section and none of the pipeline skill', () => {
    const view = systemFor({ ...request, kind: 'view' }, VAULT_SKILL)
    expect(view).toContain('Synapse Vault. Write a View')
    expect(view).toContain('A view is a saved vault-search.')
    expect(view).toContain('synapse vault-check --source -')
    expect(view).not.toContain('search first')
    expect(view).not.toContain('vault-edit')
    expect(view).not.toContain('synapse-pipeline')
    expect(systemFor({ ...request, kind: 'report' }, VAULT_SKILL)).toContain('Write a Report')
    expect(promptFor({ ...request, kind: 'report' })).toContain('Write a new report')
  })

  it('takes the kinds view and report, and views and reports as what exists', () => {
    expect(
      messages['agent.run'].params.safeParse({
        kind: 'definition',
        what: 'report',
        prompt: 'p',
        definitions: [{ name: 'Tasks_Open', kind: 'view' }],
      }).success,
    ).toBe(true)
  })

  it('finds the section in the skill that ships with the synapse package', async () => {
    const real = await readFile(
      join(import.meta.dirname, '../../packages/synapse/skills/synapse-vault/SKILL.md'),
      'utf8',
    )
    const reference = viewReferenceFrom(real)
    expect(reference).toContain('synapse vault-check --source -')
    expect(reference).not.toContain('## Which command changes a note')
  })

  it('reads the vault skill of the synapse package, and says so when there is none', async () => {
    const pkg = join(dir, 'synapse')
    await mkdir(join(pkg, 'harness'), { recursive: true })
    await mkdir(join(pkg, 'skills', 'synapse-vault'), { recursive: true })
    await writeFile(join(pkg, 'skills', 'synapse-vault', 'SKILL.md'), VAULT_SKILL)
    expect(await findVaultSkill({ SYNAPSE_CONTENT_ROOT: pkg, PATH: '' })).toBe(VAULT_SKILL)
    await rm(join(pkg, 'skills', 'synapse-vault'), { recursive: true })
    await expect(findVaultSkill({ SYNAPSE_CONTENT_ROOT: pkg, PATH: '' })).rejects.toThrow(
      /not found/,
    )
  })
})

describe('what the agent is given for a schema', () => {
  const reference = {
    noteSchema: '# Vault note schemas\nA schema file has fields.',
    rules: '# Schema rules\nA rule is JsonLogic.',
    example: 'Schema Vault_Task_Note [Version => 1] {\n   Field task_id [Type => Id];\n};',
  }
  const schema: GenerateRequest = { kind: 'schema', prompt: 'A meeting note.', definitions: [] }

  it('has both reference pages and the example schema, and none of the other skills', () => {
    const system = systemFor(schema, schemaReferenceText(reference))
    expect(system).toContain('You write note schemas for Synapse Vault')
    expect(system).toContain('synapse schema check -')
    expect(system).toContain('When the current text is an Override')
    expect(system).toContain('A schema file has fields.')
    expect(system).toContain('A rule is JsonLogic.')
    expect(system).toContain('Field task_id [Type => Id];')
    expect(system).not.toContain('synapse-pipeline')
    expect(system).not.toContain('same name')
  })

  it('gives the current text when it revises a schema', () => {
    const asked = { ...schema, current: 'Schema Meeting_Note [Version => 1] {};\n' }
    expect(promptFor(asked)).toContain('Change this schema')
    expect(promptFor(asked)).toContain(
      'The current text:\n\nSchema Meeting_Note [Version => 1] {};',
    )
    expect(systemFor(asked, schemaReferenceText(reference))).toContain('same name')
    expect(promptFor(schema)).toContain('Write a new schema')
  })

  it('takes the kind schema', () => {
    expect(
      messages['agent.run'].params.safeParse({
        kind: 'definition',
        what: 'schema',
        prompt: 'p',
        current: 'Schema S [Version => 1] {};',
        definitions: [],
      }).success,
    ).toBe(true)
  })

  it('reads the pages from the reference folder of the package, else from docs in the checkout', async () => {
    const pkg = join(dir, 'packages', 'synapse')
    await mkdir(join(pkg, 'harness'), { recursive: true })
    await mkdir(join(pkg, 'skills'), { recursive: true })
    await mkdir(join(pkg, 'schema', 'vault-task-note'), { recursive: true })
    await writeFile(join(pkg, 'schema', 'vault-task-note', 'v1.synapse'), reference.example)
    const env = { SYNAPSE_CONTENT_ROOT: pkg, PATH: '' }
    const docs = join(dir, 'docs', 'synapse')
    await mkdir(docs, { recursive: true })
    await writeFile(join(docs, 'synapse-note-schema.md'), 'docs page')
    await writeFile(join(docs, 'synapse-schema-rules.md'), 'docs rules')
    expect(await findSchemaReference(env)).toEqual({
      noteSchema: 'docs page',
      rules: 'docs rules',
      example: reference.example,
    })
    await mkdir(join(pkg, 'reference'))
    await writeFile(join(pkg, 'reference', 'synapse-note-schema.md'), reference.noteSchema)
    await writeFile(join(pkg, 'reference', 'synapse-schema-rules.md'), reference.rules)
    expect(await findSchemaReference(env)).toEqual(reference)
    await rm(join(pkg, 'reference'), { recursive: true })
    await rm(docs, { recursive: true })
    await expect(findSchemaReference(env)).rejects.toThrow(/not found/)
  })

  it('finds the pages and the example of this checkout', async () => {
    const pkg = join(import.meta.dirname, '../../packages/synapse')
    const found = await findSchemaReference({ SYNAPSE_CONTENT_ROOT: pkg, PATH: '' })
    expect(found.noteSchema).toContain('# Vault note schemas')
    expect(found.example).toContain('Schema Vault_Task_Note')
  })
})

describe('agentCommand', () => {
  const run = { system: 'RULES', prompt: 'ASK' }

  it('gives Claude the instructions as a system prompt and no tools', () => {
    const made = agentCommand({ ...run, harness: 'Claude' })
    expect(made.program).toBe('claude')
    expect(made.args).toEqual(
      expect.arrayContaining(['--tools', '', '--append-system-prompt', 'RULES']),
    )
    expect(made.stdin).toBe('ASK')
  })

  it('puts the instructions before the prompt for Codex, in a read-only sandbox', () => {
    const made = agentCommand({ ...run, harness: 'Codex' })
    expect(made.args).toEqual(['exec', '--ephemeral', '--skip-git-repo-check', '-s', 'read-only'])
    expect(made.stdin).toBe('RULES\n\nASK')
  })

  it('denies OpenCode every tool that changes or reaches out', () => {
    const made = agentCommand({ ...run, harness: 'Opencode' })
    expect(made.args.at(-1)).toBe('RULES\n\nASK')
    expect(JSON.parse(made.env.OPENCODE_CONFIG_CONTENT ?? '')).toEqual({
      permission: { edit: 'deny', bash: 'deny', webfetch: 'deny', external_directory: 'deny' },
    })
  })
})

describe('agentCommand with a line handler', () => {
  const run = { system: 'RULES', prompt: 'ASK' }
  const onLine = (): void => undefined

  it('has Claude print stream-json, with --verbose, only when given a line handler', () => {
    const streaming = agentCommand({ ...run, harness: 'Claude', onLine }).args
    expect(streaming).toEqual(
      expect.arrayContaining(['--output-format', 'stream-json', '--verbose']),
    )
    const plain = agentCommand({ ...run, harness: 'Claude' }).args
    expect(plain).toEqual(expect.arrayContaining(['--output-format', 'text']))
    expect(plain).not.toContain('--verbose')
  })

  it('has Codex print JSON events after exec, and OpenCode with --format json, only when given one', () => {
    const codex = agentCommand({ ...run, harness: 'Codex', onLine }).args
    expect(codex.slice(0, 2)).toEqual(['exec', '--json'])
    const plainCodex = agentCommand({ ...run, harness: 'Codex' }).args
    expect(plainCodex).not.toContain('--json')
    expect(codex.filter((arg) => arg !== '--json')).toEqual(plainCodex)

    const opencode = agentCommand({ ...run, harness: 'Opencode', onLine }).args
    const at = opencode.indexOf('--format')
    expect(opencode.slice(at, at + 2)).toEqual(['--format', 'json'])
    const plainOpencode = agentCommand({ ...run, harness: 'Opencode' }).args
    expect(plainOpencode).not.toContain('--format')
    expect(opencode.filter((_, i) => i !== at && i !== at + 1)).toEqual(plainOpencode)
  })
})

describe('textOf', () => {
  it('takes a code fence off a reply that has one', () => {
    expect(textOf('```synapse\nAgent A [Prompt => "x"];\n```\n')).toBe('Agent A [Prompt => "x"];\n')
    expect(textOf('Agent A [Prompt => "x"];')).toBe('Agent A [Prompt => "x"];\n')
  })
})

describe('findPipelineSkill', () => {
  it('reads the skill of the package the launcher on PATH belongs to', async () => {
    const pkg = join(dir, 'lib', 'pkg')
    await mkdir(join(pkg, 'bin'), { recursive: true })
    await mkdir(join(pkg, 'skills', 'synapse-pipeline'), { recursive: true })
    await writeFile(join(pkg, 'bin', 'synapse-pipeline'), '')
    await writeFile(join(pkg, 'skills', 'synapse-pipeline', 'SKILL.md'), SKILL)
    await mkdir(join(dir, 'bin'))
    await symlink(join(pkg, 'bin', 'synapse-pipeline'), join(dir, 'bin', 'synapse-pipeline'))
    // A launcher without a skill beside it does not stop the search.
    await mkdir(join(dir, 'other'))
    await writeFile(join(dir, 'other', 'synapse-pipeline'), '')
    const found = await findPipelineSkill(`${join(dir, 'other')}:${join(dir, 'bin')}`)
    expect(found).toBe(SKILL)
  })

  it('says so when there is none', async () => {
    await expect(findPipelineSkill(dir)).rejects.toThrow(/not found/)
  })
})

describe('generateDefinition', () => {
  function contextWith(
    agent: (run: AgentRun) => ReturnType<Context['agent']>,
    path: string,
  ): Context {
    return {
      environment: { env: { PATH: path }, home: dir },
      configFile: join(dir, 'config.json'),
      runCli: () => Promise.reject(new Error('not used')),
      runs: {
        start: () => Promise.reject(new Error('not used')),
        continueRun: () => Promise.reject(new Error('not used')),
        stop: () => undefined,
        stopAll: () => undefined,
      },
      agent,
      noteRuns: createNoteRuns(),
      openFile: () => Promise.reject(new Error('not used')),
      noteSession: () => Promise.reject(new Error('not used')),
    }
  }

  async function pathWithSkill(): Promise<string> {
    const pkg = join(dir, 'pkg')
    await mkdir(join(pkg, 'bin'), { recursive: true })
    await mkdir(join(pkg, 'skills', 'synapse-pipeline'), { recursive: true })
    await writeFile(join(pkg, 'bin', 'synapse-pipeline'), '')
    await writeFile(join(pkg, 'skills', 'synapse-pipeline', 'SKILL.md'), SKILL)
    return join(pkg, 'bin')
  }

  it('asks the harness named, else the default harness, else Claude', async () => {
    const path = await pathWithSkill()
    const harnesses: string[] = []
    const context = contextWith((run) => {
      harnesses.push(run.harness)
      return Promise.resolve({ code: 0, stdout: 'Agent A [Prompt => "x"];', stderr: '' })
    }, path)
    await define(request, context)
    await handleMessage('config.set', { patch: { defaultHarness: 'Codex' } }, context)
    await define(request, context)
    await define({ ...request, harness: 'Opencode' }, context)
    expect(harnesses).toEqual(['Claude', 'Codex', 'Opencode'])
  })

  it('asks for the model the request names, else the default of that harness, else none', async () => {
    const path = await pathWithSkill()
    const models: (string | undefined)[] = []
    const context = contextWith((run) => {
      models.push(run.model)
      return Promise.resolve({ code: 0, stdout: 'Agent A [Prompt => "x"];', stderr: '' })
    }, path)
    await define(request, context)
    await handleMessage(
      'config.set',
      { patch: { defaultModels: { Claude: 'sonnet', Codex: 'gpt-x' } } },
      context,
    )
    await define(request, context)
    await define({ ...request, model: 'opus' }, context)
    await define({ ...request, harness: 'Codex' }, context)
    await define({ ...request, harness: 'Opencode' }, context)
    expect(models).toEqual([undefined, 'sonnet', 'opus', 'gpt-x', undefined])
  })

  it('the default effort of the harness is used', async () => {
    const efforts: (string | undefined)[] = []
    const context = contextWith(
      (run) => {
        efforts.push(run.effort)
        return Promise.resolve({ code: 0, stdout: 'Agent A [Prompt => "x"];', stderr: '' })
      },
      await pathWithSkill(),
    )
    await define(request, context)
    await handleMessage('config.set', { patch: { defaultEfforts: { Claude: 'high' } } }, context)
    await define(request, context)
    expect(efforts).toEqual([undefined, 'high'])
  })

  it("a request's effort overrides the default", async () => {
    const efforts: (string | undefined)[] = []
    const context = contextWith(
      (run) => {
        efforts.push(run.effort)
        return Promise.resolve({ code: 0, stdout: 'Agent A [Prompt => "x"];', stderr: '' })
      },
      await pathWithSkill(),
    )
    await handleMessage('config.set', { patch: { defaultEfforts: { Claude: 'high' } } }, context)
    await define({ ...request, effort: 'max' }, context)
    expect(efforts).toEqual(['max'])
  })

  it("a Codex run does not take Claude's default effort", async () => {
    const efforts: (string | undefined)[] = []
    const context = contextWith(
      (run) => {
        efforts.push(run.effort)
        return Promise.resolve({ code: 0, stdout: 'Agent A [Prompt => "x"];', stderr: '' })
      },
      await pathWithSkill(),
    )
    await handleMessage('config.set', { patch: { defaultEfforts: { Claude: 'high' } } }, context)
    await define({ ...request, harness: 'Codex' }, context)
    expect(efforts).toEqual([undefined])
  })

  it('refuses a model that could be taken for a flag', async () => {
    const context = contextWith(() => Promise.reject(new Error('not used')), await pathWithSkill())
    await expect(define({ ...request, model: '--dangerous' }, context)).rejects.toThrow()
    await expect(
      handleMessage('config.set', { patch: { defaultModels: { Claude: '-m x' } } }, context),
    ).rejects.toThrow()
  })

  it('gives the agent the variables set in the app', async () => {
    const seen: (Record<string, string> | undefined)[] = []
    const context = contextWith(
      (run) => {
        seen.push(run.env)
        return Promise.resolve({ code: 0, stdout: 'Agent A [Prompt => "x"];', stderr: '' })
      },
      await pathWithSkill(),
    )
    await handleMessage('config.set', { patch: { env: { OPENCODE_X: 'y' } } }, context)
    await define(request, context)
    expect(seen).toEqual([{ OPENCODE_X: 'y' }])
  })

  it('gives the text the agent wrote', async () => {
    let seen: AgentRun | null = null
    const context = contextWith(
      (run) => {
        seen = run
        return Promise.resolve({ code: 0, stdout: '```\nPipeline P {}\n```', stderr: '' })
      },
      await pathWithSkill(),
    )
    const answer = await define(request, context)
    expect(answer).toEqual({ kind: 'definition', text: 'Pipeline P {}\n' })
    expect((seen as AgentRun | null)?.prompt).toContain('Build, then review.')
  })

  it('gives the agent a signal for a run with an id and answers that the run was stopped when it is aborted', async () => {
    const seen: (AbortSignal | undefined)[] = []
    const context = contextWith(
      (run) => {
        seen.push(run.signal)
        return new Promise((resolve) => {
          run.signal?.addEventListener('abort', () =>
            resolve({ code: 143, stdout: '', stderr: '' }),
          )
        })
      },
      await pathWithSkill(),
    )
    const running = define({ ...request, run: 'g1' }, context).then(
      () => null,
      (error: unknown) => error as HostError,
    )
    await new Promise((resolve) => setTimeout(resolve, 20))
    await handleMessage('agent.stop', { run: 'g1' }, context)
    const refused = await running
    expect(seen[0]?.aborted).toBe(true)
    expect(refused).toMatchObject({ code: 'unavailable', message: 'the run was stopped' })
  })

  it('delivers the lines a Claude agent prints to a subscriber of the run id, and the final text is the result', async () => {
    const lines = [
      '{"type":"assistant","message":{"content":[{"type":"text","text":"Pipeline"}]}}',
      '{"type":"result","result":"Pipeline P {}"}',
    ]
    const context = contextWith(
      (run) => {
        for (const line of lines) run.onLine?.(line)
        return Promise.resolve({ code: 0, stdout: lines.join('\n'), stderr: '' })
      },
      await pathWithSkill(),
    )
    const got: unknown[] = []
    context.noteRuns.subscribe('g2', undefined, (data) => got.push(data))
    const answer = await define({ ...request, run: 'g2' }, context)
    expect(answer).toEqual({ kind: 'definition', text: 'Pipeline P {}\n' })
    expect(got).toEqual(lines.map((line) => ({ line })))
  })

  it('gives Codex and OpenCode runs a line handler too, and reads their text from the events', async () => {
    const codex = [
      JSON.stringify({ type: 'thread.started', thread_id: 't' }),
      JSON.stringify({
        type: 'item.completed',
        item: { id: 'i1', type: 'agent_message', text: 'Pipeline P {}' },
      }),
    ]
    const opencode = [
      JSON.stringify({
        type: 'text',
        sessionID: 's',
        part: { messageID: 'm1', text: 'Pipeline P {}' },
      }),
    ]
    for (const [harness, lines] of [
      ['Codex', codex],
      ['Opencode', opencode],
    ] as const) {
      const context = contextWith(
        (run) => {
          for (const line of lines) run.onLine?.(line)
          return Promise.resolve({ code: 0, stdout: lines.join('\n'), stderr: '' })
        },
        await pathWithSkill(),
      )
      const got: unknown[] = []
      context.noteRuns.subscribe(`g-${harness}`, undefined, (data) => got.push(data))
      const answer = await define({ ...request, harness, run: `g-${harness}` }, context)
      expect(answer).toEqual({ kind: 'definition', text: 'Pipeline P {}\n' })
      expect(got).toEqual(lines.map((line) => ({ line })))
    }
  })

  it('gives a request without a run id no line handler', async () => {
    const seen: (((line: string) => void) | undefined)[] = []
    const context = contextWith(
      (run) => {
        seen.push(run.onLine)
        return Promise.resolve({ code: 0, stdout: 'Pipeline P {}', stderr: '' })
      },
      await pathWithSkill(),
    )
    await define({ ...request, harness: 'Codex' }, context)
    await define(request, context)
    expect(seen).toEqual([undefined, undefined])
  })

  it('answers 502 when the agent fails or says nothing', async () => {
    const path = await pathWithSkill()
    for (const result of [
      { code: 1, stdout: '', stderr: 'quota\n' },
      { code: 0, stdout: '  \n', stderr: '' },
    ]) {
      const context = contextWith(() => Promise.resolve(result), path)
      await expect(define(request, context)).rejects.toMatchObject({
        code: 'unavailable',
      })
    }
  })

  it('answers 409 when the skill is not there', async () => {
    const context = contextWith(() => Promise.reject(new Error('not used')), dir)
    await expect(define(request, context)).rejects.toBeInstanceOf(HostError)
    await expect(define(request, context)).rejects.toMatchObject({
      code: 'conflict',
    })
  })

  it('refuses a description that is empty and a name that is not one', async () => {
    const context = contextWith(() => Promise.reject(new Error('not used')), dir)
    for (const bad of [
      { ...request, prompt: '' },
      { ...request, definitions: [{ name: '../x', kind: 'agent' }] },
      { ...request, kind: 'widget' },
    ]) {
      await expect(define(bad, context)).rejects.toMatchObject({
        code: 'bad_request',
      })
    }
  })
})

describe('the model of a headless session', () => {
  const run = { system: 'sys', prompt: 'p' }

  it('is given to each harness by its own flag', () => {
    const model = 'some/model'
    expect(agentCommand({ ...run, harness: 'Claude', model }).args.slice(-2)).toEqual([
      '--model',
      model,
    ])
    expect(agentCommand({ ...run, harness: 'Codex', model }).args).toEqual(
      expect.arrayContaining(['-m', model]),
    )
    const opencode = agentCommand({ ...run, harness: 'Opencode', model }).args
    expect(opencode.slice(0, 6)).toEqual([
      'run',
      '--standalone',
      '--auto',
      '--archived',
      '-m',
      model,
    ])
    // The prompt is still the last argument, after the flag.
    expect(opencode.at(-1)).toContain('p')
  })

  it('is left to the harness when there is none', () => {
    for (const harness of ['Claude', 'Codex', 'Opencode'] as const) {
      const args = agentCommand({ ...run, harness }).args
      expect(args).not.toContain('--model')
      expect(args).not.toContain('-m')
    }
  })
})

describe('the effort of a headless session', () => {
  const run = { system: 'sys', prompt: 'p' }

  it('Claude is given --effort', () => {
    const args = agentCommand({ ...run, harness: 'Claude', model: 'opus', effort: 'high' }).args
    expect(args.slice(-4)).toEqual(['--model', 'opus', '--effort', 'high'])
  })

  it('Codex is given model_reasoning_effort', () => {
    const args = agentCommand({ ...run, harness: 'Codex', model: 'gpt-x', effort: 'xhigh' }).args
    expect(args.slice(-4)).toEqual(['-m', 'gpt-x', '-c', 'model_reasoning_effort="xhigh"'])
  })

  it('OpenCode is given model#variant', () => {
    const args = agentCommand({
      ...run,
      harness: 'Opencode',
      model: 'prov/model',
      effort: 'high',
    }).args
    expect(args.slice(4, 6)).toEqual(['-m', 'prov/model#high'])
    expect(args.at(-1)).toContain('p')
  })

  it('no effort adds no argument', () => {
    for (const harness of ['Claude', 'Codex', 'Opencode'] as const) {
      const args = agentCommand({ ...run, harness, model: 'm' }).args
      expect(args).not.toContain('--effort')
      expect(args.join(' ')).not.toContain('model_reasoning_effort')
      expect(args).toContain('m')
    }
  })
})
