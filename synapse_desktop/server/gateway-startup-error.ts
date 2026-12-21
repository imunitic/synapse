// What the private gateway prints when it cannot start: which step failed and why, in words safe to
// print. The gateway's own checks fail with fixed messages, which are shown; a file system error is
// shown by its code alone; anything else, and above all a JSON parse error, which quotes the text
// it read, is shown as no more than the step that failed.

// A startup failure whose message names the step and holds nothing read from a file.
export class StartupError extends Error {}

// What of an error may be printed: its fixed message, its file system code, or nothing.
export type Reveal = 'message' | 'code' | 'none'

export const GENERIC_STARTUP_FAILURE =
  'private gateway startup failed; check configuration and frontend assets'

// Runs one step of startup. An error becomes a StartupError that names the step.
export async function startupStep<T>(
  step: string,
  reveal: Reveal,
  run: () => T | Promise<T>,
): Promise<T> {
  try {
    return await run()
  } catch (error) {
    const detail = safeDetail(error, reveal)
    throw new StartupError(detail === null ? step : `${step}: ${detail}`)
  }
}

// The line the gateway prints for an error that ended startup.
export function startupMessage(error: unknown): string {
  return error instanceof StartupError
    ? `private gateway startup failed: ${error.message}`
    : GENERIC_STARTUP_FAILURE
}

function safeDetail(error: unknown, reveal: Reveal): string | null {
  if (reveal === 'none' || !(error instanceof Error)) return null
  // A file system error names a path in its message; its code says enough.
  const code = (error as { code?: unknown }).code
  if (typeof code === 'string' && /^E[A-Z]+$/.test(code)) return code
  return reveal === 'message' ? error.message : null
}
