// Signing in at the private gateway, as the app sees it: whether this page runs in a gateway login,
// and signing out of it. Plain functions over what they touch, so that they are tested without a
// browser; `SignOut.tsx` gives them their real surroundings.

export interface GatewayLogin {
  readonly userId: string | null
}

type Fetch = (input: string, init?: RequestInit) => Promise<Response>

// The gateway did not answer (a network error, or a 5xx while it restarts): ask again later.
export const LOGIN_UNAVAILABLE = 'unavailable'

// The gateway login this page runs in; null when there is none: always in the desktop app, which
// has no gateway and is never asked, and when /auth/me answers anything but a 5xx without a login
// (not signed in, or no gateway, as in vite dev). LOGIN_UNAVAILABLE when the answer could not be
// had, which must not be taken for "no gateway".
export async function gatewayLogin(environment: {
  readonly inDesktopApp: boolean
  readonly fetch: Fetch
}): Promise<GatewayLogin | null | typeof LOGIN_UNAVAILABLE> {
  if (environment.inDesktopApp) return null
  let response: Response
  try {
    response = await environment.fetch('/auth/me', { cache: 'no-store' })
  } catch {
    return LOGIN_UNAVAILABLE
  }
  if (response.status >= 500) return LOGIN_UNAVAILABLE
  if (!response.ok) return null
  try {
    const result = (await response.json()) as { authenticated?: boolean; userId?: unknown }
    if (result.authenticated !== true) return null
    return { userId: typeof result.userId === 'string' ? result.userId : null }
  } catch {
    return null
  }
}

// How long to wait before asking again after the n-th unanswered try (from 0): 1 s doubling to 30 s.
export function loginRetryDelay(attempt: number): number {
  return Math.min(30_000, 1000 * 2 ** Math.max(0, attempt))
}

// Everything this browser kept for the person who used it: recent notes, terminal names, run
// folders and the layout in localStorage, and this tab's state in sessionStorage. Cleared whenever
// the account may change (sign-out, the login page, another account in the sign-in dialog), so
// that the next person sees nothing of the last one.
export function clearStoredState(scope: {
  readonly localStorage?: Pick<Storage, 'clear'>
  readonly sessionStorage?: Pick<Storage, 'clear'>
}): void {
  scope.sessionStorage?.clear()
  scope.localStorage?.clear()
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
