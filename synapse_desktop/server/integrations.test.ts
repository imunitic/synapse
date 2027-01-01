import { chmod, mkdir, mkdtemp, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { listAnswer } from './harness/list-answer.ts'
import { HarnessesUnlisted, type HarnessState } from './harness/registry.ts'
import { compareVersions, inspectIntegrations, versionOfProgram } from './integrations.ts'
import type { Harness } from '../shared/transport.ts'

let dir: string
// What the stand-in for `synapse` says of the harnesses that have it installed.
let installed: HarnessState[]
let bin: string

const EXE = process.platform === 'win32' ? '.exe' : ''

beforeEach(async () => {
  dir = await mkdtemp(join(tmpdir(), 'synapse-desktop-integrations-'))
  installed = []
  bin = join(dir, 'bin')
  await mkdir(bin, { recursive: true })
})

afterEach(async () => {
  await rm(dir, { recursive: true, force: true })
})

async function put(file: string, text: string): Promise<void> {
  await mkdir(join(file, '..'), { recursive: true })
  await writeFile(file, text)
}

// A hook program and a `synapse` beside it, in `where`.
async function program(where: string): Promise<string> {
  await mkdir(where, { recursive: true })
  await put(join(where, 'synapse' + EXE), '')
  await put(join(where, 'synapse-hook' + EXE), '')
  return join(where, 'synapse-hook' + EXE)
}

function has(harness: Harness, hook: string | null): void {
  installed.push({ harness, installed: true, hook })
}

const synapse = () => Promise.resolve(listAnswer(...installed))

describe('what each harness has', () => {
  const versions: Record<string, string> = {}
  const versionOf = (program: string): Promise<string | null> =>
    Promise.resolve(versions[program] ?? null)

  beforeEach(() => {
    for (const key of Object.keys(versions)) delete versions[key]
  })

  it('fails when synapse does not list the harnesses', async () => {
    const failing = () => Promise.resolve({ code: 1, stdout: '', stderr: 'no home' })
    await expect(
      inspectIntegrations({ env: { PATH: '' }, synapse: failing, versionOf }),
    ).rejects.toThrow(HarnessesUnlisted)
  })

  it('is absent when Synapse is installed with no hook program named', async () => {
    has('Opencode', null)
    const result = await inspectIntegrations({ env: { PATH: '' }, synapse, versionOf })
    expect(result.harnesses[2]).toMatchObject({ state: 'absent', hook: null })
  })

  it('is absent with no hook, and says what the app would install', async () => {
    const mine = await program(join(dir, 'mine'))
    versions[join(dir, 'mine', 'synapse' + EXE)] = '1.2.0'
    const result = await inspectIntegrations({
      env: { PATH: join(dir, 'mine') },
      synapse,
      versionOf,
    })
    expect(result.bundled).toMatchObject({ hook: mine, version: '1.2.0' })
    expect(result.harnesses.map((h) => [h.harness, h.state])).toEqual([
      ['Claude', 'absent'],
      ['Codex', 'absent'],
      ['Opencode', 'absent'],
    ])
  })

  it('is current when the hook is the one of the Synapse the app has, or its version', async () => {
    const mine = await program(join(dir, 'mine'))
    const other = await program(join(dir, 'other'))
    versions[join(dir, 'mine', 'synapse' + EXE)] = '1.2.0'
    versions[join(dir, 'other', 'synapse' + EXE)] = '1.2.0'
    has('Claude', mine)
    has('Codex', other)
    const result = await inspectIntegrations({
      env: { PATH: join(dir, 'mine') },
      synapse,
      versionOf,
    })
    expect(result.harnesses.find((h) => h.harness === 'Claude')).toMatchObject({
      state: 'current',
      hook: mine,
      version: '1.2.0',
    })
    expect(result.harnesses.find((h) => h.harness === 'Codex')?.state).toBe('current')
  })

  it('is different when the hook is of another copy of another version', async () => {
    await program(join(dir, 'mine'))
    const old = await program(join(dir, 'old'))
    versions[join(dir, 'mine', 'synapse' + EXE)] = '1.2.0'
    versions[join(dir, 'old', 'synapse' + EXE)] = '1.0.0'
    has('Claude', old)
    const result = await inspectIntegrations({
      env: { PATH: join(dir, 'mine') },
      synapse,
      versionOf,
    })
    expect(result.harnesses[0]).toMatchObject({ state: 'different', version: '1.0.0' })
  })

  it('is broken when the hook it names is not there', async () => {
    has('Claude', join(dir, 'gone', 'synapse-hook'))
    const result = await inspectIntegrations({ env: { PATH: '' }, synapse, versionOf })
    expect(result.harnesses[0]).toMatchObject({ state: 'broken', version: null })
  })

  it("is installed when there is no Synapse of the app's own to compare with", async () => {
    const theirs = await program(join(dir, 'theirs'))
    has('Claude', theirs)
    const result = await inspectIntegrations({ env: { PATH: '' }, synapse, versionOf })
    expect(result.bundled.hook).toBeNull()
    expect(result.harnesses[0]?.state).toBe('installed')
  })
})

describe('the version a program says', () => {
  it.skipIf(process.platform === 'win32')('is what follows its name', async () => {
    const script = join(bin, 'synapse')
    await writeFile(script, '#!/bin/sh\necho "synapse 3.4.5-rc1"\n')
    await chmod(script, 0o755)
    expect(await versionOfProgram(script)).toBe('3.4.5-rc1')
  })

  it('is nothing for a program that is not there or says something else', async () => {
    expect(await versionOfProgram(join(bin, 'missing'))).toBeNull()
  })
})

describe('versions', () => {
  it('are compared by their numbers, a pre-release being older than its release', () => {
    expect(compareVersions('0.17.0', '0.0.0-dev')).toBe(1)
    expect(compareVersions('0.0.0-dev', '0.17.0')).toBe(-1)
    expect(compareVersions('1.2.3', '1.2.3')).toBe(0)
    expect(compareVersions('1.10.0', '1.9.9')).toBe(1)
    expect(compareVersions('1.2.3-rc1', '1.2.3')).toBe(-1)
    expect(compareVersions('v2.0.0', '1.9.0')).toBe(1)
    expect(compareVersions('0.0.0-dev', '0.0.0-dev')).toBe(0)
  })

  it('are not compared when one is not a version', () => {
    expect(compareVersions('unknown', '1.0.0')).toBeNull()
    expect(compareVersions('1.0', '1.0.0')).toBeNull()
  })
})

describe('a harness with a newer Synapse than the app has', () => {
  it('is newer, and its version is read from the npm package when the program does not say', async () => {
    const mine = await program(join(dir, 'mine'))
    void mine
    const installed = await program(join(dir, 'node_modules', '@imunitic', 'synapse-x', 'bin'))
    await put(
      join(dir, 'node_modules', '@imunitic', 'synapse-x', 'package.json'),
      JSON.stringify({ name: '@imunitic/synapse-x', version: '0.18.0' }),
    )
    has('Claude', installed)
    const result = await inspectIntegrations({
      env: { PATH: join(dir, 'mine') },
      synapse,
      versionOf: (p) => Promise.resolve(p.startsWith(join(dir, 'mine')) ? '0.0.0-dev' : null),
    })
    expect(result.harnesses[0]).toMatchObject({ state: 'newer', version: '0.18.0' })
  })

  it("is not read from a package.json that is not one of Synapse's", async () => {
    await program(join(dir, 'mine'))
    const installed = await program(join(dir, 'other', 'bin'))
    await put(
      join(dir, 'other', 'package.json'),
      JSON.stringify({ name: 'something', version: '9.9.9' }),
    )
    has('Claude', installed)
    const result = await inspectIntegrations({
      env: { PATH: join(dir, 'mine') },
      synapse,
      versionOf: () => Promise.resolve(null),
    })
    expect(result.harnesses[0]).toMatchObject({ state: 'different', version: null })
  })
})
