import { describe, expect, it } from 'vitest'
import { shapeOf } from './outcome-data.ts'

describe('shapeOf', () => {
  it('takes a string as a text, an empty one included', () => {
    expect(shapeOf('a\n- b')).toEqual({ kind: 'text', text: 'a\n- b' })
    expect(shapeOf('')).toEqual({ kind: 'text', text: '' })
    expect(shapeOf('42')).toEqual({ kind: 'text', text: '42' })
  })

  it('writes a number, a boolean and null as they are', () => {
    for (const [value, text] of [
      [42, '42'],
      [0, '0'],
      [-1.5, '-1.5'],
      [true, 'true'],
      [false, 'false'],
      [null, 'null'],
    ] as const) {
      expect(shapeOf(value)).toEqual({ kind: 'plain', text })
    }
  })

  it('takes an array as a list of its items, an empty one included', () => {
    expect(shapeOf(['a', 1, null])).toEqual({ kind: 'list', items: ['a', 1, null] })
    expect(shapeOf([])).toEqual({ kind: 'list', items: [] })
  })

  it('takes an object as rows in the order of its keys, an empty one included', () => {
    expect(shapeOf({ b: 1, a: [] })).toEqual({
      kind: 'object',
      rows: [
        ['b', 1],
        ['a', []],
      ],
    })
    expect(shapeOf({})).toEqual({ kind: 'object', rows: [] })
  })
})
