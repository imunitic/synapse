// Colors for the definition language: comments, keywords, attribute names,
// strings, arrows, numbers and the parts of a pattern. It is only for looking at; what is wrong with a
// text is said by the program.

import { HighlightStyle, StreamLanguage, syntaxHighlighting } from '@codemirror/language'
import type { StreamParser, StringStream } from '@codemirror/language'
import { EditorView } from '@codemirror/view'
import { tags } from '@lezer/highlight'

interface State {
  // Inside a block of text between triple quotes, which may run over lines.
  triple: boolean
  // How many brackets of a list of patterns are open; 0 outside of patterns.
  patternDepth: number
  // The last token that is no blank and no comment, as far as patterns need it: an attribute that
  // takes patterns with its `=>`, or an opening bracket or a comma inside patterns.
  before: 'attribute' | 'bracket' | 'comma' | null
}

// A list of patterns begins with a `[` after one of these; after any other attribute it is JSON.
const PATTERN_ATTRIBUTE = /^(?:Fails_When|Where|When)(?=\s*=>)/
const PATTERN_OPERATOR = /^(?:eq|ne|lte|lt|gte|gt|contains|starts_with|matches|glob|not)\b/

// The colour of the next token inside a list of patterns, or undefined for one that is coloured
// as anywhere else.
function patternToken(stream: StringStream, state: State): string | null | undefined {
  const before = state.before
  state.before = null
  if (stream.eat('[')) {
    state.patternDepth += 1
    state.before = 'bracket'
    return null
  }
  if (stream.eat(']')) {
    state.patternDepth -= 1
    return null
  }
  if (stream.eat(',')) {
    state.before = 'comma'
    return null
  }
  // The end of the definition: a bracket is missing, and what follows is no pattern.
  if (stream.eat(';')) {
    state.patternDepth = 0
    return null
  }
  if (stream.match(/^:[A-Za-z_][A-Za-z0-9_]*/)) return 'variableName.special'
  if (before === 'bracket' && stream.match(PATTERN_OPERATOR)) return 'operator'
  if (before === 'comma' && stream.match(/^(?!(?:True|False)\b)[A-Za-z][A-Za-z0-9_]*(?=\s*,)/)) {
    return 'propertyName'
  }
  return undefined
}

const parser: StreamParser<State> = {
  startState: () => ({ triple: false, patternDepth: 0, before: null }),
  token(stream, state) {
    if (state.triple) {
      if (stream.skipTo('"""')) {
        stream.match('"""')
        state.triple = false
      } else {
        stream.skipToEnd()
      }
      return 'string'
    }
    if (stream.eatSpace()) return null
    if (stream.match('--')) {
      stream.skipToEnd()
      return 'comment'
    }
    if (state.patternDepth > 0) {
      const colour = patternToken(stream, state)
      if (colour !== undefined) return colour
    } else if (state.before === 'attribute') {
      if (stream.match('=>')) return 'operator'
      state.before = null
      if (stream.eat('[')) {
        state.patternDepth = 1
        state.before = 'bracket'
        return null
      }
    }
    if (stream.match('"""')) {
      if (stream.skipTo('"""')) stream.match('"""')
      else {
        state.triple = true
        stream.skipToEnd()
      }
      return 'string'
    }
    if (stream.match(/^"(?:[^"\\]|\\.)*"/)) return 'string'
    if (stream.match(/^(?:Pipeline|System|Agent|Prompt|View|Report|Schema|Override|End)\b/)) {
      return 'keyword'
    }
    // The word that opens a part of a schema, such as `Section Status;`. It is not reserved, so it is
    // a keyword only first on its line and before the part's name.
    if (
      stream.string.slice(0, stream.pos).trim() === '' &&
      stream.match(/^(?:Field|Heading|Preamble|Lead|Checklist|Section|Check|Lint)(?=\s+[A-Za-z_])/)
    ) {
      return 'keyword'
    }
    if (stream.match(PATTERN_ATTRIBUTE)) {
      state.before = 'attribute'
      return 'propertyName'
    }
    if (stream.match(/^[A-Z][A-Za-z_]*(?=\s*=>)/)) return 'propertyName'
    if (stream.match(/^(?:->|=>)/)) return 'operator'
    if (stream.match(/^\d+/)) return 'number'
    if (stream.match(/^[A-Za-z_][A-Za-z0-9_]*/)) return 'variableName'
    stream.next()
    return null
  },
}

export const synapseLanguage = StreamLanguage.define(parser)

export const synapseHighlight = syntaxHighlighting(
  HighlightStyle.define([
    { tag: tags.comment, color: 'var(--faint)', fontStyle: 'italic' },
    { tag: tags.keyword, color: 'var(--accent-text)', fontWeight: '600' },
    { tag: tags.string, color: 'var(--good)' },
    { tag: tags.propertyName, color: 'var(--info)' },
    { tag: tags.operator, color: 'var(--muted)' },
    { tag: tags.special(tags.variableName), color: 'var(--accent-text)' },
    { tag: tags.number, color: 'var(--caution)' },
  ]),
)

// An editor that takes changes keeps its height within fixed limits.
export const editingHeight = EditorView.theme({
  '.cm-scroller': { minHeight: '220px', maxHeight: '460px' },
})

// A read-only editor is as tall as its text, up to most of the window, so that the bar that
// scrolls a wide line stays in reach.
export const readingHeight = EditorView.theme({
  '.cm-scroller': { maxHeight: '70vh' },
})

// A read-only editor that takes all of the dialog it is in, and scrolls inside.
export const fillingHeight = EditorView.theme({
  '&': { height: '100%', border: 'none', borderRadius: '0' },
  '&.cm-focused': { outline: 'none' },
  '.cm-scroller': { overflow: 'auto' },
})

export const editorTheme = EditorView.theme(
  {
    '&': {
      color: 'var(--text)',
      backgroundColor: 'var(--code-bg)',
      fontSize: '0.8125rem',
      border: '1px solid var(--border-strong)',
      borderRadius: '8px',
    },
    '&.cm-focused': { outline: '2px solid var(--accent-text)', outlineOffset: '2px' },
    '.cm-content': { fontFamily: 'var(--mono)', caretColor: 'var(--caret)', padding: '8px 0' },
    '.cm-cursor': { borderLeftColor: 'var(--caret)' },
    '.cm-scroller': { overflow: 'auto' },
    '.cm-gutters': { backgroundColor: 'var(--code-bg)', color: 'var(--faint)', border: 'none' },
    '.cm-activeLine': { backgroundColor: 'var(--active-line)' },
    '.cm-activeLineGutter': { backgroundColor: 'var(--active-line)' },
    '.cm-marked-line': {
      backgroundColor: 'color-mix(in srgb, var(--accent) 22%, transparent)',
    },
    '.cm-selectionBackground, &.cm-focused .cm-selectionBackground': {
      backgroundColor: 'var(--selection)',
    },
    '.cm-panels': {
      backgroundColor: 'var(--card)',
      color: 'var(--text)',
      borderBottom: '1px solid var(--border)',
    },
    '.cm-panels input, .cm-panels button': {
      backgroundColor: 'var(--card)',
      backgroundImage: 'none',
      color: 'var(--text)',
      border: '1px solid var(--border-strong)',
    },
    '.cm-tooltip': {
      backgroundColor: 'var(--card)',
      color: 'var(--text)',
      border: '1px solid var(--border-strong)',
      borderRadius: '6px',
    },
  },
  { dark: true },
)
