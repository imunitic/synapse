import { useCopy } from '../state/useCopy.ts'
import { CheckIcon, CopyIcon } from './icons.tsx'

// Puts the id of a note on the clipboard, to be pasted in a prompt, a commit or a chat. A click is
// answered by the button itself: a check mark, or a title that says it did not work.
export function CopyNoteId({ id }: { id: string }) {
  const { said, copy } = useCopy(id)
  const label =
    said === 'copied' ? `Copied ${id}` : said === 'failed' ? `Could not copy ${id}` : `Copy ${id}`
  return (
    <button className="icon-button" aria-label={label} title={label} onClick={() => copy(id)}>
      {said === 'copied' ? <CheckIcon /> : <CopyIcon />}
    </button>
  )
}
