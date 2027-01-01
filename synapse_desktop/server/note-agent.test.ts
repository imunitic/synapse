import { describe, expect, it } from 'vitest'
import {
  createdPath,
  failureOf,
  folderSentence,
  lineSplitter,
  noteCommand,
  notePrompt,
  noteSchemaFrom,
  pathsOf,
  reasonOf,
  sessionPrompt,
  vaultDirOf,
} from './note-agent.ts'

describe('the prompt for a note', () => {
  it('names the skill of the kind of note and holds the description', () => {
    const note = notePrompt('note', '  Why the cache is keyed by branch  ', 'Claude')
    expect(note).toContain('use the synapse-note skill to make a note, not a tracked task')
    expect(note).toContain('Description:\nWhy the cache is keyed by branch')
    expect(notePrompt('task', 'x', 'Claude')).toContain(
      'synapse-note skill to track this as a task',
    )
    expect(notePrompt('design', 'x', 'Claude')).toContain('synapse-design-note skill')
  })

  it('says nobody can answer, which commands work and how to write, and what to end with', () => {
    const text = notePrompt('note', 'x', 'Claude')
    expect(text).toContain('Nobody can answer questions')
    expect(text).toContain('Only these commands work in this session: synapse, ls, cat')
    expect(text).toContain('one command in each Bash call')
    expect(text).toContain('to note.md in the current folder')
    expect(text).toContain('`synapse vault-write <path> < note.md`')
    expect(text).toContain('`synapse vault-search < query.json`')
    expect(text).toContain('never as a here-document and never through cat, echo or <<<')
    expect(text).toContain('add the folder to Index.md')
    expect(text).toContain('path in the vault')
    expect(text).toContain('FAILED:')
  })

  it('never lets a session add a project, whichever harness writes the note', () => {
    for (const harness of ['Claude', 'Codex', 'Opencode'] as const) {
      const text = notePrompt('task', 'x', harness, [{ name: 'a', prefix: 'b' }])
      expect(text).toContain('Never add a project')
      expect(text).toContain('so that the person can add one on the page')
    }
  })

  it('lists the projects there are for a task or design note, to match the description to', () => {
    const projects = [
      { name: 'synapse', prefix: 'sb' },
      { name: 'eon', prefix: 'ecs' },
    ]
    const task = notePrompt('task', 'x', 'Claude', projects)
    expect(task).toContain('as name=prefix: synapse=sb, eon=ecs')
    expect(task).toContain('is in tasks/NAME/ and has the project PREFIX')
    expect(task).toContain('matching loosely')
    expect(notePrompt('design', 'x', 'Codex', projects)).toContain('designs/NAME/')
    expect(notePrompt('task', 'x', 'Claude', [])).toContain('There are none.')
  })

  it('names the project that was chosen, with its folder and prefix, and asks for no other', () => {
    const chosen = { name: 'synapse', prefix: 'sb' }
    const text = notePrompt(
      'design',
      'x',
      'Claude',
      [chosen, { name: 'eon', prefix: 'ecs' }],
      chosen,
    )
    expect(text).toContain('The project of this note is synapse, with the prefix sb')
    expect(text).toContain('in designs/synapse/ and its project is sb')
    expect(text).not.toContain('eon=ecs')
    expect(text).not.toContain('Never add a project')
  })

  it('writes a note of a schema from its starting note, and one without a schema is unchanged', () => {
    const schema = {
      id: 'meeting-note/v1',
      skeleton: '---\nschema: meeting-note/v1\ntitle: ""\n---\n\n# Title\n\n## Attendees\n',
    }
    for (const harness of ['Claude', 'Codex', 'Opencode'] as const) {
      const text = notePrompt('note', 'Weekly sync', harness, [], undefined, schema)
      expect(text).toContain('Write a note that declares the schema meeting-note/v1.')
      expect(text).toContain(
        `The starting note of meeting-note/v1:\n\n${schema.skeleton.trimEnd()}`,
      )
      expect(text).toContain('`synapse vault-write`, which checks it against the schema')
      expect(text).not.toContain('synapse-note skill to make a note, not a tracked task')
      expect(text.endsWith('Description:\nWeekly sync')).toBe(true)
      expect(notePrompt('note', 'x', harness, [], undefined, undefined)).toBe(
        notePrompt('note', 'x', harness),
      )
    }
  })

  it('takes the starting note of a schema from schema show, and refuses one that has none', () => {
    const shown = JSON.stringify({
      id: 'a/v1',
      skeleton: '---\nschema: a/v1\n---\n',
      problem: null,
    })
    expect(noteSchemaFrom('a/v1', { code: 0, stdout: shown, stderr: '' })).toEqual({
      id: 'a/v1',
      skeleton: '---\nschema: a/v1\n---\n',
    })
    const broken = JSON.stringify({ id: 'a/v1', skeleton: null, problem: 'line 3: bad' })
    expect(() => noteSchemaFrom('a/v1', { code: 1, stdout: broken, stderr: '' })).toThrow(
      'No note of a/v1 can be written: line 3: bad',
    )
    expect(() =>
      noteSchemaFrom('b/v1', { code: 1, stdout: '', stderr: 'no schema b/v1\n' }),
    ).toThrow('No note of b/v1 can be written: no schema b/v1')
  })

  it('says nothing of projects to a plain note', () => {
    const text = notePrompt('note', 'x', 'Claude', [{ name: 'synapse', prefix: 'sb' }])
    expect(text).not.toContain('project')
  })

  it('asks every harness for the note skill of the kind of note by name', () => {
    for (const harness of ['Claude', 'Codex', 'Opencode'] as const) {
      expect(notePrompt('task', 'x', harness)).toContain(
        'use the synapse-note skill to track this as a task',
      )
      expect(notePrompt('design', 'x', harness)).toContain('use the synapse-design-note skill')
      expect(notePrompt('note', 'x', harness)).toContain(
        'use the synapse-note skill to make a note, not a tracked task',
      )
      expect(notePrompt('task', 'x', harness)).not.toContain('Read the file of')
    }
  })

  it('names the commands that work to the harnesses that hold a session to them, and not to Codex', () => {
    expect(notePrompt('note', 'x', 'Opencode')).toContain('Only these commands work')
    const codex = notePrompt('note', 'x', 'Codex')
    expect(codex).not.toContain('Only these commands work')
    expect(codex).toContain('on standard input as a here-document')
  })

  it('has Claude Code write a new note to a file, since a command with the whole note is refused, and the others give it on standard input', () => {
    expect(notePrompt('note', 'x', 'Claude')).not.toContain(
      "Give a note's text to `synapse vault-write <path>`",
    )
    for (const harness of ['Opencode', 'Codex'] as const) {
      const text = notePrompt('note', 'x', harness)
      expect(text).toContain("Give a note's text to `synapse vault-write <path>`")
      expect(text).not.toContain('note.md')
    }
  })

  it('says nothing of vault-edit, since a new note has no text to change yet', () => {
    for (const harness of ['Claude', 'Opencode', 'Codex'] as const) {
      expect(notePrompt('note', 'x', harness)).not.toContain('vault-edit')
    }
  })
})

