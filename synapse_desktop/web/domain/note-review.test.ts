import { describe, expect, it } from 'vitest'
import {
  commentCounts,
  composeNoteReview,
  orphaned,
  quoteGone,
  type NoteComment,
} from './note-review.ts'
import type { OutlineHeading } from './outline.ts'

const OUTLINE: OutlineHeading[] = [
  { path: 'Target', title: 'Target', depth: 1 },
  { path: 'Target::Evidence', title: 'Evidence', depth: 2 },
  { path: 'Target::Fix', title: 'Fix', depth: 2 },
]

function comment(over: Partial<NoteComment>): NoteComment {
  return { id: 'c1', section: 'Target::Evidence', text: 'Say more.', ...over }
}

const RULE_START = 'To change the note, make each change with `synapse vault-edit`'

describe('orphaned', () => {
  it('names the comments whose section is not in the outline, never whole-note ones', () => {
    const comments = [
      comment({ id: 'a' }),
      comment({ id: 'b', section: 'Target::Gone' }),
      comment({ id: 'c', section: null }),
    ]
    expect(orphaned(comments, OUTLINE)).toEqual(new Set(['b']))
  })
})

describe('quoteGone', () => {
  const rendered = 'Evidence\nThe widget fails when the gadget is\nmissing.'

  it('keeps a quote the rendered text has, and names one it has not', () => {
    const comments = [
      comment({ id: 'a', quote: 'The widget fails' }),
      comment({ id: 'b', quote: 'The widget works' }),
      comment({ id: 'c' }),
    ]
    expect(quoteGone(comments, rendered)).toEqual(new Set(['b']))
  })

  it('compares without regard to whitespace', () => {
    const comments = [comment({ quote: 'gadget  is missing.' }), comment({ quote: 'Evidence The' })]
    expect(quoteGone(comments, rendered)).toEqual(new Set())
  })

  it('names none while there is no rendered text', () => {
    expect(quoteGone([comment({ quote: 'Anything.' })], null)).toEqual(new Set())
  })
})

describe('commentCounts', () => {
  it('counts the comments by section and leaves out whole-note comments', () => {
    const counts = commentCounts([
      comment({ id: 'a' }),
      comment({ id: 'b' }),
      comment({ id: 'c', section: 'Target::Fix' }),
      comment({ id: 'd', section: null }),
    ])
    expect(counts).toEqual(
      new Map([
        ['Target::Evidence', 2],
        ['Target::Fix', 1],
      ]),
    )
  })
})

describe('composeNoteReview', () => {
  it('opens with the note and sends a section comment with its path and its text indented', () => {
    const text = composeNoteReview(
      'notes/a.md',
      [comment({ text: 'Say more.\nAnd cite it.' })],
      OUTLINE,
    )
    expect(
      text.startsWith(
        "Review of the vault note notes/a.md.\nPlease address each comment, then verify the note's structure.\n\n",
      ),
    ).toBe(true)
    expect(text).toContain('1. Section: Target::Evidence\n   Say more.\n   And cite it.\n\n')
  })

  it('sends a whole-note comment as Whole note', () => {
    const text = composeNoteReview('a.md', [comment({ section: null, text: 'Shorter.' })], OUTLINE)
    expect(text).toContain('1. Whole note\n   Shorter.\n\n')
  })

  it('sends an orphaned comment as Whole note and says which section it was about', () => {
    const text = composeNoteReview(
      'a.md',
      [comment({ section: 'Target::Gone', text: 'Fix it.' })],
      OUTLINE,
    )
    expect(text).toContain(
      '1. Whole note\n   (This was about the section Target::Gone, which is no longer in the note.)\n   Fix it.\n\n',
    )
    expect(text).not.toContain('Section: Target::Gone')
  })

  it('sends the section and every line of the quote indented, then the comment', () => {
    const text = composeNoteReview(
      'a.md',
      [comment({ quote: 'First line\nsecond line', text: 'Say more.' })],
      OUTLINE,
      'First line second line',
    )
    expect(text).toContain(
      '1. Section: Target::Evidence\n   Quote:\n      First line\n      second line\n   Comment:\n   Say more.\n\n',
    )
    expect(text).not.toContain('no longer')
  })

  it('tells the agent to find the quote and change only it, once', () => {
    const text = composeNoteReview(
      'a.md',
      [comment({ id: 'a', quote: 'One' }), comment({ id: 'b', quote: 'Two' })],
      OUTLINE,
    )
    expect(text.split('find the place in the markdown yourself')).toHaveLength(2)
    expect(text).toContain('Change the quoted text, and nothing else that the comment does not ask')
  })

  it('leaves comments without a quote as they are', () => {
    const comments = [comment({ id: 'a' }), comment({ id: 'b', section: null })]
    const text = composeNoteReview('a.md', comments, OUTLINE, 'Some text.')
    expect(text).toBe(composeNoteReview('a.md', comments, OUTLINE))
    expect(text).not.toMatch(/quote/i)
    expect(text).toContain('2. Whole note\n   Say more.\n\n')
  })

  it('says that a quote is gone', () => {
    const text = composeNoteReview('a.md', [comment({ quote: 'Old words' })], OUTLINE, 'New words')
    expect(text).toContain(
      '1. Section: Target::Evidence\n   (The quoted text is no longer in the note as it was.)\n   Quote:\n      Old words\n',
    )
  })

  it('says that the section and the quote of a quoted comment are gone', () => {
    const text = composeNoteReview(
      'a.md',
      [comment({ section: 'Target::Gone', quote: 'Old words' })],
      OUTLINE,
      'New words',
    )
    expect(text).toContain(
      '1. Quoted text\n   (This was about the section Target::Gone, which is no longer in the note.)\n   (The quoted text is no longer in the note as it was.)\n',
    )
    expect(text).not.toContain('Whole note')
  })

  it('numbers the comments in order with a blank line between them', () => {
    const text = composeNoteReview(
      'a.md',
      [
        comment({ id: 'a', text: 'One.' }),
        comment({ id: 'b', section: null, text: 'Two.' }),
        comment({ id: 'c', section: 'Target::Fix', text: 'Three.' }),
      ],
      OUTLINE,
    )
    expect(text).toContain(
      '1. Section: Target::Evidence\n   One.\n\n2. Whole note\n   Two.\n\n3. Section: Target::Fix\n   Three.\n\n',
    )
  })

  it('ends with the editing rule, once', () => {
    const text = composeNoteReview(
      'a.md',
      [comment({ id: 'a' }), comment({ id: 'b', section: null })],
      OUTLINE,
    )
    expect(text.split(RULE_START)).toHaveLength(2)
    const rule = text.slice(text.indexOf(RULE_START))
    expect(rule).toContain('`synapse vault-edit`')
    expect(rule).toContain('`synapse vault-write`')
    expect(rule).not.toContain('Do not use')
    expect(rule).toContain('`synapse vault-doc-map`')
    expect(text.endsWith('rather than by re-reading the changed region.')).toBe(true)
    expect(text.indexOf(RULE_START)).toBeGreaterThan(text.indexOf('2. Whole note'))
  })
})
