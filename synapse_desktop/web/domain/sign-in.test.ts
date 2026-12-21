import { describe, expect, it } from 'vitest'
import { signInError } from './sign-in.ts'

describe('signInError', () => {
  it('says how long to wait after too many attempts', () => {
    expect(signInError(429, '42')).toBe('Too many attempts. Try again in 42 seconds.')
    expect(signInError(429, '1')).toBe('Too many attempts. Try again in 1 second.')
  })

  it('falls back to later when the wait is missing or not whole seconds', () => {
    for (const header of [null, '', 'soon', '0', '-3', '1.5']) {
      expect(signInError(429, header)).toBe('Too many attempts. Please try again later.')
    }
  })

  it('tells an unavailable gateway from wrong credentials', () => {
    expect(signInError(503)).toBe('Sign in is temporarily unavailable.')
    expect(signInError(401)).toBe('Unable to sign in. Check your credentials.')
  })
})
