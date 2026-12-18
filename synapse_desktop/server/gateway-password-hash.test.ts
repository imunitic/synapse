import { spawn } from 'node:child_process'
import { fileURLToPath } from 'node:url'
import { describe, expect, it } from 'vitest'
import { hashFromPrompts } from './gateway-password-hash.ts'
import { createPasswordVerifier } from './gateway-password-verifier.ts'

const SCRIPT = fileURLToPath(new URL('./gateway-password-hash.ts', import.meta.url))

// Runs the script with `input` piped in, as from another script.
function run(input: string, args: string[] = []) {
  return new Promise<{ code: number | null; stdout: string; stderr: string }>((resolve) => {
    const child = spawn(process.execPath, [
      '--experimental-strip-types',
      '--no-warnings',
      SCRIPT,
      ...args,
    ])
    let stdout = ''
    let stderr = ''
    child.stdout.on('data', (chunk: Buffer) => (stdout += chunk.toString()))
    child.stderr.on('data', (chunk: Buffer) => (stderr += chunk.toString()))
    child.on('close', (code) => resolve({ code, stdout, stderr }))
    child.stdin.end(input)
  })
}

describe('gateway password hash', () => {
  it('hashes a password typed twice, which the gateway then accepts', async () => {
    const answers = ['a-long-new-password', 'a-long-new-password']
    const hash = await hashFromPrompts(async () => answers.shift() ?? '')
    const verify = createPasswordVerifier([
      { username: 'alice', userId: 'alice', passwordHash: hash },
    ])
    expect(await verify('alice', 'a-long-new-password')).toBe('alice')
    expect(await verify('alice', 'the-old-password')).toBeNull()
  })

  it('refuses two different entries without saying what was typed', async () => {
    const answers = ['a-long-new-password', 'a-long-new-passwort']
    await expect(hashFromPrompts(async () => answers.shift() ?? '')).rejects.toThrow(
      /^the two entries differ$/,
    )
  })

  it('refuses a password the gateway would not accept', async () => {
    await expect(hashFromPrompts(async () => 'short')).rejects.toThrow(
      /at least 12 characters and at most 1024 bytes/,
    )
  })

  it('prints only the hash for a piped password, and nothing of the password', async () => {
    const result = await run('a-long-piped-password\n')
    expect(result.code).toBe(0)
    expect(result.stdout).toMatch(/^scrypt\$32768\$8\$3\$[0-9a-f]{32}\$[0-9a-f]{64}\n$/)
    expect(result.stdout + result.stderr).not.toContain('a-long-piped-password')
  })

  it('takes no password from the command line', async () => {
    const result = await run('', ['a-long-argument-password'])
    expect(result.code).toBe(1)
    expect(result.stdout).toBe('')
    expect(result.stderr).toContain('never passed on the command line')
    expect(result.stderr).not.toContain('a-long-argument-password')
  })
})
