// The code of a block on a documentation page, coloured by the language its fence names.

import { useEffect, useState } from 'react'
import { highlightLines, type LineColours } from './editor/highlight-lines.ts'
import { languageOfPath, loadLanguage } from './editor/languages.ts'

// The text is shown plain until its language is loaded and read, and stays plain when there is none.
export function DocsCode({ text, language }: { text: string; language: string }) {
  const [coloured, setColoured] = useState<{ text: string; lines: LineColours[] } | null>(null)

  useEffect(() => {
    let stopped = false
    const colour = async () => {
      const { parser } = await loadLanguage(languageOfPath(`code.${language}`))
      if (parser === null) return
      const wanted = new Set(text.split('\n').map((_, at) => at + 1))
      const lines = await highlightLines(text, parser, wanted, () => stopped)
      if (!stopped) setColoured({ text, lines: [...lines.values()] })
    }
    colour().catch((error: unknown) => console.error(error))
    return () => {
      stopped = true
    }
  }, [text, language])

  if (coloured?.text !== text) return <code>{text}</code>
  return (
    <code>
      {coloured.lines.map(({ text: line, tokens }, at) => {
        const parts = []
        let done = 0
        for (const { from, to, classes } of tokens) {
          parts.push(line.slice(done, from))
          parts.push(
            <span key={from} className={classes}>
              {line.slice(from, to)}
            </span>,
          )
          done = to
        }
        parts.push(line.slice(done))
        // The last line has its break only when the text does.
        const ends = at < coloured.lines.length - 1 || text.endsWith('\n')
        return (
          <span key={at}>
            {parts}
            {ends && '\n'}
          </span>
        )
      })}
    </code>
  )
}
