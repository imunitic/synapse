import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { PATTERN_NAMES, PATTERN_OPERATORS } from '../web/domain/pattern-reference.ts'

const read = (path: string) => readFileSync(new URL(`../../${path}`, import.meta.url), 'utf8')

const source = read('synapse/src/core/language/synapse-core-patterns.ads')
const page = read('docs/synapse/synapse-schema-rules.md')

// The rows of the table under a heading of the page, each as its cells.
function documented(heading: string): string[][] {
  const start = page.indexOf(`\n### ${heading}\n`)
  expect(start).toBeGreaterThan(-1)
  const section = page.slice(start, page.indexOf('\n##', start + 1))
  return section
    .split('\n')
    .filter((line) => line.startsWith('|'))
    .slice(2)
    .map((line) =>
      line
        .split('|')
        .slice(1, -1)
        .map((cell) => cell.trim().replace(/^`(\w+)`$/, '$1')),
    )
}

const names = PATTERN_NAMES.map(({ of, name }) => `${of} ${name}`)
const operators = PATTERN_OPERATORS.map(({ name }) => name)

describe('the reference of patterns', () => {
  it('has the names of the language, and says which of them stand for a list', () => {
    const rows = [...source.matchAll(/\(A_(\w+), \+"(\w+)", \w+, Many => (True|False)\)/g)]
    expect(rows.length).toBeGreaterThan(20)
    expect(names).toEqual(rows.map((row) => `${row[1]?.toLowerCase()} ${row[2]}`))
    expect(PATTERN_NAMES.map(({ gives }) => gives.startsWith('each '))).toEqual(
      rows.map((row) => row[3] === 'True'),
    )
  })

  it('has the operators of the language', () => {
    const table = source.slice(source.indexOf('Operators : constant'))
    const rows = [...table.matchAll(/\(\w+, \+"(\w+)"\)/g)]
    expect(rows.length).toBeGreaterThan(10)
    expect(operators).toEqual(rows.map((row) => row[1]))
  })

  it('agrees with the two tables of the documentation', () => {
    expect(names).toEqual(documented('Names').map(([of, name]) => `${of} ${name}`))
    expect(operators).toEqual(documented('Operators').map(([name]) => name))
  })
})
