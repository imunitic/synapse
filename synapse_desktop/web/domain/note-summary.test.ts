import { describe, expect, it } from 'vitest'
import { noteSummary, schemaId, sectionTextOf } from './note-summary.ts'
import type { SchemaRoles } from './schemas.ts'

const NOW = new Date('2026-11-08T12:00:00Z')

describe('the summary of a note', () => {
  it('is its id, when it was updated and its tags', () => {
    expect(
      noteSummary(
        {
          schema: 'vault-note/v1',
          note_id: 'sb-242',
          updated: '2026-11-08T10:00:00Z',
          tags: ['synapse', 'dev-tooling'],
        },
        NOW,
      ),
    ).toEqual({
      id: 'sb-242',
      status: null,
      updated: '2 hours ago',
      tags: ['synapse', 'dev-tooling'],
    })
  })

  it('knows a task note by its task id, and has its status', () => {
    expect(
      noteSummary({ task_id: 'sb-239', note_id: 'sb-1', status: 'IN-PROGRESS' }, NOW),
    ).toMatchObject({ id: 'sb-239', status: 'IN-PROGRESS' })
  })

  it('has nothing for what is not there or not text', () => {
    expect(noteSummary(null, NOW)).toEqual({ id: null, status: null, updated: null, tags: [] })
    expect(noteSummary({ note_id: 7, updated: 'not a date', tags: 'x' }, NOW)).toEqual({
      id: null,
      status: null,
      updated: null,
      tags: [],
    })
    expect(noteSummary({ tags: ['a', 3, 'b'] }, NOW).tags).toEqual(['a', 'b'])
  })
})

describe('the id of a note with a schema', () => {
  it('is the task id of a task note, and the note id of any other', () => {
    expect(schemaId({ schema: 'vault-task-note/v1', task_id: 'sb-2', note_id: 'sb-1' })).toBe(
      'sb-2',
    )
    expect(schemaId({ schema: 'vault-design-note/v1', note_id: 'sb-1' })).toBe('sb-1')
    expect(schemaId({ schema: 'my-own-note/v1', note_id: 'sb-3' })).toBe('sb-3')
  })

  it('is none without a schema or without an id', () => {
    expect(schemaId({ note_id: 'sb-1' })).toBeNull()
    expect(schemaId({ schema: '', note_id: 'sb-1' })).toBeNull()
    expect(schemaId({ schema: 'vault-note/v1' })).toBeNull()
    expect(schemaId(null)).toBeNull()
  })
})

const ROLES: SchemaRoles = new Map([
  ['meeting-note/v1', { idField: 'meeting_id', status: { field: 'state' } }],
  ['vault-design-note/v1', { idField: 'note_id', status: { section: 'Status' } }],
  ['vault-note/v1', { idField: null, status: null }],
])

const DESIGN_BODY = `# A design

## Status

Ready

## Problem

The note_id is not the status.
`

describe('the id and status of a note, through its schema', () => {
  it('reads a custom id field and a status field', () => {
    expect(
      noteSummary(
        { schema: 'meeting-note/v1', meeting_id: 'mt-7', note_id: 'x-1', state: 'held' },
        NOW,
        ROLES,
      ),
    ).toMatchObject({ id: 'mt-7', status: 'held' })
    expect(schemaId({ schema: 'meeting-note/v1', meeting_id: 'mt-7' }, ROLES)).toBe('mt-7')
  })

  it('reads the status from the text of a status section', () => {
    const fm = { schema: 'vault-design-note/v1', note_id: 'sb-5', status: 'ignored' }
    expect(noteSummary(fm, NOW, ROLES, sectionTextOf(DESIGN_BODY))).toMatchObject({
      id: 'sb-5',
      status: 'Ready',
    })
    expect(noteSummary(fm, NOW, ROLES).status).toBeNull()
  })

  it('falls back to task_id, note_id and status without a schema, its roles or a marked part', () => {
    const task = { schema: 'vault-task-note/v1', task_id: 'sb-2', note_id: 'sb-1', status: 'TODO' }
    expect(noteSummary(task, NOW)).toMatchObject({ id: 'sb-2', status: 'TODO' })
    expect(noteSummary(task, NOW, ROLES)).toMatchObject({ id: 'sb-2', status: 'TODO' })
    expect(noteSummary({ note_id: 'sb-3', status: 'x' }, NOW, ROLES)).toMatchObject({
      id: 'sb-3',
      status: 'x',
    })
    expect(noteSummary({ schema: 'vault-note/v1', note_id: 'sb-4' }, NOW, ROLES).id).toBe('sb-4')
  })
})

describe('the text of a section', () => {
  it('is what is under its heading, up to the next one', () => {
    const read = sectionTextOf(DESIGN_BODY)
    expect(read('Status')).toBe('Ready')
    expect(read('Problem')).toBe('The note_id is not the status.')
    expect(read('Approach')).toBeNull()
  })

  it('matches a title written with underscores and skips headings in code', () => {
    const body = '## Alternatives considered\n\n```\n## Not a heading\n```\nNone.\n'
    expect(sectionTextOf(body)('Alternatives_considered')).toBe('```\n## Not a heading\n```\nNone.')
  })
})
