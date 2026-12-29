import { describe, expect, it } from 'vitest'
import { delimiter } from 'node:path'
import { defaultConfig } from '../shared/calls.ts'
import { cliEnvironment, refuseCli } from './cli.ts'

describe('refuseCli', () => {
  it('allows the read-only and housekeeping subcommands of synapse-pipeline', () => {
    for (const sub of ['check', 'show', 'definitions', 'list', 'info', 'changes', 'cleanup']) {
      expect(refuseCli('synapse-pipeline', [sub, 'x'])).toBeNull()
    }
  })

  it('synapse-pipeline name is allowed', () => {
    expect(refuseCli('synapse-pipeline', ['name', 'synapse-001', 'Fix login'])).toBeNull()
    expect(refuseCli('synapse-pipeline', ['name', 'synapse-001'])).toBeNull()
  })

  it('export takes one pipeline name', () => {
    expect(refuseCli('synapse-pipeline', ['export', 'Develop_Feature'])).toBeNull()
    for (const rest of [[], ['A', 'B'], ['../a'], ['1a'], ['a-b'], ['A\n'], ['']]) {
      expect(refuseCli('synapse-pipeline', ['export', ...rest]), rest.join(' ')).toMatch(
        /one pipeline name/,
      )
    }
    expect(refuseCli('synapse', ['export', 'A'])).toMatch(/not allowed/)
  })

  it('export --out is refused', () => {
    for (const rest of [['A', '--out', '/tmp/a.json'], ['--out', '/tmp/a.json', 'A'], ['--out']]) {
      expect(refuseCli('synapse-pipeline', ['export', ...rest]), rest.join(' ')).toMatch(
        /one pipeline name/,
      )
    }
  })

  it('import reads standard input only', () => {
    for (const rest of [
      ['-', '--json'],
      ['-', '--json', '--dry-run'],
      ['-', '--json', '--replace', 'Developer', 'Reviewer'],
      ['-', '--json', '--dry-run', '--replace', 'Developer'],
    ]) {
      expect(refuseCli('synapse-pipeline', ['import', ...rest]), rest.join(' ')).toBeNull()
    }
    for (const rest of [[], ['/tmp/a.json', '--json'], ['a.json'], ['--json', '-']]) {
      expect(refuseCli('synapse-pipeline', ['import', ...rest]), rest.join(' ')).toMatch(
        /only standard input/,
      )
    }
  })

  it('import may replace more than 32 definitions', () => {
    const replacing = (count: number) => [
      ...['import', '-', '--json', '--replace'],
      ...Array<string>(count).fill('Developer'),
    ]
    expect(refuseCli('synapse-pipeline', replacing(40))).toBeNull()
    expect(refuseCli('synapse-pipeline', replacing(996))).toBeNull()
    expect(refuseCli('synapse-pipeline', replacing(997))).toMatch(/too many/)
  })

  it('import refuses any other flag', () => {
    for (const rest of [
      [],
      ['--dry-run'],
      ['--json', '--force'],
      ['--json', '--dry-run', '--dry-run'],
      ['--json', '/tmp/a.json'],
      ['--json', '--replace'],
      ['--json', '--replace', 'A', '--dry-run'],
      ['--json', '--replace', '../a'],
    ]) {
      expect(refuseCli('synapse-pipeline', ['import', '-', ...rest]), rest.join(' ')).toMatch(
        /import takes only/,
      )
    }
  })

  it('refuses run, which is started through startRun', () => {
    expect(refuseCli('synapse-pipeline', ['run', 'p'])).toMatch(/not allowed/)
  })

  it('allows config, status and the read-only commands of the vault', () => {
    expect(refuseCli('synapse', ['write-node'])).toMatch(/not allowed/)
    expect(refuseCli('synapse', ['vault-delete', 'a.md'])).toMatch(/not allowed/)
    expect(refuseCli('synapse', ['vault-list'])).toBeNull()
    expect(refuseCli('synapse', ['vault-list', 'x'])).toMatch(/no arguments/)
    expect(refuseCli('synapse', ['vault-read', 'designs/a.md'])).toBeNull()
    expect(refuseCli('synapse', ['vault-search-text', 'two words'])).toBeNull()
    expect(refuseCli('synapse', ['vault-links', 'a.md'])).toBeNull()
    expect(refuseCli('synapse', ['vault-backlinks', 'a.md'])).toBeNull()
    expect(refuseCli('synapse', ['vault-doc-map', 'a.md'])).toBeNull()
    expect(refuseCli('synapse', ['vault-doc-map', '--x'])).toMatch(/one argument/)
    expect(refuseCli('synapse', ['vault-doc-map'])).toMatch(/one argument/)
    expect(
      refuseCli('synapse', ['vault-search', '--fields', 'frontmatter.title,frontmatter.updated']),
    ).toBeNull()
    expect(refuseCli('synapse', ['vault-search'])).toMatch(/only --fields/)
    expect(refuseCli('synapse', ['vault-search', '--fields'])).toMatch(/only --fields/)
    expect(refuseCli('synapse', ['vault-search', '--fields', 'a b'])).toMatch(/only --fields/)
    expect(refuseCli('synapse', ['vault-search', '--namespace', 'x@y'])).toMatch(/only --fields/)
    expect(refuseCli('synapse', ['vault-read'])).toMatch(/one argument/)
    expect(refuseCli('synapse', ['vault-read', '--help'])).toMatch(/one argument/)
    expect(refuseCli('synapse', ['vault-read', 'a.md', 'b.md'])).toMatch(/one argument/)
    expect(refuseCli('synapse', ['vault-write', 'a.md'])).toMatch(/not allowed/)
    expect(refuseCli('synapse', ['vault-patch', 'a.md'])).toMatch(/not allowed/)
    expect(refuseCli('synapse', ['status'])).toMatch(/not allowed/)
    expect(refuseCli('synapse', ['config', 'list'])).toBeNull()
    expect(refuseCli('synapse', ['config', 'list', '--format', 'json'])).toBeNull()
    expect(refuseCli('synapse', ['config', 'set', 'SYNAPSE_VAULT_DIR', '/a b'])).toBeNull()
    expect(refuseCli('synapse', ['config', 'set', 'SYNAPSE_VAULT_PUSH_EVERY', '--x'])).toBeNull()
    expect(refuseCli('synapse', ['config', 'unset', 'SYNAPSE_VAULT_DIR'])).toBeNull()
  })
  it('allows the views and reports of vault-search and vault-check', () => {
    expect(
      refuseCli('synapse', ['vault-search', '--fields', 'frontmatter.title', '--format', 'json']),
    ).toBeNull()
    expect(
      refuseCli('synapse', ['vault-search', '--format', 'text', '--fields', 'frontmatter.title']),
    ).toBeNull()
    expect(refuseCli('synapse', ['vault-search', '--view', 'Open_Tasks'])).toBeNull()
    expect(
      refuseCli('synapse', ['vault-search', '--view', 'Open_Tasks', '--format', 'json']),
    ).toBeNull()
    expect(
      refuseCli('synapse', ['vault-search', '--report', 'Status', '--format', 'json']),
    ).toBeNull()
    expect(
      refuseCli('synapse', [
        'vault-search',
        '--format',
        'json',
        '--report',
        'Status',
        '--source',
        '-',
      ]),
    ).toBeNull()
    expect(
      refuseCli('synapse', [
        'vault-search',
        '--view',
        'Open_Tasks',
        '--source',
        '-',
        '--format',
        'text',
      ]),
    ).toBeNull()
    expect(refuseCli('synapse', ['vault-search', '--views'])).toBeNull()
    expect(refuseCli('synapse', ['vault-search', '--views', '--format', 'json'])).toBeNull()
    expect(refuseCli('synapse', ['vault-search', '--format', 'json', '--reports'])).toBeNull()
    expect(refuseCli('synapse', ['vault-check', '--format', 'json'])).toBeNull()
    expect(refuseCli('synapse', ['vault-check', '--format', 'json', '--source', '-'])).toBeNull()
    expect(refuseCli('synapse', ['vault-check', '--source', '-', '--format', 'json'])).toBeNull()
    expect(refuseCli('synapse', ['vault-search', '--format', 'json'])).toMatch(/only --fields/)
    expect(refuseCli('synapse', ['vault-search', '--fields', 'a', '--format', 'xml'])).toMatch(
      /only --fields/,
    )
    expect(refuseCli('synapse', ['vault-search', '--fields', 'a', '--fields', 'b'])).toMatch(
      /only --fields/,
    )
    expect(refuseCli('synapse', ['vault-search', '--fields', 'a', '--source', '-'])).toMatch(
      /only --fields/,
    )
    expect(refuseCli('synapse', ['vault-search', '--fields', 'a', '--view', 'Open_Tasks'])).toMatch(
      /only --fields/,
    )
    expect(refuseCli('synapse', ['vault-search', '--view'])).toMatch(/only --fields/)
    expect(refuseCli('synapse', ['vault-search', '--view', '1st'])).toMatch(/only --fields/)
    expect(refuseCli('synapse', ['vault-search', '--view', 'Open-Tasks'])).toMatch(/only --fields/)
    expect(refuseCli('synapse', ['vault-search', '--report', '../Status'])).toMatch(/only --fields/)
    expect(refuseCli('synapse', ['vault-search', '--view', 'A', '--report', 'B'])).toMatch(
      /only --fields/,
    )
    expect(refuseCli('synapse', ['vault-search', '--views', '--reports'])).toMatch(/only --fields/)
    expect(refuseCli('synapse', ['vault-search', '--views', '--views'])).toMatch(/only --fields/)
    expect(refuseCli('synapse', ['vault-search', '--views', '--source', '-'])).toMatch(
      /only --fields/,
    )
    expect(
      refuseCli('synapse', ['vault-search', '--view', 'A', '--source', 'file.synapse']),
    ).toMatch(/only --fields/)
    expect(
      refuseCli('synapse', ['vault-search', '--view', 'A', '--source', '-', '--source', '-']),
    ).toMatch(/only --fields/)
    expect(refuseCli('synapse', ['vault-check'])).toMatch(/only --format json/)
    expect(refuseCli('synapse', ['vault-check', '--format', 'text'])).toMatch(/only --format json/)
    expect(refuseCli('synapse', ['vault-check', '--source', '-'])).toMatch(/only --format json/)
    expect(
      refuseCli('synapse', ['vault-check', '--format', 'json', '--source', 'a.synapse']),
    ).toMatch(/only --format json/)
    expect(refuseCli('synapse', ['vault-check', '--format', 'json', '--format', 'json'])).toMatch(
      /only --format json/,
    )
    expect(refuseCli('synapse', ['vault-check', '--format', 'json', '--fix'])).toMatch(
      /only --format json/,
    )
  })

  it('allows projects to be listed and one to be added, and nothing else of it', () => {
    expect(refuseCli('synapse', ['projects'])).toBeNull()
    expect(refuseCli('synapse', ['projects', 'list'])).toBeNull()
    expect(refuseCli('synapse', ['projects', '--format', 'json'])).toBeNull()
    expect(refuseCli('synapse', ['projects', 'list', '--format', 'text'])).toBeNull()
    expect(refuseCli('synapse', ['projects', 'add', 'thing', 'tg'])).toBeNull()
    expect(refuseCli('synapse', ['projects', '--format', 'xml'])).toMatch(/list or add/)
    expect(refuseCli('synapse', ['projects', 'list', 'extra'])).toMatch(/list or add/)
    expect(refuseCli('synapse', ['projects', 'remove', 'thing'])).toMatch(/list or add/)
    expect(refuseCli('synapse', ['projects', 'add', 'thing'])).toMatch(/name and a prefix/)
    expect(refuseCli('synapse', ['projects', 'add', '--x', 'tg'])).toMatch(/name and a prefix/)
    expect(refuseCli('synapse', ['projects', 'add', 'thing', 'tg', 'more'])).toMatch(
      /name and a prefix/,
    )
    expect(refuseCli('synapse-pipeline', ['projects'])).toMatch(/not allowed/)
  })

  it('allows the five forms of brain the page needs, and nothing else of it', () => {
    for (const rest of [
      ['list', '--format', 'json'],
      ['log', '--since', '2026-01-31T09:00:00Z', '--format', 'json'],
      ['pin', 'f-0a1b2c3d'],
      ['unpin', 'f-0a1b2c3d'],
      ['forget', 'f-0a1b2c3d'],
      ['forget', 'e-0a1b2c3d'],
      ['forget', 'i-0a1b2c3d'],
    ]) {
      expect(refuseCli('synapse', ['brain', ...rest]), rest.join(' ')).toBeNull()
    }
    for (const rest of [
      [],
      ['list'],
      ['list', '--format', 'text'],
      ['list', '--format', 'json', 'x'],
      ['pin'],
      ['pin', 'e-0a1b2c3d'],
      ['unpin', 'e-0a1b2c3d'],
      ['pin', 'f-0a1b2c3d', 'x'],
      ['pin', 'f-0A1B2C3D'],
      ['pin', 'f-0a1b2c3'],
      ['forget'],
      ['forget', '--help'],
      ['forget', 'f-0a1b2c3d4'],
      ['forget', 'f-0a1b2c3g'],
      ['forget', 'x-0a1b2c3d'],
      ['forget', 'f-0a1b2c3d\n'],
      ['forget', 'e-0a1b2c3d', 'f-0a1b2c3d'],
      ['log'],
      ['log', '--follow', '--format', 'json'],
      ['log', '--since', '2026-01-31T09:00:00Z', '--format', 'json', '--follow'],
      ['log', '--since', '2026-01-31T09:00:00Z', '--format', 'text'],
      ['log', '--since', '2026-01-31', '--format', 'json'],
      ['log', '--since', '2026-01-31T09:00:00+01:00', '--format', 'json'],
      ['log', '--since', '2026-01-31T09:00:00Z\n', '--format', 'json'],
      ['log', '--since', '2026-01-31T09:00:00Z', '--format', 'json', 'x'],
      ['learn', 'x'],
      ['sleep'],
      ['ask', 'x'],
    ]) {
      expect(refuseCli('synapse', ['brain', ...rest]), rest.join(' ')).toMatch(/brain takes only/)
    }
    expect(refuseCli('synapse-pipeline', ['brain', 'list', '--format', 'json'])).toMatch(
      /not allowed/,
    )
  })

  it('allows personality to be shown as JSON, and nothing else of it', () => {
    const form = ['personality', 'show', '--format', 'json']
    expect(refuseCli('synapse', form)).toBeNull()
    for (const rest of [
      [],
      ['show'],
      ['show', '--format', 'text'],
      ['show', '--format', 'json', 'x'],
      ['seed', 'x'],
      ['seed'],
      ['notice', 'x', '--session', 'claude:s1'],
      ['log'],
      ['reset'],
      ['--help'],
    ]) {
      expect(refuseCli('synapse', ['personality', ...rest]), rest.join(' ')).toBe(
        'personality takes only show with --format json',
      )
    }
    expect(refuseCli('synapse-pipeline', form)).toMatch(/not allowed/)
  })

  it('allows the four schema forms the app needs, each with --json, and nothing else', () => {
    const refusal = 'schema takes list, show <id>, check - or new <kind>, each with --json'
    for (const args of [
      ['schema', 'list', '--json'],
      ['schema', 'show', 'vault-task-note/v1', '--json'],
      ['schema', 'show', 'my_kind/v2', '--json'],
      ['schema', 'show', 'a/b/c', '--json'],
      ['schema', 'check', '-', '--json'],
      ['schema', 'new', 'meeting-note', '--json'],
      ['schema', 'new', 'm2', '--json'],
    ]) {
      expect(refuseCli('synapse', args)).toBeNull()
    }
    for (const args of [
      ['schema'],
      ['schema', 'list'],
      ['schema', 'list', '--json', '--extra'],
      ['schema', 'show', 'meeting-note', '--json'],
      ['schema', 'show', '../etc/v1', '--json'],
      ['schema', 'show', 'kind/', '--json'],
      ['schema', 'show', '/v1', '--json'],
      ['schema', 'show', 'kind/v1'],
      ['schema', 'check', 'file.synapse', '--json'],
      ['schema', 'check', '-'],
      ['schema', 'new', 'Meeting', '--json'],
      ['schema', 'new', '-kind', '--json'],
      ['schema', 'new', 'kind/v1', '--json'],
      ['schema', 'new', 'meeting-note'],
      ['schema', 'delete', 'kind/v1', '--json'],
    ]) {
      expect(refuseCli('synapse', args)).toBe(refusal)
    }
    expect(refuseCli('synapse-pipeline', ['schema', 'list', '--json'])).toMatch(/not allowed/)
  })

  describe('of the code index', () => {
    const ns = ['--namespace', 'widget@main']
    const refused = (...args: string[]) =>
      expect(refuseCli('synapse', args), args.join(' ')).toMatch(/of the code index only/)

    it('allows each form that reads an index', () => {
      for (const args of [
        ['index', 'map', '--json', ...ns],
        ['index', 'show', 'src/app', '--json', ...ns],
        ['index', 'show', '(root)', '--json', ...ns],
        ['index', 'show', '.', '--cluster', '--json', ...ns],
        ['index', 'find', 'two words', '--limit', '50', '--json', ...ns],
        ['callers', 'Resolve', '--json', '--limit', '200', ...ns],
        ['callers', 'Resolve', '--defs', '--json', '--limit', '200', ...ns],
      ]) {
        expect(refuseCli('synapse', args), args.join(' ')).toBeNull()
      }
    })

    it('refuses its other commands and flags', () => {
      refused('index')
      refused('index', 'refresh')
      refused('index', 'refresh', ...ns)
      refused('index', 'refresh', '--repo', '/work/widget')
      refused('index', 'list', '--json')
      refused('index', 'lookup', 'src/a.adb', ...ns)
      refused('index', 'map', '--clusters', '--json', ...ns)
      refused('callers', 'Resolve', '--all', '--json', '--limit', '200', ...ns)
      refused('callers', 'Resolve', '--refs', '/x/_refs.tsv', '--json', '--limit', '200')
    })

    it('takes a namespace with a space, as of a folder without a remote', () => {
      expect(
        refuseCli('synapse', ['index', 'map', '--json', '--namespace', 'my repo@main']),
      ).toBeNull()
    })

    it('refuses a form without --json, a limit or a namespace', () => {
      refused('index', 'map', ...ns)
      refused('index', 'map', '--json')
      refused('index', 'show', 'src', ...ns)
      refused('index', 'find', 'a', '--json', ...ns)
      refused('callers', 'Resolve', ...ns)
      refused('callers', 'Resolve', '--json', ...ns)
    })

    it('refuses a flag, nothing or too much as what is looked for', () => {
      const find = (text: string) => ['index', 'find', text, '--limit', '50', '--json', ...ns]
      refused('index', 'show', '--cluster', '--json', ...ns)
      refused(...find('--help'))
      refused(...find(''))
      refused(...find('a'.repeat(1025)))
      expect(refuseCli('synapse', find('é'.repeat(1024)))).toBeNull()
      refused('callers', '--refs', '--json', '--limit', '200', ...ns)
    })

    it('refuses a bad limit, a bad namespace and an extra argument', () => {
      refused('index', 'find', 'a', '--limit', '-1', '--json', ...ns)
      refused('index', 'find', 'a', '--limit', 'x', '--json', ...ns)
      for (const bad of [
        'widget',
        '@main',
        'widget@',
        '../x@y',
        '-a@b',
        'a\tb@c',
        'a@b\n',
        'a\\b@c',
        '',
      ]) {
        refused('index', 'map', '--json', '--namespace', bad)
      }
      refused('index', 'map', '--json', ...ns, 'extra')
      refused('index', 'show', 'a', 'b', '--json', ...ns)
    })
  })

  it('refuses the commands that build an index and those of the work directory', () => {
    expect(refuseCli('synapse', ['work-dir', '--list'])).toMatch(/not allowed/)
    expect(refuseCli('synapse', ['tags-cache', '--dump', 'x'])).toMatch(/not allowed/)
    expect(refuseCli('synapse', ['build-refs'])).toMatch(/not allowed/)
  })

  it('refuses the rest of config: other actions, bad names, wrong counts', () => {
    expect(refuseCli('synapse', ['config'])).toMatch(/list, set or unset/)
    expect(refuseCli('synapse', ['config', 'frob'])).toMatch(/list, set or unset/)
    expect(refuseCli('synapse', ['config', 'list', '--format', 'xml'])).toMatch(/only --format/)
    expect(refuseCli('synapse', ['config', 'list', 'extra'])).toMatch(/only --format/)
    expect(refuseCli('synapse', ['config', 'set', 'lower_case', 'v'])).toMatch(/name and a value/)
    expect(refuseCli('synapse', ['config', 'set', '--help', 'v'])).toMatch(/name and a value/)
    expect(refuseCli('synapse', ['config', 'set', 'SYNAPSE_X'])).toMatch(/name and a value/)
    expect(refuseCli('synapse', ['config', 'unset'])).toMatch(/setting name/)
  })

  it('refuses a call with no subcommand and one that starts with a flag', () => {
    expect(refuseCli('synapse-pipeline', [])).toMatch(/subcommand is required/)
    expect(refuseCli('synapse-pipeline', ['--help'])).toMatch(/not allowed/)
  })

  it('refuses too many arguments, a long one and a NUL', () => {
    expect(refuseCli('synapse-pipeline', ['show', ...Array<string>(32).fill('a')])).toMatch(
      /too many/,
    )
    expect(refuseCli('synapse-pipeline', ['show', 'a'.repeat(5000)])).toMatch(/too long/)
    expect(refuseCli('synapse-pipeline', ['show', 'a\0b'])).toMatch(/too long or holds a NUL/)
  })
})

