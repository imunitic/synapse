// Follows the stream lines a host run publishes, from the moment it is called.

import { transport } from '../transport/index.ts'

// Calls `onLines` with every line received so far after each new one; returns the unsubscribe.
// Called before the request that starts the run is sent, so no line is missed.
export function followRun(run: string, onLines: (lines: readonly string[]) => void): () => void {
  let lines: readonly string[] = []
  return transport.watchNoteRun(run, (line) => {
    lines = [...lines, line]
    onLines(lines)
  })
}
