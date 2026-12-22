import { useRef, type ReactNode } from 'react'
import { useCopy } from '../state/useCopy.ts'
import { CheckIcon, CopyIcon } from './icons.tsx'

// A code block of a Markdown text, with a button that copies all of it. The button is beside the
// block and not in it, so that it stays in place when a long line is scrolled sideways.
export function CodeBlock({ children }: { children?: ReactNode }) {
  const block = useRef<HTMLPreElement>(null)
  const { said, copy } = useCopy()
  const label =
    said === 'copied' ? 'Copied' : said === 'failed' ? 'Could not copy the code' : 'Copy the code'

  // Markdown ends a block with a line break that is not part of the code: pasted in a terminal, it
  // would run the command.
  function copyBlock() {
    copy((block.current?.textContent ?? '').replace(/\n$/, ''))
  }

  return (
    <div className="code-block">
      <pre ref={block}>{children}</pre>
      <button
        type="button"
        className="icon-button code-copy"
        aria-label={label}
        title={label}
        onClick={copyBlock}
      >
        {said === 'copied' ? <CheckIcon /> : <CopyIcon />}
      </button>
    </div>
  )
}
