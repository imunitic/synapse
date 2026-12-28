import { describe, expect, it } from 'vitest'
import type { CliResult, Transport } from '../../shared/transport.ts'
import { fakeTransport } from './fake-transport.ts'
import { BROKEN_ONE_STDERR, DEVELOP_FEATURE_SHOW } from './fixtures.ts'
import {
  caseRows,
  choiceText,
  describePipeline,
  describeStepPrompt,
  splitPrompt,
  guardLabel,
  parseDescription,
  parseProblems,
} from './pipelines.ts'

function withCli(result: CliResult): Transport {
  const base = fakeTransport({
    files: {},
    paths: { definitionDirs: [], recordsDir: null },
  })
  return { ...base, cli: () => Promise.resolve(result) }
}

describe('describePipeline', () => {
  it('reads what show answers for a real pipeline', async () => {
    const described = await describePipeline(
      withCli({ code: 0, stdout: DEVELOP_FEATURE_SHOW, stderr: '' }),
      'Develop_Feature',
    )
    expect(described.ok).toBe(true)
    if (!described.ok) return
    const { description } = described
    expect(description.steps.map((s) => s.name)).toEqual(['Develop', 'Test', 'Review'])
    expect(description.steps[2]).toMatchObject({
      harness: 'Codex',
      permissions: 'Read_Only',
      assignment: { kind: 'prompt', text: 'Review the change and say what is wrong with it.' },
    })
    expect(description.steps[2]?.origins.map((o) => [o.kind, o.name])).toEqual([
      ['system', 'Strict_Reviewer'],
      ['agent', 'Reviewer'],
      ['prompt', 'Review_Code'],
    ])
    expect(description.edges[0]).toMatchObject({ from: 'Review', to: 'Develop', max_iterations: 5 })
  })

  it('returns the problems of a pipeline that cannot run', async () => {
    const described = await describePipeline(
      withCli({ code: 1, stdout: '', stderr: BROKEN_ONE_STDERR }),
      'Broken_One',
    )
    expect(described.ok).toBe(false)
    if (described.ok) return
    expect(described.problems).toHaveLength(3)
    expect(described.problems[0]).toEqual({
      severity: 'error',
      file: '/defs/Broken_One.synapse',
      line: 1,
      column: 32,
      message: "unknown attribute 'Harnes'",
    })
  })

  it('reports a failure that printed nothing', async () => {
    const described = await describePipeline(withCli({ code: 1, stdout: '', stderr: '' }), 'X')
    expect(described).toMatchObject({ ok: false, problems: [{ message: 'show failed' }] })
  })

  it('throws when show answers something that is not a description', async () => {
    await expect(
      describePipeline(withCli({ code: 0, stdout: 'nope', stderr: '' }), 'X'),
    ).rejects.toThrow(/JSON/)
    await expect(
      describePipeline(withCli({ code: 0, stdout: '{"format":"other/v9"}', stderr: '' }), 'X'),
    ).rejects.toThrow(/does not know/)
  })
})

describe('parseDescription', () => {
  // The real description, with the first edge's `max_extensions` replaced; none when undefined.
  function withExtensions(max: number | null | undefined) {
    const json = JSON.parse(DEVELOP_FEATURE_SHOW) as { edges: Record<string, unknown>[] }
    if (max !== undefined) json.edges[0]!.max_extensions = max
    return parseDescription(json)?.edges[0]
  }

  it('keeps how many extensions an edge has, or that it has none', () => {
    expect(withExtensions(3)?.max_extensions).toBe(3)
    expect(withExtensions(null)).toMatchObject({ max_extensions: null })
  })

  it('reads an edge that does not say, as an older run record has it', () => {
    const edge = withExtensions(undefined)
    expect(edge).toMatchObject({ from: 'Review', max_iterations: 5 })
    expect(edge?.max_extensions).toBeUndefined()
  })

  it('keeps an edge that asks first, and reads one that does not say', () => {
    const json = JSON.parse(DEVELOP_FEATURE_SHOW) as { edges: Record<string, unknown>[] }
    json.edges[0]!.ask = true
    expect(parseDescription(json)?.edges[0]?.ask).toBe(true)
    const plain = JSON.parse(DEVELOP_FEATURE_SHOW) as { edges: Record<string, unknown>[] }
    expect(parseDescription(plain)?.edges[0]?.ask).toBeUndefined()
  })
})