describe('the prompt a session is given', () => {
  it('says where its folder is first, and ends with the prompt, so the description stays last', () => {
    const prompt = notePrompt('note', 'Why the cache is keyed by branch', 'Claude')
    const given = sessionPrompt(prompt, '/tmp/synapse-note-abc')
    expect(given.startsWith(folderSentence('/tmp/synapse-note-abc'))).toBe(true)
    expect(given.endsWith('Description:\nWhy the cache is keyed by branch')).toBe(true)
    expect(given).toContain('/tmp/synapse-note-abc')
  })
})

describe('the vault named by the settings', () => {
  it('is the value of SYNAPSE_VAULT_DIR, and nothing when there is none or the text is not JSON', () => {
    const listing = JSON.stringify({
      settings: [
        { key: 'OTHER', value: 'x' },
        { key: 'SYNAPSE_VAULT_DIR', value: '/the/vault' },
      ],
    })
    expect(vaultDirOf(listing)).toBe('/the/vault')
    expect(
      vaultDirOf(JSON.stringify({ settings: [{ key: 'SYNAPSE_VAULT_DIR', value: '' }] })),
    ).toBeNull()
    expect(vaultDirOf(JSON.stringify({ settings: [] }))).toBeNull()
    expect(vaultDirOf('not json')).toBeNull()
  })
})

