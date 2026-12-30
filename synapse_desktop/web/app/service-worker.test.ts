import { describe, expect, it, vi } from 'vitest'
import { registerServiceWorker } from './service-worker.ts'

const container = (register = vi.fn(async () => ({}) as ServiceWorkerRegistration)) => ({
  register,
})

describe('registerServiceWorker', () => {
  it('registers /sw.js for the whole origin in a production browser build', () => {
    const serviceWorker = container()
    registerServiceWorker({ production: true, inDesktopApp: false, serviceWorker })
    expect(serviceWorker.register).toHaveBeenCalledWith('/sw.js', { scope: '/' })
  })

  it('does not register in development', () => {
    const serviceWorker = container()
    registerServiceWorker({ production: false, inDesktopApp: false, serviceWorker })
    expect(serviceWorker.register).not.toHaveBeenCalled()
  })

  it('does not register in the desktop app', () => {
    const serviceWorker = container()
    registerServiceWorker({ production: true, inDesktopApp: true, serviceWorker })
    expect(serviceWorker.register).not.toHaveBeenCalled()
  })

  it('does nothing without navigator.serviceWorker', () => {
    expect(() =>
      registerServiceWorker({ production: true, inDesktopApp: false, serviceWorker: undefined }),
    ).not.toThrow()
  })

  it('logs a rejected registration instead of throwing', async () => {
    const warn = vi.spyOn(console, 'warn').mockImplementation(() => {})
    const failure = new Error('blocked')
    const serviceWorker = container(vi.fn(async () => Promise.reject(failure)))
    expect(() =>
      registerServiceWorker({ production: true, inDesktopApp: false, serviceWorker }),
    ).not.toThrow()
    await vi.waitFor(() => expect(warn).toHaveBeenCalledWith(expect.any(String), failure))
    warn.mockRestore()
  })
})
