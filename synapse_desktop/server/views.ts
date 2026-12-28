// Writes the views and reports of the vault: `<vault>/.synapse/views/<id>.synapse` and
// `<vault>/.synapse/reports/<id>.synapse`. The id is the only part of the path a client gives, and
// the file found there must still be inside `.synapse/` once links are followed.

import { mkdir, readFile, rm, writeFile } from 'node:fs/promises'
import { join } from 'node:path'
import { HostError } from '../shared/dispatch.ts'
import type { Params, Result } from '../shared/messages.ts'
import { OutsideRoots, resolveInside } from './roots.ts'

const ID = /^[A-Za-z][A-Za-z0-9_]*$/

// The folder of a kind, inside the vault's `.synapse/`.
export function viewFolder(vault: string, kind: 'view' | 'report'): string {
  return join(vault, '.synapse', kind === 'view' ? 'views' : 'reports')
}

// The folders of views and reports the file messages may read, as they read the folders of
// definitions: the vault's `.synapse/views` and `.synapse/reports`, and the `views` and `reports`
// of the Synapse package. Writes go only through `view.write`.
export function viewReadRoots(vault: string | null, contentRoot: string | null): string[] {
  const roots: string[] = []
  if (vault !== null) roots.push(viewFolder(vault, 'view'), viewFolder(vault, 'report'))
  if (contentRoot !== null) roots.push(join(contentRoot, 'views'), join(contentRoot, 'reports'))
  return roots
}

// The real path of a file or folder, refused when it is not inside the vault's `.synapse/`.
async function inside(path: string, vault: string): Promise<string> {
  try {
    return await resolveInside(path, [join(vault, '.synapse')])
  } catch (error) {
    if (error instanceof OutsideRoots) throw new HostError('forbidden', error.message)
    throw error
  }
}

// Writes, or removes, a view or report of the vault.
export async function writeView(
  vault: string,
  item: Params<'view.write'>,
): Promise<Result<'view.write'>> {
  // The schema checks the id too; this keeps the path safe for any other caller.
  if (!ID.test(item.id)) throw new HostError('bad_request', `${item.id} is not a valid id`)
  const folder = viewFolder(vault, item.kind)
  const path = join(folder, `${item.id}.synapse`)
  if (item.mode === 'delete') {
    await rm(await inside(path, vault))
    return { path }
  }
  if (item.mode === 'replace') {
    const real = await inside(path, vault)
    if ((await readFile(real, 'utf8')) !== item.previous) {
      throw new HostError('conflict', 'the file has changed since it was read')
    }
    await writeFile(real, item.text)
    return { path }
  }
  await mkdir(folder, { recursive: true })
  const real = join(await inside(folder, vault), `${item.id}.synapse`)
  try {
    // `wx` fails when the file is there: a new view or report never replaces one.
    await writeFile(real, item.text, { flag: 'wx' })
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === 'EEXIST') {
      throw new HostError('conflict', `${item.id} already exists`)
    }
    throw error
  }
  return { path }
}
