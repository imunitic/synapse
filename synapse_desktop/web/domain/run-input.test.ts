import { describe, expect, it } from 'vitest'
import type { SessionFolders } from '../state/session-folders.ts'
import type { TerminalSession } from '../state/state.ts'
import {
  folderPrefill,
  harnessesInFolder,
  interactiveProblem,
  previewInput,
  readFolder,
  runInput,
  sameFolder,
  writeFolder,
} from './run-input.ts'

describe('the input of a run', () => {
  it('is the sentence, as a string, in text mode, and none when the box is empty', () => {
    expect(runInput('text', '  add a --verbose flag ', '{}')).toEqual({
      ok: true,
      value: 'add a --verbose flag',
    })
    expect(runInput('text', '   ', '{}')).toEqual({ ok: true, value: undefined })
  })

  it('is the parsed value in JSON mode, whatever it is, and says when it is not JSON', () => {
    expect(runInput('json', 'ignored', '{"task": "x"}')).toEqual({ ok: true, value: { task: 'x' } })
    expect(runInput('json', '', '[1, 2]')).toEqual({ ok: true, value: [1, 2] })
    const bad = runInput('json', '', '{')
    expect(bad.ok).toBe(false)
    expect(bad.ok ? '' : bad.error).toMatch(/not valid JSON/)
  })

  it('is previewed as JSON text, and not at all while there is nothing to show', () => {
    expect(previewInput(runInput('text', 'fix it', '{}'))).toBe('"fix it"')
    expect(previewInput(runInput('text', '', '{}'))).toBeUndefined()
    expect(previewInput(runInput('json', '', '{"a":1}'))).toBe('{"a":1}')
    expect(previewInput(runInput('json', '', '{'))).toBeUndefined()
  })
})

describe('whether a pipeline can be run interactively', () => {
  it('can when the check passes, warnings or not', () => {
    expect(interactiveProblem({ code: 0, stdout: '', stderr: 'warning: something' })).toBeNull()
  })

  it('gives the lines the check complained of, and not its warnings', () => {
    expect(
      interactiveProblem({
        code: 1,
        stdout: '',
        stderr:
          'warning: a.synapse:1:1: odd\nstep Review runs on Opencode, which cannot run a step interactively\n',
      }),
    ).toBe('step Review runs on Opencode, which cannot run a step interactively')
    expect(interactiveProblem({ code: 1, stdout: '', stderr: '' })).toBe(
      'This pipeline cannot be run interactively.',
    )
  })
})

describe('the folder of an interactive run', () => {
  function storage() {
    const held = new Map<string, string>()
    return {
      getItem: (key: string) => held.get(key) ?? null,
      setItem: (key: string, value: string) => void held.set(key, value),
      removeItem: (key: string) => void held.delete(key),
    }
  }

  it('is the one kept for the pipeline, else the default folder of the terminals', () => {
    const s = storage()
    expect(readFolder(s, 'A', '/home/me')).toBe('/home/me')
    writeFolder(s, 'A', ' /work/repo ')
    expect(readFolder(s, 'A', '/home/me')).toBe('/work/repo')
    expect(readFolder(s, 'B', '/home/me')).toBe('/home/me')
    writeFolder(s, 'A', '   ')
    expect(readFolder(s, 'A', '/home/me')).toBe('/home/me')
  })
})

describe('the folder of the harness on screen', () => {
  const terminals: TerminalSession[] = [
    { id: 'c1', kind: 'Claude', title: 'Claude Code 1', cwd: '/work/x' },
    { id: 's1', kind: 'Shell', title: 'Shell 1', cwd: '/home' },
    { id: 's2', kind: 'Shell', title: 'Shell 2', cwd: '/work/x' },
    { id: 'c2', kind: 'Claude', title: 'Claude Code 2', cwd: '/work/x', ended: true },
    { id: 'p1', kind: 'Pipeline', title: 'Run 1', cwd: '/work/x' },
  ]
  const recorded: Record<string, SessionFolders> = {
    s1: { folder: '/work/y', head: null, source: 'conv-1', harness: 'Codex' },
  }
  const foldersOf = (session: string) => recorded[session] ?? null
  const none = () => null
  const onTerminals = { kind: 'terminals' } as const

  it('is the folder of a harness tab, and the one recorded once its conversation is', () => {
    expect(folderPrefill(onTerminals, 'c1', terminals, none)).toEqual({
      folder: '/work/x',
      source: 'Claude Code in Claude Code 1',
    })
    const moved = () => ({ folder: '/work/z', head: null, source: 'conv-2' })
    expect(folderPrefill(onTerminals, 'c1', terminals, moved)).toEqual({
      folder: '/work/z',
      source: 'Claude Code in Claude Code 1',
    })
  })

  it('is the recorded folder of a shell whose harness was detected, and none before', () => {
    expect(folderPrefill(onTerminals, 's1', terminals, foldersOf)).toEqual({
      folder: '/work/y',
      source: 'Codex in Shell 1',
    })
    expect(folderPrefill(onTerminals, 's2', terminals, foldersOf)).toBeNull()
  })

  it('is none for an ended tab, off the Terminals page, and without a tab shown', () => {
    expect(folderPrefill(onTerminals, 'c2', terminals, none)).toBeNull()
    expect(folderPrefill({ kind: 'home' }, 'c1', terminals, none)).toBeNull()
    expect(folderPrefill(onTerminals, null, terminals, none)).toBeNull()
  })

  it('finds the running harnesses in a folder, and none in the home folder', () => {
    expect(harnessesInFolder(' /work/x/ ', terminals, foldersOf)).toEqual([
      'Claude Code in Claude Code 1',
    ])
    expect(harnessesInFolder('', terminals, foldersOf)).toEqual([])
  })

  it('takes the root as itself', () => {
    expect(sameFolder('/', '/')).toBe(true)
    expect(sameFolder('/work/x', '/work/x/')).toBe(true)
  })
})
