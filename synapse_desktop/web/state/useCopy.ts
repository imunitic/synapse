// Copying to the clipboard from a button.

import { useCallback, useEffect, useState } from 'react'

// How long a copy button says what came of a click.
const SAID_MS = 1500

// What a copy button says of the last click.
export type CopySaid = 'copied' | 'failed' | null

// Puts a text on the clipboard, and says for a moment whether that worked. `subject` is what the
// button copies: when it becomes another, what was said of the one before is taken back.
export function useCopy(subject?: string): { said: CopySaid; copy: (text: string) => void } {
  const [said, setSaid] = useState<CopySaid>(null)
  useEffect(() => {
    if (said === null) return
    const timer = setTimeout(() => setSaid(null), SAID_MS)
    return () => clearTimeout(timer)
  }, [said])
  useEffect(() => setSaid(null), [subject])

  const copy = useCallback((text: string) => {
    // A page that is not served securely has no clipboard, which throws rather than rejects.
    const write = async () => navigator.clipboard.writeText(text)
    write().then(
      () => setSaid('copied'),
      () => setSaid('failed'),
    )
  }, [])
  return { said, copy }
}
