import { describe, expect, it } from 'vitest'
import {
  GENERIC_STARTUP_FAILURE,
  StartupError,
  startupMessage,
  startupStep,
} from './gateway-startup-error.ts'

const failed = async (run: () => Promise<unknown>) => {
  try {
    await run()
  } catch (error) {
    return startupMessage(error)
  }
  throw new Error('the step did not fail')
}

describe('gateway startup errors', () => {
  it('names the step and the fixed message of the gateway own checks', async () => {
    const line = await failed(() =>
      startupStep('invalid gateway config', 'message', () => {
        throw new Error('public origin must be an exact HTTPS origin')
      }),
    )
    expect(line).toBe(
      'private gateway startup failed: invalid gateway config: public origin must be an exact HTTPS origin',
    )
  })

  it('shows a file system error by its code, without the path', async () => {
    const error = Object.assign(new Error("ENOENT: no such file, open '/secret/place.json'"), {
      code: 'ENOENT',
    })
    const line = await failed(() =>
      startupStep('cannot read the gateway config file', 'code', () => {
        throw error
      }),
    )
    expect(line).toBe('private gateway startup failed: cannot read the gateway config file: ENOENT')
  })

  it('shows nothing of a parse error, which quotes what it read', async () => {
    const line = await failed(() =>
      startupStep('the gateway config file is not valid JSON', 'none', () =>
        JSON.parse('{"backendToken": "token-that-must-not-print",'),
      ),
    )
    expect(line).toBe('private gateway startup failed: the gateway config file is not valid JSON')
    expect(line).not.toContain('token-that-must-not-print')
  })

  it('shows only the message of a step allowed none but its code', async () => {
    const line = await failed(() =>
      startupStep('cannot read the gateway config file', 'code', () => {
        throw new Error('text that is not shown')
      }),
    )
    expect(line).toBe('private gateway startup failed: cannot read the gateway config file')
  })

  it('keeps the generic line for an error that is not a startup step', () => {
    expect(startupMessage(new Error('anything'))).toBe(GENERIC_STARTUP_FAILURE)
    expect(startupMessage(new StartupError('a fixed reason'))).toBe(
      'private gateway startup failed: a fixed reason',
    )
  })

  it('returns what the step returns', async () => {
    expect(await startupStep('a step', 'none', () => 42)).toBe(42)
  })
})
