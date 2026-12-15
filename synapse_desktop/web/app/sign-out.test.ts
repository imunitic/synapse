import { describe, expect, it, vi } from 'vitest'
import { gatewayLogin, SIGN_OUT_QUESTION, signOut } from './sign-out.ts'

const json = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } })

describe('gatewayLogin', () => {
  it('is never asked for in the desktop app', async () => {
    const fetch = vi.fn()
    expect(await gatewayLogin({ inDesktopApp: true, fetch })).toBeNull()
    expect(fetch).not.toHaveBeenCalled()
  })

  it('is the signed-in user at the gateway', async () => {
    const fetch = vi.fn(async () => json(200, { authenticated: true, userId: 'alice' }))
    expect(await gatewayLogin({ inDesktopApp: false, fetch })).toEqual({ userId: 'alice' })
    expect(fetch).toHaveBeenCalledWith('/auth/me', { cache: 'no-store' })
  })

  it('is null when signed out, unanswered or unreachable', async () => {
    const answers = [
      async () => json(401, { authenticated: false }),
      async () => json(200, { authenticated: false }),
      async () => new Response('<html>', { status: 200 }),
      async () => {
        throw new TypeError('offline')
      },
    ]
    for (const answer of answers) {
      expect(await gatewayLogin({ inDesktopApp: false, fetch: vi.fn(answer) })).toBeNull()
    }
  })
})

describe('signOut', () => {
  function environment(answer: () => Promise<Response>, confirmed = true) {
    return {
      confirm: vi.fn(() => confirmed),
      fetch: vi.fn(answer),
      clearStorage: vi.fn(),
      openLoginPage: vi.fn(),
    }
  }

  it('does nothing when the question is declined', async () => {
    const env = environment(async () => json(200, {}), false)
    expect(await signOut(env)).toBe('declined')
    expect(env.confirm).toHaveBeenCalledWith(SIGN_OUT_QUESTION)
    expect(env.fetch).not.toHaveBeenCalled()
    expect(env.clearStorage).not.toHaveBeenCalled()
    expect(env.openLoginPage).not.toHaveBeenCalled()
  })

  it('ends the login, then clears the tab and opens the login page', async () => {
    const order: string[] = []
    const env = environment(async () => {
      order.push('logout')
      return json(200, { authenticated: false })
    })
    env.clearStorage.mockImplementation(() => order.push('clear'))
    env.openLoginPage.mockImplementation(() => order.push('login page'))
    expect(await signOut(env)).toBe('signed-out')
    expect(env.fetch).toHaveBeenCalledWith('/auth/logout', { method: 'POST', cache: 'no-store' })
    expect(order).toEqual(['logout', 'clear', 'login page'])
  })

  it('keeps everything when the gateway refuses or cannot be reached', async () => {
    for (const answer of [
      async () => json(503, { error: 'service_unavailable' }),
      async () => {
        throw new TypeError('offline')
      },
    ]) {
      const env = environment(answer)
      expect(await signOut(env)).toBe('failed')
      expect(env.clearStorage).not.toHaveBeenCalled()
      expect(env.openLoginPage).not.toHaveBeenCalled()
    }
  })
})
