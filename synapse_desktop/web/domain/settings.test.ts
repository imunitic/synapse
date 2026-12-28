import { describe, expect, it } from 'vitest'
import type { CliResult, Transport } from '../../shared/transport.ts'
import { fakeTransport } from './fake-transport.ts'
import {
  clearSetting,
  defaultChoice,
  groupOf,
  isWholeNumber,
  joinItems,
  listItems,
  loadSettings,
  settingsOf,
  saveSetting,
  wordsOf,
} from './settings.ts'

function withCli(answer: (args: string[]) => CliResult, seen: string[][] = []): Transport {
  const base = fakeTransport({
    files: {},
    paths: { definitionDirs: [], recordsDir: null },
  })
  return {
    ...base,
    cli: (binary, args) => {
      expect(binary).toBe('synapse')
      seen.push(args)
      return Promise.resolve(answer(args))
    },
  }
}

const LISTED = JSON.stringify({
  format: 'synapse-config/v1',
  conf: { read: '/h/.claude/synapse.conf', write: '/h/.claude/synapse.conf' },
  settings: [
    {
      key: 'SYNAPSE_VAULT_PUSH_EVERY',
      kind: 'number',
      description: 'How many commits pile up.',
      default: '5',
      required: false,
      environment: true,
      value: '2',
      source: 'environment',
      file: '/h/.claude/synapse.conf',
      file_value: '7',
      shadowed: true,
    },
    {
      key: 'SYNAPSE_VAULT_DIR',
      kind: 'path',
      description: 'The vault.',
      default: null,
      required: true,
      environment: true,
      value: null,
      source: 'unset',
      file: null,
      file_value: null,
      shadowed: false,
    },
  ],
})

describe('loadSettings', () => {
  it('reads what config list answers', async () => {
    const seen: string[][] = []
    const loaded = await loadSettings(
      withCli(() => ({ code: 0, stdout: LISTED, stderr: '' }), seen),
    )
    expect(seen).toEqual([['config', 'list', '--format', 'json']])
    expect(loaded.write).toBe('/h/.claude/synapse.conf')
    expect(loaded.settings.map((s) => [s.key, s.source, s.shadowed])).toEqual([
      ['SYNAPSE_VAULT_PUSH_EVERY', 'environment', true],
      ['SYNAPSE_VAULT_DIR', 'unset', false],
    ])
    expect(loaded.settings[0]).toMatchObject({ file_value: '7', value: '2', default: '5' })
  })

  it('takes the words of a choice, and none from a program that does not send them', async () => {
    const [first] = (JSON.parse(LISTED) as { settings: object[] }).settings
    const answer = JSON.stringify({
      format: 'synapse-config/v1',
      conf: { read: null, write: null },
      settings: [
        first,
        { ...first, key: 'SYNAPSE_BRAIN', kind: 'switch', choices: [] },
        { ...first, key: 'SYNAPSE_BRAIN_EVICT', kind: 'choice', choices: ['oldest', 'random'] },
      ],
    })
    const loaded = await loadSettings(withCli(() => ({ code: 0, stdout: answer, stderr: '' })))
    expect(loaded.settings.map((s) => [s.kind, s.choices, wordsOf(s)])).toEqual([
      ['number', [], null],
      ['switch', [], ['on', 'off']],
      ['choice', ['oldest', 'random'], ['oldest', 'random']],
    ])
  })

  it('fails with the program own reason, and on a form it does not know', async () => {
    await expect(
      loadSettings(withCli(() => ({ code: 1, stdout: '', stderr: 'synapse-config: boom\n' }))),
    ).rejects.toThrow('synapse-config: boom')
    await expect(
      loadSettings(withCli(() => ({ code: 0, stdout: 'not json', stderr: '' }))),
    ).rejects.toThrow(/did not answer JSON/)
    await expect(
      loadSettings(
        withCli(() => ({
          code: 0,
          stdout: JSON.stringify({ format: 'synapse-config/v2' }),
          stderr: '',
        })),
      ),
    ).rejects.toThrow(/does not know/)
  })
})

describe('changing a setting', () => {
  it('sends set and unset with the key, and the value as one argument', async () => {
    const seen: string[][] = []
    const transport = withCli(() => ({ code: 0, stdout: '/p\n', stderr: '' }), seen)
    await saveSetting(transport, 'SYNAPSE_VAULT_DIR', '/a vault')
    await clearSetting(transport, 'SYNAPSE_VAULT_DIR')
    expect(seen).toEqual([
      ['config', 'set', 'SYNAPSE_VAULT_DIR', '/a vault'],
      ['config', 'unset', 'SYNAPSE_VAULT_DIR'],
    ])
  })

  it('throws the reason when the program refuses the value', async () => {
    const refuse = withCli(() => ({
      code: 1,
      stdout: '',
      stderr: 'synapse-config: SYNAPSE_VAULT_PUSH_EVERY takes a whole number of at most 9 digits\n',
    }))
    await expect(saveSetting(refuse, 'SYNAPSE_VAULT_PUSH_EVERY', 'many')).rejects.toThrow(
      /takes a whole number/,
    )
  })
})