describe('the limits of a pipeline', () => {
  // The real description with other members in its first step and its limits.
  function withLimits(step: object, limits: object) {
    const json = JSON.parse(DEVELOP_FEATURE_SHOW) as { steps: object[]; limits: object }
    Object.assign(json.steps[0]!, step)
    Object.assign(json.limits, limits)
    return parseDescription(json)
  }

  it('are kept when there are some', () => {
    const description = withLimits(
      { timeout_seconds: 3600, idle_timeout_seconds: 300, command_timeout_seconds: 5400 },
      {
        default_timeout_seconds: 1800,
        default_idle_timeout_seconds: 900,
        default_command_timeout_seconds: 7200,
        step_ceiling: 50,
      },
    )
    expect(description?.steps[0]).toMatchObject({
      timeout_seconds: 3600,
      idle_timeout_seconds: 300,
      command_timeout_seconds: 5400,
    })
    expect(description?.limits).toEqual({
      default_timeout_seconds: 1800,
      default_idle_timeout_seconds: 900,
      default_command_timeout_seconds: 7200,
      step_ceiling: 50,
      runner: 'process',
    })
  })

  it('are null for no limit on the time and the steps', () => {
    const description = withLimits(
      { timeout_seconds: null, idle_timeout_seconds: 900, command_timeout_seconds: 7200 },
      { default_timeout_seconds: null, step_ceiling: null },
    )
    expect(description?.steps[0]?.timeout_seconds).toBeNull()
    expect(description?.limits).toMatchObject({ default_timeout_seconds: null, step_ceiling: null })
  })

  it('do not have the limits for silence when the CLI does not know them', () => {
    const description = withLimits({}, {})
    expect(description?.steps[0]?.timeout_seconds).toBe(1800)
    expect(description?.steps[0]?.idle_timeout_seconds).toBeUndefined()
    expect(description?.limits.default_command_timeout_seconds).toBeUndefined()
  })
})

describe('parseProblems', () => {
  it('reads a Windows path that holds a colon', () => {
    expect(parseProblems('error: C:\\defs\\P.synapse:3:9: bad thing')[0]).toMatchObject({
      file: 'C:\\defs\\P.synapse',
      line: 3,
      column: 9,
      message: 'bad thing',
    })
  })

  it('reads warnings and keeps a line of another shape whole', () => {
    expect(parseProblems('warning: /d/A.synapse:1:1: odd\nsomething else\n\n')).toEqual([
      { severity: 'warning', file: '/d/A.synapse', line: 1, column: 1, message: 'odd' },
      { severity: 'error', file: null, line: null, column: null, message: 'something else' },
    ])
  })
})

describe('guardLabel', () => {
  it('shortens an outcome test to the outcome', () => {
    expect(guardLabel({ '==': [{ var: 'outcome' }, 'Changes_Requested'] })).toBe(
      'Changes_Requested',
    )
  })

  it('writes any other rule as JSON and no guard as null', () => {
    expect(guardLabel({ '>': [{ var: 'x' }, 1] })).toBe('{">":[{"var":"x"},1]}')
    expect(guardLabel(null)).toBeNull()
  })

  it('writes patterns as they stand in the file', () => {
    const result = { variable: 'result' }
    const count = { variable: 'count' }
    expect(
      guardLabel([
        [result, 'failing', count],
        [{ name: 'gt' }, count, 0],
      ]),
    ).toBe('[[:result, "failing", :count], [gt, :count, 0]]')
    expect(guardLabel([[result, 'say "x"', ['a', true, false]]])).toBe(
      '[[:result, "say \\"x\\"", ["a", True, False]]]',
    )
    expect(guardLabel([[result, { name: 'outcome' }, 'Done']])).toBe('Done')
  })
})