describe('cliEnvironment', () => {
  it('leaves the environment as it is when the app sets nothing', () => {
    expect(cliEnvironment({ A: '1' }, defaultConfig)).toEqual({ A: '1' })
  })

  it('sets the work directory', () => {
    const env = cliEnvironment({}, { ...defaultConfig, workDir: '/w' })
    expect(env.SYNAPSE_WORK_DIR).toBe('/w')
  })

  it('puts the definition directories of the app before the inherited ones', () => {
    const base = { SYNAPSE_PIPELINE_PATH: `/x${delimiter}/y` }
    const env = cliEnvironment(base, { ...defaultConfig, definitionPaths: ['/mine'] })
    expect(env.SYNAPSE_PIPELINE_PATH).toBe(['/mine', '/x', '/y'].join(delimiter))
  })

  it('puts the variables the user set over the environment and over what the app sets', () => {
    const env = cliEnvironment(
      { SYNAPSE_VAULT_DIR: '/inherited', KEEP: 'k' },
      {
        ...defaultConfig,
        workDir: '/w',
        env: { SYNAPSE_VAULT_DIR: '/mine', SYNAPSE_WORK_DIR: '/elsewhere' },
      },
    )
    expect(env).toMatchObject({
      SYNAPSE_VAULT_DIR: '/mine',
      SYNAPSE_WORK_DIR: '/elsewhere',
      KEEP: 'k',
    })
  })

  it('does not change the environment it is given', () => {
    const base = { SYNAPSE_PIPELINE_PATH: '/x' }
    cliEnvironment(base, { ...defaultConfig, definitionPaths: ['/mine'] })
    expect(base.SYNAPSE_PIPELINE_PATH).toBe('/x')
  })
})
