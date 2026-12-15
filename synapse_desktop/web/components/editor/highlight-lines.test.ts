import { beforeAll, describe, expect, it } from 'vitest'
import type { PatchLine } from '../../domain/unified-diff.ts'
import { diffLineTokens, highlightLines } from './highlight-lines.ts'
import type { LineColours } from './highlight-lines.ts'
import { loadLanguage } from './languages.ts'
import type { LoadedLanguage } from './languages.ts'

let parser: NonNullable<LoadedLanguage['parser']>

beforeAll(async () => {
  parser = (await loadLanguage('typescript')).parser!
})

// The coloured stretches of a line as their text and classes.
function stretches(colours: LineColours | undefined): [string, string][] | undefined {
  return colours?.tokens.map((t) => [colours.text.slice(t.from, t.to), t.classes])
}

describe('highlightLines', () => {
  it('colours lines inside a block comment that starts above them', async () => {
    const text = '/* first\nconst a = 1\nconst b = 2\n*/\nconst c = 3\n'
    const lines = await highlightLines(text, parser, new Set([2, 3]))
    expect([...lines.keys()]).toEqual([2, 3])
    expect(stretches(lines.get(2))).toEqual([['const a = 1', 'tok-comment']])
    expect(stretches(lines.get(3))).toEqual([['const b = 2', 'tok-comment']])
  })

  it('colours a line inside a template literal that starts above it', async () => {
    const text = 'const a = `first\nconst b\nlast`\n'
    const lines = await highlightLines(text, parser, new Set([2]))
    expect(stretches(lines.get(2))).toEqual([['const b', 'tok-string2']])
  })

  it('gives only wanted lines that the text has, with places within each line', async () => {
    const text = 'const a = 1\n\nlet b = "x"\nconst c = 3\nreturn\n'
    const lines = await highlightLines(text, parser, new Set([0, 1, 2, 3, 5, 6, 99]))
    expect([...lines.keys()]).toEqual([1, 2, 3, 5])
    expect(lines.get(2)).toEqual({ text: '', tokens: [] })
    expect(stretches(lines.get(3))).toContainEqual(['let', 'tok-keyword'])
    expect(stretches(lines.get(3))).toContainEqual(['"x"', 'tok-string'])
    expect(stretches(lines.get(5))).toEqual([['return', 'tok-keyword']])
    for (const { text: line, tokens } of lines.values()) {
      for (const token of tokens) {
        expect(token.from).toBeGreaterThanOrEqual(0)
        expect(token.to).toBeGreaterThan(token.from)
        expect(token.to).toBeLessThanOrEqual(line.length)
      }
    }
  })

  it('splits lines at \\n only, and leaves the \\r at the end of a line without a colour', async () => {
    const lines = await highlightLines('/* a\rb\r\nc */\r\n', parser, new Set([1, 2]))
    expect(lines.get(1)?.text).toBe('/* a\rb\r')
    expect(stretches(lines.get(1))).toEqual([['/* a\rb', 'tok-comment']])
    expect(stretches(lines.get(2))).toEqual([['c */', 'tok-comment']])
  })

  it('gives an empty map when it is stopped while it parses', async () => {
    // Long enough that the parser has to wait for the page at least once.
    const text = 'const a = 1\n'.repeat(200_000)
    let asked = 0
    const lines = await highlightLines(text, parser, new Set([1]), () => {
      asked += 1
      return true
    })
    expect(asked).toBe(1)
    expect(lines.size).toBe(0)
  })
})

describe('diffLineTokens', () => {
  const oldTokens = [{ from: 0, to: 3, classes: 'tok-keyword' }]
  const newTokens = [{ from: 0, to: 3, classes: 'tok-comment' }]
  const versions = {
    old: new Map([[4, { text: 'let a', tokens: oldTokens }]]),
    new: new Map([[7, { text: 'let a', tokens: newTokens }]]),
  }
  const removed: PatchLine = { kind: 'remove', text: 'let a', oldNumber: 4, newNumber: null }
  const added: PatchLine = { kind: 'add', text: 'let a', oldNumber: null, newNumber: 7 }
  const context: PatchLine = { kind: 'context', text: 'let a', oldNumber: 4, newNumber: 7 }

  it('takes the old version for a removed line, the new one for an added and a context line', () => {
    expect(diffLineTokens(removed, versions)).toBe(oldTokens)
    expect(diffLineTokens(added, versions)).toBe(newTokens)
    expect(diffLineTokens(context, versions)).toBe(newTokens)
  })

  it('gives null for a note, another text, a line not read and a missing version', () => {
    const note: PatchLine = { kind: 'note', text: 'let a', oldNumber: null, newNumber: null }
    expect(diffLineTokens(note, versions)).toBeNull()
    expect(diffLineTokens({ ...added, text: 'let b' }, versions)).toBeNull()
    expect(diffLineTokens({ ...added, newNumber: 8 }, versions)).toBeNull()
    expect(diffLineTokens(removed, { ...versions, old: null })).toBeNull()
    expect(diffLineTokens(added, { ...versions, new: null })).toBeNull()
  })

  it('accepts a \\r at the end of one side only', () => {
    expect(diffLineTokens({ ...added, text: 'let a\r' }, versions)).toBe(newTokens)
    const withReturn = new Map([[7, { text: 'let a\r', tokens: newTokens }]])
    expect(diffLineTokens(added, { ...versions, new: withReturn })).toBe(newTokens)
  })
})