describe('the outcomes of a step', () => {
  const withOutcomes = () => {
    const description = JSON.parse(DEVELOP_FEATURE_SHOW) as {
      steps: Record<string, unknown>[]
    }
    description.steps[2]!.outcomes = [
      { word: 'Approved', meaning: 'Every requirement is met.' },
      { word: 'Changes_Requested', meaning: 'Something is unmet.' },
    ]
    return description
  }

  it('are the words and meanings a step declares, in order', () => {
    const parsed = parseDescription(withOutcomes())
    expect(parsed?.steps[2]?.outcomes).toEqual([
      { word: 'Approved', meaning: 'Every requirement is met.', data: null },
      { word: 'Changes_Requested', meaning: 'Something is unmet.', data: null },
    ])
  })

  it('are null for a step that declares none, whether the CLI says null or says nothing', () => {
    const parsed = parseDescription(JSON.parse(DEVELOP_FEATURE_SHOW))
    expect(parsed?.steps[0]?.outcomes).toBeNull()
    const explicit = withOutcomes()
    explicit.steps[0]!.outcomes = null
    expect(parseDescription(explicit)?.steps[0]?.outcomes).toBeNull()
  })
})

describe('the input a pipeline declares', () => {
  it('a description with input parses', () => {
    const description = JSON.parse(DEVELOP_FEATURE_SHOW) as Record<string, unknown>
    description.input = {
      fields: [
        {
          name: 'task_id',
          type: 'string',
          required: true,
          description: 'The task.',
          pattern: '^[a-z]+-[0-9]+$',
        },
        {
          name: 'files',
          type: 'list',
          required: false,
          description: 'Files.',
          items: {
            fields: [{ name: 'path', type: 'string', required: true, description: 'A path.' }],
          },
        },
      ],
      checks: [{ '!=': [{ var: 'task_id' }, 'x-1'] }],
      single_text_field: 'task_id',
    }
    const parsed = parseDescription(description)
    expect(parsed?.input?.single_text_field).toBe('task_id')
    expect(parsed?.input?.fields[0]).toMatchObject({ name: 'task_id', pattern: '^[a-z]+-[0-9]+$' })
    expect(parsed?.input?.fields[1]?.items).toEqual({
      fields: [{ name: 'path', type: 'string', required: true, description: 'A path.' }],
    })
    expect(parsed?.input?.checks).toHaveLength(1)
  })

  it('a description without input parses with null', () => {
    expect(parseDescription(JSON.parse(DEVELOP_FEATURE_SHOW))?.input).toBeNull()
    const explicit = JSON.parse(DEVELOP_FEATURE_SHOW) as Record<string, unknown>
    explicit.input = null
    expect(parseDescription(explicit)?.input).toBeNull()
  })
})

describe('the data a step declares', () => {
  it("parses a step's data and an outcome's data", () => {
    const description = JSON.parse(DEVELOP_FEATURE_SHOW) as { steps: Record<string, unknown>[] }
    description.steps[2]!.data = {
      fields: [{ name: 'task_note', type: 'string', required: true, description: 'The note.' }],
      checks: [],
    }
    description.steps[2]!.outcomes = [
      { word: 'Approved', meaning: 'Every requirement is met.', data: null },
      {
        word: 'Changes_Requested',
        meaning: 'Something is unmet.',
        data: [
          {
            name: 'problems',
            type: 'list',
            required: true,
            description: 'What to fix.',
            items: {
              fields: [{ name: 'issue', type: 'string', required: true, description: 'What.' }],
            },
          },
        ],
      },
    ]
    const step = parseDescription(description)?.steps[2]
    expect(step?.data?.fields.map((f) => f.name)).toEqual(['task_note'])
    expect(step?.outcomes?.[0]?.data).toBeNull()
    expect(step?.outcomes?.[1]?.data?.[0]).toMatchObject({ name: 'problems', type: 'list' })
  })

  it('a description without them parses with nulls', () => {
    const parsed = parseDescription(JSON.parse(DEVELOP_FEATURE_SHOW))
    expect(parsed?.steps[0]?.data).toBeNull()
    const explicit = JSON.parse(DEVELOP_FEATURE_SHOW) as { steps: Record<string, unknown>[] }
    explicit.steps[0]!.data = null
    explicit.steps[0]!.outcomes = [{ word: 'Done', meaning: 'Done.' }]
    const step = parseDescription(explicit)?.steps[0]
    expect(step?.data).toBeNull()
    expect(step?.outcomes?.[0]?.data).toBeNull()
  })
})

