// Opening one version of an image in the system's default application for it. A version that is in
// a commit is written to a temporary file outside the repository, which is left for the application.

import { spawn } from 'node:child_process'
import { mkdtemp, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join, posix, win32 } from 'node:path'
import { HostError } from '../shared/dispatch.ts'
import { findVersion, writeBlob } from './changes.ts'

// Opens the file at an absolute path.
export type Opener = (path: string) => Promise<void>

// The program that opens a file on a platform.
export interface OpenCommand {
  file: string
  args: string[]
  // The arguments go to a Windows program as they are written here.
  verbatim: boolean
  // The program's exit code says whether it opened the file.
  exitTells: boolean
}

// The system's own opener, started with no command line interpreter.
export function openCommand(
  platform: NodeJS.Platform,
  path: string,
  env: NodeJS.ProcessEnv,
): OpenCommand {
  if (platform === 'win32') {
    // Explorer splits an unquoted argument at a comma, and no Windows name holds a quote. It is
    // named by its full path so that none beside the host is run, and exits with 1 when it works.
    const file = win32.join(env.SystemRoot ?? 'C:\\Windows', 'explorer.exe')
    return { file, args: [`"${path}"`], verbatim: true, exitTells: false }
  }
  const file = platform === 'darwin' ? 'open' : 'xdg-open'
  return { file, args: [path], verbatim: false, exitTells: true }
}

// An opener still running after this long is taken to have opened the file: `xdg-open` may last as
// long as the application it starts.
const OPEN_WAIT_MS = 5000

// Starts the program, and fails when it cannot start or says within `waitMs` that it did not open
// the file.
export function runOpener(command: OpenCommand, waitMs = OPEN_WAIT_MS): Promise<void> {
  return new Promise((resolve, reject) => {
    const child = spawn(command.file, command.args, {
      stdio: 'ignore',
      // The application it starts does not end with the host.
      detached: !command.verbatim,
      windowsVerbatimArguments: command.verbatim,
    })
    child.unref()
    const settle = (error?: Error) => {
      clearTimeout(timer)
      if (error === undefined) resolve()
      else reject(error)
    }
    const timer = setTimeout(settle, waitMs)
    child.on('error', settle)
    child.on('exit', (code) => {
      if (code === 0 || !command.exitTells) settle()
      else settle(new Error(`${command.file} ended with ${code ?? 'a signal'}`))
    })
  })
}

// An opener that uses the platform's own program.
export function systemOpener(platform: NodeJS.Platform, env: NodeJS.ProcessEnv): Opener {
  return (path) => runOpener(openCommand(platform, path, env))
}

// What is opened outside the app. An SVG is not: an application that opens one may run its scripts.
const RASTER_PATH = /\.(png|jpe?g|gif|webp)$/i

// Opens one version of a file, named as for reading it.
export async function openChangedFile(
  opener: Opener,
  folder: string,
  path: string,
  at?: string,
  parent = false,
): Promise<void> {
  if (!RASTER_PATH.test(path)) {
    throw new HostError('bad_request', 'only a PNG, JPEG, GIF or WebP image can be opened')
  }
  const version = await findVersion(folder, path, at, parent)
  const open = async (file: string) => {
    try {
      await opener(file)
    } catch (error) {
      throw new HostError(
        'unavailable',
        `the file could not be opened: ${(error as Error).message}`,
      )
    }
  }
  if ('file' in version) return open(version.file)
  const scratch = await mkdtemp(join(tmpdir(), 'synapse-open-'))
  try {
    const copy = join(scratch, posix.basename(path))
    await writeBlob(version.root, version.blob, copy)
    await open(copy)
  } catch (error) {
    await rm(scratch, { recursive: true, force: true })
    throw error
  }
}
