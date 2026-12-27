// Marking one line of a text: the one a view was opened at.

import { StateField } from '@codemirror/state'
import type { Extension, Text } from '@codemirror/state'
import { Decoration, EditorView } from '@codemirror/view'
import type { DecorationSet } from '@codemirror/view'

const mark = Decoration.line({ class: 'cm-marked-line' })

// Where a line starts. A number outside the text is held to its first or its last line.
export function lineStart(doc: Text, line: number): number {
  return doc.line(Math.min(Math.max(line, 1), doc.lines)).from
}

// The editor extension that marks `line`; null marks nothing.
export function markedLine(line: number | null): Extension {
  if (line === null) return []
  return StateField.define<DecorationSet>({
    create: (state) => Decoration.set(mark.range(lineStart(state.doc, line))),
    update: (marks, transaction) => marks.map(transaction.changes),
    provide: (field) => EditorView.decorations.from(field),
  })
}
