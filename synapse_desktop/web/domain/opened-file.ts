// What a new file that was opened to be read has come to, and what is said of it while there is no
// diff to show.

import type { FileDiff } from './unified-diff.ts'

// A changed file whose diff was asked for.
export type Opened =
  | { path: string; status: 'read'; diff: FileDiff }
  // The answer had no patch.
  | { path: string; status: 'gone' }
  | { path: string; status: 'failed'; message: string }

// The answer for a file that was read, or gone when there is no diff.
export function openedWith(path: string, diff: FileDiff | null): Opened {
  return diff === null ? { path, status: 'gone' } : { path, status: 'read', diff }
}

// What a changed file's row says in place of its diff.
export interface OpenedNote {
  text: string
  // Whether it is an error, after which the file can be read once more.
  failed: boolean
}

// What is said of the file at `path`, which has to be read: null when its diff is there. What came
// of another file says nothing of this one, which is then still being read.
export function openedNote(opened: Opened | null, path: string): OpenedNote | null {
  if (opened?.path !== path) return { text: 'Reading the file…', failed: false }
  switch (opened.status) {
    case 'read':
      return null
    case 'gone':
      return { text: 'This file has no changes any more.', failed: false }
    case 'failed':
      return { text: `The file could not be read: ${opened.message}`, failed: true }
  }
}
