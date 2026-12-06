import { describe, expect, it } from 'vitest'
import { appRootPixels, BUILT_IN_FONT, BUILT_IN_MONO, fontStack, terminalPixels } from './fonts.ts'

describe('a font stack', () => {
  it('is the built-in stack for no font and for a blank one', () => {
    expect(fontStack(null, BUILT_IN_FONT)).toBe(BUILT_IN_FONT)
    expect(fontStack('', BUILT_IN_MONO)).toBe(BUILT_IN_MONO)
    expect(fontStack('   ', BUILT_IN_MONO)).toBe(BUILT_IN_MONO)
  })

  it('puts a typed font, trimmed, in front of the built-in stack', () => {
    expect(fontStack('  Fira Code ', BUILT_IN_MONO)).toBe(`Fira Code, ${BUILT_IN_MONO}`)
  })

  it('keeps a typed list as it is in front of the built-in stack', () => {
    expect(fontStack('"Fira Code", Menlo', BUILT_IN_MONO)).toBe(
      `"Fira Code", Menlo, ${BUILT_IN_MONO}`,
    )
  })
})

describe('the sizes', () => {
  it('multiplies the size by the scale', () => {
    expect(appRootPixels(18, 100)).toBe(18)
    expect(appRootPixels(18, 150)).toBe(27)
  })

  it('gives the terminal whole pixels', () => {
    expect(terminalPixels(15, 150)).toBe(23)
    expect(terminalPixels(15, 100)).toBe(15)
  })
})
