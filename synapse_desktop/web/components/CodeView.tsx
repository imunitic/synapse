// The text of one file over the whole window, to read, search and copy from.

import { CodeEditor } from './CodeEditor.tsx'
import { languageOfPath } from './editor/languages.ts'
import { WindowDialog } from './WindowDialog.tsx'

// One version of a file in a window over the app, read only and coloured.
export function CodeView({
  path,
  repository,
  text,
  line,
  note,
  onClose,
}: {
  path: string
  repository: { name: string; folder: string }
  text: string
  // The line that is marked and scrolled to; null starts at the top.
  line: number | null
  // What version the text is, such as "Added file".
  note?: string
  onClose: () => void
}) {
  return (
    <WindowDialog
      label={note === undefined ? path : `${note}: ${path}`}
      name={
        <>
          <span className="mono small">{path}</span>{' '}
          <span className="muted small" title={repository.folder}>
            {repository.name}
          </span>
          {note !== undefined && <span className="muted small"> {note}</span>}
        </>
      }
      onClose={onClose}
    >
      {() => (
        <div className="code-view">
          <CodeEditor
            initial={text}
            label={`Text of ${path}`}
            language={languageOfPath(path)}
            mark={line}
            readOnly
            fill
          />
        </div>
      )}
    </WindowDialog>
  )
}
