import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { SCHEMA_PARTS } from '../web/domain/schema-reference.ts'

// The parts and their attributes as the table under `## Parts` of the documentation has them. A row
// without a part belongs to the one above it.
function documented(): { part: string; attribute: string; required: boolean }[] {
  const doc = readFileSync(
    new URL('../../docs/synapse/synapse-note-schema.md', import.meta.url),
    'utf8',
  )
  const section = doc.slice(doc.indexOf('\n## Parts\n'), doc.indexOf('\n### Fields\n'))
  const found: { part: string; attribute: string; required: boolean }[] = []
  let part = ''
  for (const line of section.split('\n')) {
    const cells = line.split('|').map((cell) => cell.trim())
    const names = [...(cells[2] ?? '').matchAll(/`(\w+)`/g)].map((match) => match[1] ?? '')
    if (cells.length < 5 || names.length === 0) continue
    part = /`(\w+)`/.exec(cells[1] ?? '')?.[1] ?? part
    const required = cells[2]?.includes('(required)') === true
    for (const attribute of names) found.push({ part, attribute, required })
  }
  return found
}

describe('the language reference of schemas', () => {
  it('has the parts and attributes of the documentation, and no others', () => {
    const names = (rows: { part: string; attribute: string }[]) =>
      rows.map((row) => `${row.part}.${row.attribute}`).sort()
    const shown = SCHEMA_PARTS.flatMap((part) =>
      part.attributes.map((a) => ({ part: part.kind, attribute: a.name })),
    )
    expect(documented().length).toBeGreaterThan(40)
    expect(names(shown)).toEqual(names(documented()))
  })

  it('says of the same attributes that they are required', () => {
    for (const { part, attribute, required } of documented()) {
      const value = SCHEMA_PARTS.find((p) => p.kind === part)?.attributes.find(
        (a) => a.name === attribute,
      )?.value
      expect(`${part}.${attribute} ${value?.endsWith(', required') === true}`).toBe(
        `${part}.${attribute} ${required}`,
      )
    }
  })
})
