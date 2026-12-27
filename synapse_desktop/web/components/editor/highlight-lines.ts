// Colouring chosen lines of a text without an editor. The whole text is parsed, so that a line
// inside a comment or a string that starts far above it has the right colours.

import type { Language } from '@codemirror/language'
import { classHighlighter, highlightTree } from '@lezer/highlight'
import type { PatchLine } from '../../domain/unified-diff.ts'

// A coloured stretch of a line: places in the line, and the `tok-` classes of it.
export interface LineToken {
  from: number
  to: number
  classes: string
}

// A line's text and the coloured stretches in it.
export interface LineColours {
  text: string
  tokens: readonly LineToken[]
}

type Tree = ReturnType<Language['parser']['parse']>

// How long the parser works before the page gets a turn.
const SLICE_MS = 12

function withoutReturn(text: string): string {
  return text.endsWith('\r') ? text.slice(0, -1) : text
}

// The tree of a text, or null when the run was stopped.
async function parseInSlices(
  text: string,
  parser: Language['parser'],
  stopped: () => boolean,
): Promise<Tree | null> {
  const parse = parser.startParse(text)
  let sliceEnd = performance.now() + SLICE_MS
  for (;;) {
    const tree = parse.advance()
    if (tree !== null) return tree
    if (performance.now() < sliceEnd) continue
    await new Promise((resolve) => setTimeout(resolve, 0))
    if (stopped()) return null
    sliceEnd = performance.now() + SLICE_MS
  }
}

// The lines of a text as git counts them: split at `\n` only, with none after the last one.
function linesOf(text: string): string[] {
  const lines = text.split('\n')
  if (lines.at(-1) === '') lines.pop()
  return lines
}

// The colours of the wanted lines, by line number from 1. A number outside the text is skipped, and
// a run that was stopped gives an empty map. No token covers the `\r` at the end of a line.
export async function highlightLines(
  text: string,
  parser: Language['parser'],
  wanted: ReadonlySet<number>,
  stopped: () => boolean = () => false,
): Promise<ReadonlyMap<number, LineColours>> {
  const colours = new Map<number, LineColours>()
  const tree = await parseInSlices(text, parser, stopped)
  if (tree === null) return colours

  // The neighbouring wanted lines read so far, with their places in the text.
  let run: { from: number; to: number; tokens: LineToken[] }[] = []
  const colourRun = () => {
    const first = run[0]
    const last = run.at(-1)
    if (first === undefined || last === undefined) return
    let at = 0
    const put = (from: number, to: number, classes: string) => {
      // Tokens come in order, so the lines that end before this one are done.
      while (at < run.length && run[at]!.to <= from) at++
      for (let i = at; i < run.length && run[i]!.from < to; i++) {
        const line = run[i]!
        const start = Math.max(from, line.from) - line.from
        const end = Math.min(to, line.to) - line.from
        if (start < end) line.tokens.push({ from: start, to: end, classes })
      }
    }
    highlightTree(tree, classHighlighter, put, first.from, last.to)
    run = []
  }

  let from = 0
  for (const [index, line] of linesOf(text).entries()) {
    if (wanted.has(index + 1)) {
      const tokens: LineToken[] = []
      colours.set(index + 1, { text: line, tokens })
      run.push({ from, to: from + withoutReturn(line).length, tokens })
    } else {
      colourRun()
    }
    from += line.length + 1
  }
  colourRun()
  return colours
}

// The tokens of one line of a diff: the old version's for a removed line, the new version's for an
// added or an unchanged one. Null when that version has another text there, as a version read a
// moment after the diff can have, and for a note.
export function diffLineTokens(
  line: PatchLine,
  versions: {
    old: ReadonlyMap<number, LineColours> | null
    new: ReadonlyMap<number, LineColours> | null
  },
): readonly LineToken[] | null {
  if (line.kind === 'note') return null
  const [version, number] =
    line.kind === 'remove' ? [versions.old, line.oldNumber] : [versions.new, line.newNumber]
  const colours = number === null ? undefined : version?.get(number)
  if (colours === undefined) return null
  return withoutReturn(colours.text) === withoutReturn(line.text) ? colours.tokens : null
}
