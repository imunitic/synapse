// Ada and the project files of GNAT, which no CodeMirror package knows: comments, reserved words,
// strings, characters, numbers and attributes. It is only for looking at.

import type { StreamParser } from '@codemirror/language'

const reserved = new Set(
  (
    'abort abs abstract accept access aliased all and array at begin body case constant declare ' +
    'delay delta digits do else elsif end entry exception exit for function generic goto if in ' +
    'interface is limited loop mod new not null of or others out overriding package parallel ' +
    'pragma private procedure protected raise range record rem renames requeue return reverse ' +
    'select separate some subtype synchronized tagged task terminate then type until use when ' +
    'while with xor project extends'
  ).split(' '),
)

interface State {
  // Whether a name or a closing bracket came just before, so that a tick starts an attribute, as in
  // `Line'First`, and not a character, as in `'x'`.
  afterName: boolean
}

export const ada: StreamParser<State> = {
  name: 'ada',
  startState: () => ({ afterName: false }),
  token(stream, state) {
    if (stream.eatSpace()) return null
    if (stream.match('--')) {
      stream.skipToEnd()
      return 'comment'
    }
    const { afterName } = state
    state.afterName = false
    // A quote inside a string is written twice, which reads as two strings side by side.
    if (stream.match(/^"[^"]*"?/)) return 'string'
    if (afterName && stream.match(/^'\s*(?=[A-Za-z])/)) {
      stream.match(/^\w+/)
      state.afterName = true
      return 'propertyName'
    }
    if (stream.match(/^'.'/u)) return 'string'
    if (stream.match(/^\d[\d_]*(?:#[\da-f_.]+#|\.\d[\d_]*)?(?:e[+-]?\d[\d_]*)?/i)) return 'number'
    if (stream.match(/^[\p{L}][\p{L}\p{N}_]*/u)) {
      const word = stream.current().toLowerCase()
      const known = reserved.has(word)
      // `Pointer.all'Access` is an attribute of what `all` gives.
      state.afterName = !known || word === 'all'
      if (word === 'true' || word === 'false') return 'atom'
      return known ? 'keyword' : 'variableName'
    }
    state.afterName = stream.next() === ')'
    return null
  },
  languageData: { commentTokens: { line: '--' } },
}
