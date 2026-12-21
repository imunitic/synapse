// What the sign-in dialog says when the gateway refuses a sign-in.

// `retryAfter` is the answer's Retry-After header: whole seconds to wait, after too many attempts.
export function signInError(status: number, retryAfter: string | null = null): string {
  if (status === 429) {
    const seconds = retryAfter !== null && /^\d+$/.test(retryAfter) ? Number(retryAfter) : null
    if (seconds === null || seconds < 1) return 'Too many attempts. Please try again later.'
    return `Too many attempts. Try again in ${seconds === 1 ? '1 second' : `${seconds} seconds`}.`
  }
  if (status === 503) return 'Sign in is temporarily unavailable.'
  return 'Unable to sign in. Check your credentials.'
}
