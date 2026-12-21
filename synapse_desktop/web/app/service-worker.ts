// The service worker is registered only in a production build in a browser. The desktop app loads
// the same production build, so a production build alone does not decide it.

export interface ServiceWorkerEnvironment {
  readonly production: boolean
  readonly inDesktopApp: boolean
  readonly serviceWorker: Pick<ServiceWorkerContainer, 'register'> | undefined
}

// Registers `/sw.js` for the whole origin. A failed registration is logged, never thrown.
export function registerServiceWorker(environment: ServiceWorkerEnvironment): void {
  const { production, inDesktopApp, serviceWorker } = environment
  if (!production || inDesktopApp || serviceWorker === undefined) return
  serviceWorker.register('/sw.js', { scope: '/' }).catch((error: unknown) => {
    console.warn('The service worker could not be registered', error)
  })
}