describe('a step that runs another pipeline', () => {
  it('keeps the pipeline and on_fail of a step, and reads a step without them', () => {
    const description = JSON.parse(DEVELOP_FEATURE_SHOW) as { steps: Record<string, unknown>[] }
    description.steps[0]!.pipeline = 'Compile'
    description.steps[0]!.on_fail = 'continue'
    description.steps[1]!.pipeline = null
    description.steps[1]!.on_fail = null
    const steps = parseDescription(description)?.steps
    expect(steps?.[0]).toMatchObject({ pipeline: 'Compile', on_fail: 'continue' })
    expect(steps?.[1]).toMatchObject({ pipeline: null, on_fail: null })
    expect(steps?.[2]?.pipeline).toBeUndefined()
    expect(steps?.[2]?.on_fail).toBeUndefined()
  })
})

describe('a step that chooses its pipeline', () => {
  const small = { '<': [{ var: 'data.files' }, 3] }
  const choice = {
    cases: [
      { when: { '==': [{ var: 'outcome' }, 'Docs_Only'] }, pipeline: 'Docs_Change' },
      { when: small, pipeline: 'Small_Fix' },
    ],
    else: 'Full_Feature',
  }

  it('keeps the choice of a step, and reads a step with null and one without it', () => {
    const description = JSON.parse(DEVELOP_FEATURE_SHOW) as { steps: Record<string, unknown>[] }
    description.steps[0]!.pipeline = null
    description.steps[0]!.choice = choice
    description.steps[1]!.choice = null
    const steps = parseDescription(description)?.steps
    expect(steps?.[0]).toMatchObject({ pipeline: null, choice })
    expect(steps?.[1]?.choice).toBeNull()
    expect(steps?.[2]).toBeDefined()
    expect(steps?.[2]?.choice).toBeUndefined()
  })

  it('has a row per case, in order, and a last one without a condition', () => {
    expect(caseRows(choice)).toEqual([
      { condition: 'Docs_Only', pipeline: 'Docs_Change' },
      { condition: '{"<":[{"var":"data.files"},3]}', pipeline: 'Small_Fix' },
      { condition: null, pipeline: 'Full_Feature' },
    ])
  })

  it('is one line with each rule as JSON, as show prints it', () => {
    expect(choiceText(choice)).toBe(
      'Docs_Change when {"==":[{"var":"outcome"},"Docs_Only"]}, ' +
        'Small_Fix when {"<":[{"var":"data.files"},3]}, else Full_Feature',
    )
  })
})

describe('a pipeline with handler steps', () => {
  it('keeps the handler a step names, the handler mark and the pipeline on_fail', () => {
    const description = JSON.parse(DEVELOP_FEATURE_SHOW) as Record<string, unknown> & {
      steps: Record<string, unknown>[]
    }
    description.steps[0]!.on_fail = 'Diagnose'
    description.steps[0]!.handler = false
    description.steps[2]!.on_fail = null
    description.steps[2]!.handler = true
    description.on_fail = 'Review'
    const parsed = parseDescription(description)
    expect(parsed?.steps[0]).toMatchObject({ on_fail: 'Diagnose', handler: false })
    expect(parsed?.steps[2]).toMatchObject({ on_fail: null, handler: true })
    expect(parsed?.on_fail).toBe('Review')
  })

  it('reads a description without them', () => {
    const parsed = parseDescription(JSON.parse(DEVELOP_FEATURE_SHOW))
    expect(parsed?.steps[0]?.handler).toBeUndefined()
    expect(parsed?.on_fail).toBeUndefined()
  })
})