describe('helpers', () => {
  it('splits and joins a list setting', () => {
    expect(listItems('git, other ,')).toEqual(['git', 'other'])
    expect(listItems(null)).toEqual([])
    expect(joinItems(['git', 'other'])).toBe('git,other')
  })

  it('knows a whole number as the program does', () => {
    expect(isWholeNumber('0')).toBe(true)
    expect(isWholeNumber('123456789')).toBe(true)
    for (const text of ['', '1234567890', '1.5', '-1', 'a']) expect(isWholeNumber(text)).toBe(false)
  })
})

describe('groups', () => {
  const BRAIN = [
    'SYNAPSE_BRAIN',
    'SYNAPSE_BRAIN_LOOKUP',
    'SYNAPSE_BRAIN_STOP',
    'SYNAPSE_BRAIN_IRREVERSIBLE',
    'SYNAPSE_BRAIN_SLEEP',
    'SYNAPSE_BRAIN_EVICT',
    'SYNAPSE_BRAIN_SIZE',
    'SYNAPSE_BRAIN_SHOWN',
    'SYNAPSE_BRAIN_SLEEP_TOKENS',
    'SYNAPSE_BRAIN_STAND_TURNS',
    'SYNAPSE_BRAIN_EXPERIENCE',
    'SYNAPSE_BRAIN_EXPERIENCE_SESSION',
    'SYNAPSE_BRAIN_EXPERIENCE_SIZE',
    'SYNAPSE_BRAIN_EXPERIENCE_DAYS',
    'SYNAPSE_BRAIN_EXPERIENCE_SMALL_DAYS',
    'SYNAPSE_BRAIN_INTENTION_SIZE',
    'SYNAPSE_PERSONALITY',
    'SYNAPSE_PERSONALITY_EVICT',
  ]
  const keys = [
    'SYNAPSE_VAULT_DIR',
    'SYNAPSE_VAULT_INTEGRATIONS',
    'SYNAPSE_GRAMMARS_DIR',
    'SYNAPSE_GRAMMARS_QUERY_PATH',
    'SYNAPSE_GRAMMAR_LOCK_TRIES',
    'SYNAPSE_VAULT_PUSH_EVERY',
    'SYNAPSE_AUTHOR_POOL',
    'SYNAPSE_DOCSTRING_STALENESS_DETECTION',
    ...BRAIN,
  ]
  const settings = keys.map((key) => ({ key }) as never)

  it('put the settings of the vault on its page and the rest with the code graph', () => {
    expect(settingsOf(settings, 'vault').map((s) => s.key)).toEqual([
      'SYNAPSE_VAULT_INTEGRATIONS',
      'SYNAPSE_VAULT_PUSH_EVERY',
    ])
    expect(settingsOf(settings, 'graph').map((s) => s.key)).toEqual([
      'SYNAPSE_GRAMMARS_DIR',
      'SYNAPSE_GRAMMARS_QUERY_PATH',
      'SYNAPSE_GRAMMAR_LOCK_TRIES',
      'SYNAPSE_AUTHOR_POOL',
      'SYNAPSE_DOCSTRING_STALENESS_DETECTION',
    ])
  })

  it('put the settings of the brain on its page', () => {
    expect(settingsOf(settings, 'brain').map((s) => s.key)).toEqual(BRAIN)
  })

  it('leave the vault itself to its card, and give every setting a page', () => {
    for (const group of ['vault', 'graph', 'brain'] as const) {
      expect(settingsOf(settings, group).map((s) => s.key)).not.toContain('SYNAPSE_VAULT_DIR')
    }
    const shown = [
      ...settingsOf(settings, 'vault'),
      ...settingsOf(settings, 'graph'),
      ...settingsOf(settings, 'brain'),
    ]
    expect(shown).toHaveLength(keys.length - 1)
    expect(groupOf('A_SETTING_THAT_IS_NEW')).toBe('graph')
  })
})

describe('defaultChoice', () => {
  it('says what the default is, when there is one', () => {
    expect(defaultChoice({ default: 'light' })).toBe('default (light)')
    expect(defaultChoice({ default: null })).toBe('default')
  })
})
