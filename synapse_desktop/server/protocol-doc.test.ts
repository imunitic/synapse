// docs/developer/desktop-protocol.md is the written contract between the frontend and the two hosts: whatever the
// schemas carry must be in it.
import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { capabilitiesSchema, errorCodeSchema } from '../shared/protocol.ts'
import { terminalClientStreamSchema, terminalHostStreamSchema } from '../shared/terminal.ts'

const doc = readFileSync(
  new URL('../../docs/developer/desktop-protocol.md', import.meta.url),
  'utf8',
)
const typesOf = (schema: typeof terminalHostStreamSchema | typeof terminalClientStreamSchema) =>
  schema.options.map((option) => option.shape.type.value)

describe('docs/developer/desktop-protocol.md', () => {
  it('names every capability, error code and terminal stream type', () => {
    const names = [
      ...Object.keys(capabilitiesSchema.shape),
      ...errorCodeSchema.options,
      ...typesOf(terminalClientStreamSchema),
      ...typesOf(terminalHostStreamSchema),
    ]
    expect(names.filter((name) => !doc.includes(`| \`${name}\``))).toEqual([])
  })
})
