import { spawn } from 'node:child_process'
import { describe, expect, it } from 'vitest'
import { sendInput } from './stdin.ts'

describe('sendInput', () => {
  it('outlives a program that ends without reading its input', async () => {
    const child = spawn(process.execPath, ['-e', 'process.exit(3)'])
    const broken = new Promise((resolve) => child.stdin.on('error', resolve))
    // More than a pipe holds, so that some of it is still to be written when the program is gone.
    sendInput(child.stdin, 'x'.repeat(32 * 1024 * 1024))
    const code = await new Promise((resolve) => child.on('close', resolve))
    expect(code).toBe(3)
    expect(await broken).toBeInstanceOf(Error)
  })
})
