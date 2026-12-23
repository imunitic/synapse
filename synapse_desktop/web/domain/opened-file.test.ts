import { describe, expect, it } from 'vitest'
import { openedNote, openedWith } from './opened-file.ts'
import { parseUnifiedDiff } from './unified-diff.ts'

const PATCH = `diff --git a/new.txt b/new.txt
new file mode 100644
--- /dev/null
+++ b/new.txt
@@ -0,0 +1 @@
+hello
`

describe('openedNote', () => {
  it('says that a file is read until something came of it', () => {
    const reading = { text: 'Reading the file…', failed: false }
    expect(openedNote(null, 'new.txt')).toEqual(reading)
    expect(openedNote(openedWith('other.txt', null), 'new.txt')).toEqual(reading)
  })

  it('says nothing beside a diff', () => {
    const diff = parseUnifiedDiff(PATCH)[0]!
    expect(openedNote(openedWith('new.txt', diff), 'new.txt')).toBeNull()
  })

  it('says that a file without a patch has no changes any more', () => {
    expect(openedNote(openedWith('new.txt', null), 'new.txt')).toEqual({
      text: 'This file has no changes any more.',
      failed: false,
    })
  })

  it('says why a file could not be read', () => {
    const failed = { path: 'new.txt', status: 'failed', message: 'git took too long' } as const
    expect(openedNote(failed, 'new.txt')).toEqual({
      text: 'The file could not be read: git took too long',
      failed: true,
    })
  })
})
