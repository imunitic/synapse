import { EditorState } from '@codemirror/state'
import { EditorView } from '@codemirror/view'
import { describe, expect, it } from 'vitest'
import { lineStart, markedLine } from './marked-line.ts'

const text = 'one\ntwo\n\nfour'

// The numbers of the lines that are marked, when the text is opened at a line.
function marked(line: number | null): number[] {
  const state = EditorState.create({ doc: text, extensions: markedLine(line) })
  const lines: number[] = []
  for (const set of state.facet(EditorView.decorations)) {
    if (typeof set === 'function') continue
    set.between(0, state.doc.length, (from, _to, decoration) => {
      expect(decoration.spec).toEqual({ class: 'cm-marked-line' })
      expect(from).toBe(state.doc.lineAt(from).from)
      lines.push(state.doc.lineAt(from).number)
    })
  }
  return lines
}

describe('markedLine', () => {
  it('marks the given line, an empty one too', () => {
    expect(marked(2)).toEqual([2])
    expect(marked(3)).toEqual([3])
  })

  it('marks nothing for null', () => {
    expect(marked(null)).toEqual([])
  })

  it('holds a number outside the text to its first and last line', () => {
    expect(marked(0)).toEqual([1])
    expect(marked(99)).toEqual([4])
  })
})

describe('lineStart', () => {
  it('gives where a line starts, held to the lines of the text', () => {
    const { doc } = EditorState.create({ doc: text })
    expect([0, 1, 2, 3, 4, 5].map((line) => lineStart(doc, line))).toEqual([0, 0, 4, 8, 9, 9])
  })
})
