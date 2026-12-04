import { describe, expect, it } from 'vitest'
import { HostError } from '../shared/dispatch.ts'
import type { AppConfig } from '../shared/transport.ts'
import type { CliBytesResult, CliRun } from './cli.ts'
import { vaultImage } from './vault-image.ts'

const config = { workDir: null, definitionPaths: [], env: {} } as unknown as AppConfig

// The first bytes of a PNG file, not text.
const PNG = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0xff])

// A program that answers every call with `result`, and keeps what it was asked.
function program(result: Partial<CliBytesResult> = {}) {
  const calls: Omit<CliRun, 'stdin'>[] = []
  const run = (request: Omit<CliRun, 'stdin'>) => {
    calls.push(request)
    return Promise.resolve({
      code: 0,
      stdout: PNG,
      stderr: '',
      tooLarge: false,
      ...result,
    })
  }
  return { calls, run }
}

const failure = async (action: Promise<unknown>): Promise<HostError> => {
  const error = await action.then(
    () => null,
    (e: unknown) => e,
  )
  expect(error).toBeInstanceOf(HostError)
  return error as HostError
}

describe('an image of the vault', () => {
  it('comes back with its bytes unchanged, as base64', async () => {
    const { run } = program()
    expect(await vaultImage('assets/a.png', config, run)).toEqual({
      mime: 'image/png',
      base64: PNG.toString('base64'),
    })
  })

  it('is read with vault-read and nothing else', async () => {
    const { calls, run } = program()
    await vaultImage('assets/a.png', config, run)
    expect(calls.map((c) => [c.binary, c.args])).toEqual([
      ['synapse', ['vault-read', 'assets/a.png']],
    ])
  })

  it.each(['../a.png', '/a.png', 'a\\b.png', 'a.svg'])(
    'is refused at %s before anything runs',
    async (path) => {
      const { calls, run } = program()
      expect((await failure(vaultImage(path, config, run))).code).toBe('bad_request')
      expect(calls).toEqual([])
    },
  )

  it('is too large when the output passed the limit', async () => {
    const { run } = program({ code: 1, stdout: Buffer.alloc(0), tooLarge: true })
    expect((await failure(vaultImage('assets/a.png', config, run))).code).toBe('too_large')
  })

  it('is not found when vault-read fails, with what it said', async () => {
    const { run } = program({ code: 1, stdout: Buffer.alloc(0), stderr: 'no such note\n' })
    const error = await failure(vaultImage('assets/gone.png', config, run))
    expect(error.code).toBe('not_found')
    expect(error.message).toBe('no such note')
  })
})
