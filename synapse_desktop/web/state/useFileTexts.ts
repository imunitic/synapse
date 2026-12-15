// Both versions of the file whose diff is shown, as text, for the views that show whole files.

import { useEffect, useRef, useState } from 'react'
import type { ChangedFile } from '../domain/changes.ts'
import { readFileTexts, type FileTexts, type TextFiles } from '../domain/file-texts.ts'
import type { FileDiff } from '../domain/unified-diff.ts'

// Null while they are read for the first time, and for a file that has none to show. They are read
// again only when `key` changes, and what was read stays until the new answer is there.
export function useFileTexts(
  files: TextFiles | null,
  file: ChangedFile,
  diff: FileDiff | null,
  key: string,
): FileTexts | null {
  const [texts, setTexts] = useState<FileTexts | null>(null)
  // The Changes tab makes these anew each time it reads the changes, which is no reason to read the
  // file again.
  const latest = useRef({ files, file })
  latest.current = { files, file }
  const readable =
    files !== null && !file.binary && diff !== null && !diff.notKept && diff.hunks.length > 0

  useEffect(() => {
    const { files, file } = latest.current
    if (!readable || files === null) return
    let live = true
    readFileTexts(files.read, file).then(
      (read) => {
        if (live) setTexts(read)
      },
      () => {
        if (live) setTexts(null)
      },
    )
    return () => {
      live = false
    }
  }, [readable, key])

  return readable ? texts : null
}
