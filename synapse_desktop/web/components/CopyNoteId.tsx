import { useEffect, useState } from 'react'
import { CheckIcon, CopyIcon } from './icons.tsx'

// How long the button says what came of a click.
const SAID_MS = 1500

// Puts the id of a note on the clipboard, to be pasted in a prompt, a commit or a chat. A click is
// answered by the button itself: a check mark, or a title that says it did not work.
export function CopyNoteId({ id }: { id: string }) {
  const [said, setSaid] = useState<'copied' | 'failed' | null>(null)
  useEffect(() => {
    if (said === null) return
    const timer = setTimeout(() => setSaid(null), SAID_MS)
    return () => clearTimeout(timer)
  }, [said])
  // Another note shown in the same tab has an id of its own.
  useEffect(() => setSaid(null), [id])

  function copy() {
    navigator.clipboard
      .writeText(id)
      .then(() => setSaid('copied'))
      .catch(() => setSaid('failed'))
  }

  const label =
    said === 'copied' ? `Copied ${id}` : said === 'failed' ? `Could not copy ${id}` : `Copy ${id}`
  return (
    <button className="icon-button" aria-label={label} title={label} onClick={copy}>
      {said === 'copied' ? <CheckIcon /> : <CopyIcon />}
    </button>
  )
}
