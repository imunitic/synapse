// Bounded, in-memory limiter for the private gateway login endpoint.
// Keys are what `createTrustedPeerKey` resolves: the TCP peer, or the client address a trusted
// proxy forwards (an IPv6 address by its /64); never a header from any other peer.
// Every admitted attempt counts, a successful sign-in included: the limit bounds the password
// verifier's work, which is the same whether the password is right or not. A refusal says how
// long to wait (`retryAfterMs`), which the login answer sends as Retry-After.
export interface LoginLimiterOptions {
  readonly maxAttempts: number
  readonly windowMs: number
  readonly maxPeers?: number
  readonly now?: () => number
}

// Attempts admitted per window across every address together. With two users this is far above
// real use; reaching it means attempts from many addresses, which also refuses the real users
// until the window passes (accepted risk, see pwa-013 M3).
export const MAX_AGGREGATE_ATTEMPTS = 30

export function createLoginLimiter(options: LoginLimiterOptions) {
  const { maxAttempts, windowMs } = options
  const maxPeers = options.maxPeers ?? 1024
  const now = options.now ?? Date.now
  if (
    !Number.isSafeInteger(maxAttempts) ||
    maxAttempts < 1 ||
    !Number.isSafeInteger(windowMs) ||
    windowMs < 1 ||
    !Number.isSafeInteger(maxPeers) ||
    maxPeers < 1
  ) {
    throw new Error('invalid login rate limits')
  }

  const peers = new Map<string, { start: number; count: number }>()
  // Aggregate admissions remain bounded even when peer records are evicted.
  const maxGlobalAttempts = MAX_AGGREGATE_ATTEMPTS
  const admissions: number[] = []
  return {
    allow(peer: string): boolean {
      const time = now()
      while (admissions.length > 0 && time - admissions[0]! >= windowMs) {
        admissions.shift()
      }
      if (admissions.length >= maxGlobalAttempts) return false
      let entry = peers.get(peer)
      if (entry && time - entry.start >= windowMs) {
        peers.delete(peer)
        entry = undefined
      }
      if (!entry) {
        if (peers.size >= maxPeers) {
          const oldest = peers.keys().next().value
          if (oldest !== undefined) peers.delete(oldest)
        }
        admissions.push(time)
        peers.set(peer, { start: time, count: 1 })
        return true
      }
      if (entry.count >= maxAttempts) return false
      admissions.push(time)
      entry.count += 1
      return true
    },
    // Whether the aggregate bound is what refuses now, rather than one address's own limit.
    aggregateFull(): boolean {
      const time = now()
      while (admissions.length > 0 && time - admissions[0]! >= windowMs) admissions.shift()
      return admissions.length >= maxGlobalAttempts
    },
    // The number of addresses with attempts in their window, for the log.
    trackedPeers(): number {
      return peers.size
    },
    // How long until `allow(peer)` admits again, after it refused: the later of the peer's window
    // and the oldest aggregate admission ending. At least 1 ms; 0 while it would admit.
    retryAfterMs(peer: string): number {
      const time = now()
      const entry = peers.get(peer)
      const peerWait = entry && entry.count >= maxAttempts ? entry.start + windowMs - time : 0
      const oldest = admissions[0]
      const globalWait =
        admissions.length >= maxGlobalAttempts && oldest !== undefined
          ? oldest + windowMs - time
          : 0
      const wait = Math.max(peerWait, globalWait)
      return wait > 0 ? Math.max(1, wait) : 0
    },
  }
}