describe('describeStepPrompt', () => {
  const prompt = JSON.stringify({
    format: 'synapse-pipeline-prompt/v1',
    pipeline: 'P',
    step: 'A',
    prompt: 'You review.\n\nDo it.',
    parts: [
      { kind: 'role', authored: true, text: 'You review.' },
      { kind: 'assignment', authored: true, text: 'Do it.' },
      { kind: 'contract', authored: false, text: 'Reply with JSON.' },
    ],
  })

  function recording(result: CliResult) {
    const calls: { args: readonly string[]; stdin: string | undefined }[] = []
    const transport = fakeTransport({
      files: {},
      paths: { definitionDirs: [], recordsDir: null },
      cli: (_binary, args, options) => {
        calls.push({ args, stdin: options?.stdin })
        return result
      },
    })
    return { calls, transport }
  }

  it('asks for the step by name and has the prompt the CLI built', async () => {
    const { calls, transport } = recording({ code: 0, stdout: prompt, stderr: '' })
    expect(await describeStepPrompt(transport, 'P', 'A')).toEqual({
      ok: true,
      prompt: 'You review.\n\nDo it.',
      parts: [
        { kind: 'role', authored: true, text: 'You review.' },
        { kind: 'assignment', authored: true, text: 'Do it.' },
        { kind: 'contract', authored: false, text: 'Reply with JSON.' },
      ],
    })
    expect(calls).toEqual([
      { args: ['show', 'P', '--step', 'A', '--format', 'json'], stdin: undefined },
    ])
  })

  it('tells what the author wrote from what the program adds', () => {
    expect(
      splitPrompt([
        { kind: 'role', authored: true, text: 'You review.' },
        { kind: 'assignment', authored: true, text: 'Do it.' },
        { kind: 'protocol', authored: false, text: 'You are running as the step A.' },
        { kind: 'contract', authored: false, text: 'Reply with JSON.' },
      ]),
    ).toEqual({
      authored: 'You review.\n\nDo it.',
      added: 'You are running as the step A.\n\nReply with JSON.',
    })
    expect(splitPrompt([])).toEqual({ authored: '', added: '' })
  })

  it('hands an input to the CLI on standard input', async () => {
    const { calls, transport } = recording({ code: 0, stdout: prompt, stderr: '' })
    await describeStepPrompt(transport, 'P', 'A', '{"n": 1}')
    expect(calls[0]?.args).toEqual(['show', 'P', '--step', 'A', '--format', 'json', '--input', '-'])
    expect(calls[0]?.stdin).toBe('{"n": 1}')
  })

  it('asks for the prompt of a run in a terminal when it is one', async () => {
    const { calls, transport } = recording({ code: 0, stdout: prompt, stderr: '' })
    await describeStepPrompt(transport, 'P', 'A', undefined, 'terminal')
    expect(calls[0]?.args).toEqual([
      'show',
      'P',
      '--step',
      'A',
      '--format',
      'json',
      '--interactive',
    ])
  })

  it('asks for the prompt of a run without a terminal, which can ask, with no flag', async () => {
    const { calls, transport } = recording({ code: 0, stdout: prompt, stderr: '' })
    await describeStepPrompt(transport, 'P', 'A', undefined, 'question')
    expect(calls[0]?.args).toEqual(['show', 'P', '--step', 'A', '--format', 'json'])
  })

  it('says why when the CLI cannot, such as for an input that is not JSON', async () => {
    const { transport } = recording({
      code: 1,
      stdout: '',
      stderr: 'error: --input - is not JSON: UNEXPECTED_CHARACTER at byte 1\n',
    })
    expect(await describeStepPrompt(transport, 'P', 'A', 'x')).toEqual({
      ok: false,
      message: '--input - is not JSON: UNEXPECTED_CHARACTER at byte 1',
    })
  })

  it('throws for an answer that is not a prompt of a format it knows', async () => {
    await expect(
      describeStepPrompt(recording({ code: 0, stdout: 'x', stderr: '' }).transport, 'P', 'A'),
    ).rejects.toThrow('did not answer JSON')
    await expect(
      describeStepPrompt(
        recording({ code: 0, stdout: '{"format":"x"}', stderr: '' }).transport,
        'P',
        'A',
      ),
    ).rejects.toThrow('does not know')
  })
})
