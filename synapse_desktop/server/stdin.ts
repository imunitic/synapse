// Giving a program the host started its standard input.

import type { Writable } from 'node:stream'

// Writes `text` to the program and ends its input. A program may end without reading it, which
// breaks the pipe: what the program did shows in how it ends, so the break is let go. Unheard, it
// would end the host.
export function sendInput(input: Writable | null | undefined, text: string): void {
  input?.on('error', () => undefined)
  input?.end(text)
}
