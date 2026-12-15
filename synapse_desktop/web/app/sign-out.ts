// Signing in at the private gateway, as the app sees it: whether this page runs in a gateway login,
// and signing out of it. Plain functions over what they touch, so that they are tested without a
// browser; `SignOut.tsx` gives them their real surroundings.

export interface GatewayLogin {
  readonly userId: string | null
}

type Fetch = (input: string, init?: RequestInit) => Promise<Response>

// The gateway login this page runs in, or null: always null in the desktop app, which has no
// gateway and is never asked; null too when the gateway says no or cannot be reached.
export async function gatewayLogin(environment: {
  readonly inDesktopApp: boolean
  readonly fetch: Fetch
}): Promise<GatewayLogin | null> {
  if (environment.inDesktopApp) return null
  try {
    const response = await environment.fetch('/auth/me', { cache: 'no-store' })
    if (!response.ok) return null
    const result = (await response.json()) as { authenticated?: boolean; userId?: unknown }
    if (result.authenticated !== true) return null
    return { userId: typeof result.userId === 'string' ? result.userId : null }
  } catch {
    return null
  }
}

export const SIGN_OUT_QUESTION = 'Sign out? Any unsent draft comments in this tab will be lost.'

export type SignOutOutcome = 'declined' | 'failed' | 'signed-out'

// Asks first; only after a yes, ends the login. What this tab kept is cleared and the login page
// opened only once the gateway has ended it, so that a failure leaves everything as it was.
export async function signOut(environment: {
  readonly confirm: (question: string) => boolean
  readonly fetch: Fetch
  readonly clearStorage: () => void
  readonly openLoginPage: () => void
}): Promise<SignOutOutcome> {
  if (!environment.confirm(SIGN_OUT_QUESTION)) return 'declined'
  try {
    const response = await environment.fetch('/auth/logout', { method: 'POST', cache: 'no-store' })
    if (!response.ok) return 'failed'
  } catch {
    return 'failed'
  }
  environment.clearStorage()
  environment.openLoginPage()
  return 'signed-out'
}
