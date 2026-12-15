import { describe, expect, it } from 'vitest'
import type { CliResult } from '../../shared/transport.ts'
import { fakeTransport } from './fake-transport.ts'
import {
  exportPipeline,
  exportPipelineTo,
  importPipeline,
  previewImport,
  unresolved,
} from './pipeline-files.ts'

const EXPORT = '{"format": "synapse-pipeline-export/v1"}\n'

const DOCUMENT = {
  format: 'synapse-pipeline-import/v1',
  pipeline: 'Ship',
  exported_by: 'synapse-pipeline 0.42.0',
  dry_run: true,
  imported: false,
  definitions: [
    {
      kind: 'pipeline',
      name: 'Ship',
      state: 'new',
      file: '/defs/Ship.synapse',
      text: 'Pipeline Ship {}\n',
      here: null,
      written: false,
    },
    {
      kind: 'agent',
      name: 'Developer',
      state: 'different',
      file: '/defs/agents/Developer.synapse',
      text: 'Agent Developer {}\n',
      here: 'Agent Developer { }\n',
      written: false,
    },
    {
      kind: 'agent',
      name: 'Reviewer',
      state: 'same',
      file: '/defs/agents/Reviewer.synapse',
      text: 'Agent Reviewer {}\n',
      here: 'Agent Reviewer {}\n',
      written: false,
    },
  ],
  warnings: ['the harness codex is not installed'],
  check_passed: null,
}

const PREVIEW: CliResult = { code: 0, stdout: JSON.stringify(DOCUMENT), stderr: '' }

// A transport whose CLI answers `result`, and the calls it was given.
function answering(result: CliResult) {
  const calls: { args: readonly string[]; stdin: string | undefined }[] = []
  const transport = fakeTransport({
    files: {},
    paths: { definitionDirs: [], recordsDir: null },
    cli: (binary, args, options) => {
      expect(binary).toBe('synapse-pipeline')
      calls.push({ args, stdin: options?.stdin })
      return result
    },
  })
  return { transport, calls }
}

describe('exporting a pipeline', () => {
  it('returns the text as the program wrote it', async () => {
    const { transport, calls } = answering({ code: 0, stdout: EXPORT, stderr: '' })
    expect(await exportPipeline(transport, 'Ship')).toBe(EXPORT)
    expect(calls).toEqual([{ args: ['export', 'Ship'], stdin: undefined }])
  })

  it('passes the file to write to', async () => {
    const { transport, calls } = answering({ code: 0, stdout: '', stderr: '' })
    await exportPipelineTo(transport, 'Ship', '/home/me/Ship.json')
    expect(calls).toEqual([
      { args: ['export', 'Ship', '--out', '/home/me/Ship.json'], stdin: undefined },
    ])
  })

  it('throws the reason of a refusal', async () => {
    const { transport } = answering({
      code: 1,
      stdout: '',
      stderr: 'error: cannot write /x/Ship.json\n',
    })
    await expect(exportPipelineTo(transport, 'Ship', '/x/Ship.json')).rejects.toThrow(
      /^cannot write \/x\/Ship\.json$/,
    )
    await expect(exportPipeline(transport, 'Ship')).rejects.toThrow(/^cannot write/)
  })

  it('leaves warnings about other files out of the reason', async () => {
    const { transport } = answering({
      code: 1,
      stdout: '',
      stderr:
        'warning: /defs/Broken.synapse:1:8: expected a name\nerror: cannot write /x/Ship.json\n',
    })
    await expect(exportPipelineTo(transport, 'Ship', '/x/Ship.json')).rejects.toThrow(
      /^cannot write \/x\/Ship\.json$/,
    )
  })
})

describe('importing a pipeline', () => {
  it('previews the text it is given', async () => {
    const { transport, calls } = answering(PREVIEW)
    const answer = await previewImport(transport, EXPORT)
    expect(calls).toEqual([{ args: ['import', '-', '--json', '--dry-run'], stdin: EXPORT }])
    expect(answer).toEqual({
      pipeline: 'Ship',
      exportedBy: 'synapse-pipeline 0.42.0',
      imported: false,
      definitions: DOCUMENT.definitions,
      warnings: ['the harness codex is not installed'],
      checkPassed: null,
      problems: [],
    })
  })

  it('names the definitions to replace', async () => {
    const { transport, calls } = answering(PREVIEW)
    await importPipeline(transport, EXPORT, ['Developer', 'Ship'])
    expect(calls).toEqual([
      { args: ['import', '-', '--json', '--replace', 'Developer', 'Ship'], stdin: EXPORT },
    ])
  })

  it('has no --replace without names', async () => {
    const { transport, calls } = answering(PREVIEW)
    await importPipeline(transport, EXPORT, [])
    expect(calls).toEqual([{ args: ['import', '-', '--json'], stdin: EXPORT }])
  })

  it('reads a document that comes with exit code 1', async () => {
    const { transport } = answering({
      code: 1,
      stdout: JSON.stringify({ ...DOCUMENT, imported: true, check_passed: false }),
      stderr: "error: /defs/Ship.synapse:2:19: unknown attribute 'Harnes'\n",
    })
    expect(await importPipeline(transport, EXPORT, ['Developer'])).toMatchObject({
      imported: true,
      checkPassed: false,
      problems: [
        {
          severity: 'error',
          file: '/defs/Ship.synapse',
          line: 2,
          column: 19,
          message: "unknown attribute 'Harnes'",
        },
      ],
    })
  })

  it('throws the reason of a refusal', async () => {
    const { transport } = answering({
      code: 1,
      stdout: '',
      stderr: 'error: this is not an export\n',
    })
    await expect(previewImport(transport, 'hello')).rejects.toThrow(/^this is not an export$/)
  })

  it('throws for a document of another format', async () => {
    const { transport } = answering({
      code: 0,
      stdout: JSON.stringify({ ...DOCUMENT, format: 'synapse-pipeline-import/v2' }),
      stderr: '',
    })
    await expect(previewImport(transport, EXPORT)).rejects.toThrow('does not know')
  })

  it('does not send a text that is too long', async () => {
    const { transport, calls } = answering(PREVIEW)
    // Two quotes are added, and each line feed becomes two characters.
    await previewImport(transport, 'x'.repeat(899_998))
    expect(calls).toHaveLength(1)
    for (const text of ['x'.repeat(899_999), '\n'.repeat(450_000), '€'.repeat(300_000)]) {
      await expect(previewImport(transport, text)).rejects.toThrow('synapse-pipeline import')
      await expect(importPipeline(transport, text, [])).rejects.toThrow('synapse-pipeline import')
    }
    expect(calls).toHaveLength(1)
  })
})

describe('unresolved', () => {
  it('gives the different definitions that are not chosen to be replaced', async () => {
    const answer = await previewImport(answering(PREVIEW).transport, EXPORT)
    expect(unresolved(answer, new Set()).map((d) => d.name)).toEqual(['Developer'])
    expect(unresolved(answer, new Set(['Ship'])).map((d) => d.name)).toEqual(['Developer'])
    expect(unresolved(answer, new Set(['Developer']))).toEqual([])
  })
})
