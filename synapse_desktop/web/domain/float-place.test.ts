import { describe, expect, it } from 'vitest'
import { floatPlace } from './float-place.ts'

const view = { width: 1000, height: 800 }
const list = { width: 300, maxHeight: 200 }

describe('floatPlace', () => {
  it('goes over the box when it fits there, also with more room under it', () => {
    expect(floatPlace({ left: 50, top: 300, bottom: 330 }, list, view)).toEqual({
      left: 50,
      bottom: 504,
      maxHeight: 200,
    })
  })

  it('goes under the box when only there it fits', () => {
    expect(floatPlace({ left: 50, top: 100, bottom: 130 }, list, view)).toEqual({
      left: 50,
      top: 134,
      maxHeight: 200,
    })
  })

  it('is no higher than the larger room when it fits nowhere', () => {
    const low = { width: 1000, height: 300 }
    expect(floatPlace({ left: 50, top: 100, bottom: 130 }, list, low)).toEqual({
      left: 50,
      top: 134,
      maxHeight: 158,
    })
  })

  it('moves left when it would leave the window', () => {
    expect(floatPlace({ left: 900, top: 100, bottom: 130 }, list, view).left).toBe(692)
  })
})