describe('what the session left', () => {
  const before = new Set(['Index.md', 'research/Old.md'])

  it('is the note the agent named when it is a new one', () => {
    const after = [...before, 'research/Cache keys.md', 'inbox/Other.md']
    expect(createdPath('done\nresearch/Cache keys.md\n', before, after)).toBe(
      'research/Cache keys.md',
    )
    expect(createdPath('done\n`research/Cache keys.md`', before, after)).toBe(
      'research/Cache keys.md',
    )
  })

  it('is the first new note when the agent did not name one that is new', () => {
    const after = [...before, 'inbox/Other.md']
    expect(createdPath('all done', before, after)).toBe('inbox/Other.md')
    expect(createdPath('research/Old.md', before, after)).toBe('inbox/Other.md')
  })

  it('is never a graph node, and is nothing when nothing is new', () => {
    expect(createdPath('x', before, [...before, 'synapse/a@main/Node.md'])).toBeNull()
    expect(createdPath('x', before, [...before])).toBeNull()
  })

  it('says why when the agent gave up, and only then', () => {
    expect(failureOf('thinking\nFAILED: no project prefix could be found\n')).toBe(
      'no project prefix could be found',
    )
    expect(failureOf('research/Cache keys.md')).toBeNull()
  })

  it('gives as the reason what the agent said, whatever the harness printed besides', () => {
    // Codex prints its banner, the prompt and its hooks on standard error, and the reply on
    // standard output.
    const banner =
      '\u001b[1mworkdir:\u001b[0m /w\nuser\nChange one note...\nhello\ntokens used\n8,015\n'
    expect(reasonOf('hello\n', banner)).toBe('hello')
    expect(reasonOf('thinking\nFAILED: no such note\n', banner)).toBe('no such note')
  })

  it('falls back to the end of standard error, without colours, when nothing was said', () => {
    expect(reasonOf('', '\u001b[31mError:\u001b[0m the model refused\n')).toBe(
      'Error: the model refused',
    )
    expect(reasonOf('  \n', '')).toBe('')
  })

  it('keeps only the end of a long reply', () => {
    const long = 'x'.repeat(1000) + 'THE END'
    const reason = reasonOf(long, '')
    expect(reason).toHaveLength(300)
    expect(reason.endsWith('THE END')).toBe(true)
  })

  it('reads a listing as one path to a line', () => {
    expect(pathsOf('Index.md\n\nresearch/A.md\n')).toEqual(['Index.md', 'research/A.md'])
  })
})

describe('a note session', () => {
  const plan = { command: 'x', args: [], env: {}, loaded: true, note: '' }

  it('writes when no access is named, whichever harness it is', () => {
    for (const harness of ['Claude', 'Codex', 'Opencode'] as const) {
      expect(noteCommand(harness, plan, 'p', ['/v'], 'm', undefined, false, 'write')).toEqual(
        noteCommand(harness, plan, 'p', ['/v'], 'm'),
      )
    }
  })
})

describe('the line splitter', () => {
  it('hands over whole lines, also when a chunk splits one', () => {
    const lines: string[] = []
    const splitter = lineSplitter((line) => lines.push(line))
    splitter.write('one\ntw')
    expect(lines).toEqual(['one'])
    splitter.write('o\n\n  \nthree\n')
    expect(lines).toEqual(['one', 'two', 'three'])
    splitter.end()
    expect(lines).toEqual(['one', 'two', 'three'])
  })

  it('hands over a last line with no newline on end', () => {
    const lines: string[] = []
    const splitter = lineSplitter((line) => lines.push(line))
    splitter.write('a\nlast')
    expect(lines).toEqual(['a'])
    splitter.end()
    expect(lines).toEqual(['a', 'last'])
  })
})
