// The colours of the lines a diff shows, by the language of the file they are from.

import { useEffect, useMemo, useState } from 'react'
import { highlightLines, type LineColours } from '../components/editor/highlight-lines.ts'
import { languageOfPath, loadLanguage } from '../components/editor/languages.ts'
import type { FileTexts, TextVersion } from '../domain/file-texts.ts'
import type { FileDiff } from '../domain/unified-diff.ts'

interface DiffColours {
  old: ReadonlyMap<number, LineColours> | null
  new: ReadonlyMap<number, LineColours> | null
}

const NONE: DiffColours = { old: null, new: null }

// The line numbers the diff shows of each version: removed lines are of the old one, added and
// unchanged ones of the new one.
function shownNumbers(diff: FileDiff | null): { old: number[]; new: number[] } {
  const numbers: { old: number[]; new: number[] } = { old: [], new: [] }
  for (const line of diff?.hunks.flatMap((hunk) => hunk.lines) ?? []) {
    if (line.kind === 'note') continue
    const [side, number] =
      line.kind === 'remove' ? [numbers.old, line.oldNumber] : [numbers.new, line.newNumber]
    if (number !== null) side.push(number)
  }
  return numbers
}

// Null for a version that is missing, has no parser or whose language could not be loaded.
async function coloursOf(
  version: TextVersion | null,
  numbers: readonly number[],
  stopped: () => boolean,
): Promise<ReadonlyMap<number, LineColours> | null> {
  if (version === null || numbers.length === 0) return null
  try {
    const { parser } = await loadLanguage(languageOfPath(version.path))
    if (parser === null || stopped()) return null
    return await highlightLines(version.text, parser, new Set(numbers), stopped)
  } catch {
    return null
  }
}

// The colours stay as they are until those of a newer text or diff are there.
export function useDiffColours(texts: FileTexts | null, diff: FileDiff | null): DiffColours {
  const [colours, setColours] = useState<DiffColours>(NONE)
  // As text, because the Changes tab makes the diff anew each time it reads the changes, which is
  // no reason to colour the same lines again.
  const shown = useMemo(() => JSON.stringify(shownNumbers(diff)), [diff])

  useEffect(() => {
    if (texts === null) return
    let live = true
    const stopped = () => !live
    const numbers = JSON.parse(shown) as ReturnType<typeof shownNumbers>
    void Promise.all([
      coloursOf(texts.old, numbers.old, stopped),
      coloursOf(texts.new, numbers.new, stopped),
    ]).then(([old, fresh]) => {
      if (live) setColours({ old, new: fresh })
    })
    return () => {
      live = false
    }
  }, [texts, shown])

  return texts === null ? NONE : colours
}
