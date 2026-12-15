import { describe, expect, it } from 'vitest'
import { dragsFiles } from './file-drop.ts'

describe('dragsFiles', () => {
  it('says yes to files, so that the browser does not open them', () => {
    expect(dragsFiles(['Files'])).toBe(true)
    expect(dragsFiles(['text/uri-list', 'Files'])).toBe(true)
  })

  it('says no to dragged text and to nothing', () => {
    expect(dragsFiles(['text/plain', 'text/html'])).toBe(false)
    expect(dragsFiles([])).toBe(false)
  })
})
