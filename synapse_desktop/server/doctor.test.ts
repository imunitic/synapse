import { chmod, mkdtemp, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { delimiter, join } from 'node:path'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import type { AppConfig, CliResult } from '../shared/transport.ts'
import {
  combinedPath,
  diagnose,
  forgetLoginPath,
  harnessEnvironment,
  runEnvironment,
  parseLoginEnvironment,
  readLoginEnvironment,
  readLoginPath,
} from './doctor.ts'

let dir: string

beforeEach(async () => {
  dir = await mkdtemp(join(tmpdir(), 'synapse-desktop-doctor-'))
  forgetLoginPath()
})

afterEach(async () => {
  await rm(dir, { recursive: true, force: true })
})

const config = { workDir: null, definitionPaths: [], env: {} } as unknown as AppConfig

const document = (checks: object[], counts = { ok: 1, warn: 0, fail: 0 }) =>
  JSON.stringify({ format: 'synapse-doctor/v1', checks, counts })

const git = { key: 'git', name: 'git', status: 'ok', detail: 'git version 2', value: '' }

async function shell(body: string): Promise<string> {
  const path = join(dir, 'shell')
  await writeFile(path, `#!/bin/sh\n${body}\n`)
  await chmod(path, 0o755)
  return path
}

describe('the PATH of a login shell', () => {
  it('is what the shell prints between the marks, whatever its start-up files print', async () => {
    const path = await shell(
      `echo "welcome"; printf '%s' "__SYNAPSE_PATH__/opt/a:/opt/b__SYNAPSE_PATH__"; echo " bye"`,
    )
    expect(await readLoginPath(path)).toBe('/opt/a:/opt/b')
  })

  it('is asked as an interactive login shell, so that what its start-up files add is there', async () => {
    const path = await shell(
      `case "$1" in -ilc) printf '%s' "__SYNAPSE_PATH__/ok__SYNAPSE_PATH__";; esac`,
    )
    expect(await readLoginPath(path)).toBe('/ok')
  })

  it('is the PATH the shell expands from the command it is given', async () => {
    // A shell that runs its command with a PATH of its own, as a login shell would have.
    const path = await shell(`PATH=/opt/real:/opt/path; shift; eval "$1"`)
    expect(await readLoginPath(path)).toBe('/opt/real:/opt/path')
  })

  it('is nothing when the shell says nothing, fails, or is not there', async () => {
    expect(await readLoginPath(await shell('echo nothing'))).toBeNull()
    expect(await readLoginPath(await shell('exit 3'))).toBeNull()
    expect(await readLoginPath(join(dir, 'no-such-shell'))).toBeNull()
  })
})

describe('the environment of a login shell, for a harness', () => {
  it('is what env prints in the shell, whatever its start-up files print', async () => {
    // A shell whose start-up files print and export, then run the command it is given.
    const path = await shell(
      `[ "$1" = -ilc ] || exit 9; echo "welcome"; export FROM_RC='two\nlines'; shift; eval "$1"; echo " bye"`,
    )
    const got = await readLoginEnvironment(path)
    expect(got?.FROM_RC).toBe('two\nlines')
    expect(got).toHaveProperty('PATH')
  })

  it('is nothing when the shell says nothing, fails, or is not there', async () => {
    expect(await readLoginEnvironment(await shell('echo nothing'))).toBeNull()
    expect(await readLoginEnvironment(await shell('exit 3'))).toBeNull()
    expect(await readLoginEnvironment(join(dir, 'no-such-shell'))).toBeNull()
  })

  it('is the entries between the marks, each ended by NUL', () => {
    expect(
      parseLoginEnvironment(
        'hello\n__SYNAPSE_ENV__A=1\0B=x=y\0C=two\nlines\0EMPTY=\0not an entry\0=nameless\0__SYNAPSE_ENV__bye',
      ),
    ).toEqual({ A: '1', B: 'x=y', C: 'two\nlines', EMPTY: '' })
    expect(parseLoginEnvironment('A=1\0')).toBeNull()
    expect(parseLoginEnvironment('__SYNAPSE_ENV__A=1\0')).toBeNull()
    expect(parseLoginEnvironment('__SYNAPSE_ENV____SYNAPSE_ENV__')).toBeNull()
  })

  it('is given to a harness without the shell’s own variables, its PATH first', () => {
    const join = (parts: string[]) => parts.join(delimiter)
    const own = { PATH: join(['/app/bundled', '/usr/bin']), ONLY_APP: 'a' }
    const captured = {
      PATH: join(['/opt/homebrew/bin', '/usr/bin']),
      FROM_RC: 'r',
      PWD: '/x',
      OLDPWD: '/y',
      SHLVL: '2',
      _: '/usr/bin/env',
      TERM: 'dumb',
      ZDOTDIR: '/z',
      SYNAPSE_USER_ZDOTDIR: '/u',
      SYNAPSE_SHIM_DIR: '/s',
    }
    expect(harnessEnvironment(captured, own)).toEqual({
      PATH: join(['/opt/homebrew/bin', '/usr/bin', '/app/bundled']),
      FROM_RC: 'r',
    })
    expect(harnessEnvironment(null, own)).toEqual(own)
  })

  it('is given to a run with this host’s own PATH first', () => {
    const join = (parts: string[]) => parts.join(delimiter)
    const own = { PATH: join(['/app/bundled', '/usr/bin']) }
    const captured = { PATH: join(['/opt/homebrew/bin', '/usr/bin']), FROM_RC: 'r', PWD: '/x' }
    expect(runEnvironment(captured, own)).toEqual({
      PATH: join(['/app/bundled', '/usr/bin', '/opt/homebrew/bin']),
      FROM_RC: 'r',
    })
    expect(runEnvironment(null, own)).toEqual(own)
  })
})

describe('the PATH the doctor is given', () => {
  it('has the login shell directories first, then this process\u2019s, each once', () => {
    expect(combinedPath('/a:/b', '/b:/c')).toBe(['/a', '/b', '/c'].join(delimiter))
  })

  it('is this process\u2019s alone without a login shell, and drops empty entries', () => {
    expect(combinedPath(null, '/x::/y')).toBe(['/x', '/y'].join(delimiter))
    expect(combinedPath(null, undefined)).toBe('')
  })
})

describe('diagnose', () => {
  function runner(result: CliResult) {
    const calls: { args: readonly string[]; env: Record<string, string> | undefined }[] = []
    return {
      calls,
      runCli: (run: { args: readonly string[]; env?: Record<string, string> }) => {
        calls.push({ args: run.args, env: run.env })
        return Promise.resolve(result)
      },
    }
  }

  it('asks for the install only, as JSON, by its own PATH with the login shell\u2019s after it', async () => {
    const { calls, runCli } = runner({ code: 0, stdout: document([git]), stderr: '' })
    const diagnosis = await diagnose(config, {
      runCli,
      loginPath: () => Promise.resolve('/login/bin'),
      env: { PATH: '/process/bin' },
    })
    expect(calls[0]?.args).toEqual(['doctor', '--install', '--format', 'json'])
    // Its own PATH first, so that this host's `synapse` is asked and not another copy.
    expect(calls[0]?.env?.PATH).toBe(['/process/bin', '/login/bin'].join(delimiter))
    expect(diagnosis.findings).toEqual([git])
    expect(diagnosis.counts).toEqual({ ok: 1, warn: 0, fail: 0 })
  })

  it('has the findings of a failed doctor too, which is exit code 1 and a document', async () => {
    const failed = { key: 'harness', name: 'harness', status: 'fail', detail: 'none', value: '' }
    const { runCli } = runner({
      code: 1,
      stdout: document([failed], { ok: 0, warn: 0, fail: 1 }),
      stderr: '',
    })
    const diagnosis = await diagnose(config, { runCli, loginPath: () => Promise.resolve(null) })
    expect(diagnosis.findings[0]?.status).toBe('fail')
    expect(diagnosis.counts.fail).toBe(1)
  })

  it('does not ask a login shell on Windows, which has none', async () => {
    const { calls, runCli } = runner({ code: 0, stdout: document([git]), stderr: '' })
    await diagnose(config, {
      runCli,
      platform: 'win32',
      env: { PATH: 'C:\\bin', SHELL: '/bin/false' },
    })
    expect(calls[0]?.env?.PATH).toBe('C:\\bin')
  })

  it('says what the program said when it printed no document', async () => {
    const { runCli } = runner({ code: 2, stdout: '', stderr: 'usage: synapse doctor\n' })
    await expect(
      diagnose(config, { runCli, loginPath: () => Promise.resolve(null) }),
    ).rejects.toThrow('usage: synapse doctor')
    const silent = runner({ code: 0, stdout: '', stderr: '' })
    await expect(
      diagnose(config, { runCli: silent.runCli, loginPath: () => Promise.resolve(null) }),
    ).rejects.toThrow('printed nothing')
  })

  it('refuses a document of a format it does not know', async () => {
    const { runCli } = runner({
      code: 0,
      stdout: JSON.stringify({ format: 'synapse-doctor/v2', checks: [], counts: {} }),
      stderr: '',
    })
    await expect(
      diagnose(config, { runCli, loginPath: () => Promise.resolve(null) }),
    ).rejects.toThrow('does not know')
  })
})
