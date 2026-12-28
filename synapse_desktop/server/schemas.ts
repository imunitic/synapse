// Writes the note schemas of the vault: `<vault>/.synapse/schema/<id>.synapse`, where an id such as
// `meeting-note/v1` is a kind and a version, and the vault's overrides of the shipped schemas:
// `<vault>/.synapse/schema-overrides/<id>.synapse`. The id is the only part of the path a client
// gives, and the file found there must still be inside its folder once links are followed. A new
// schema is made by `synapse schema new`; this only replaces or removes one. A new override is made
// here. The ids of the shipped schemas are refused for a schema: a vault file under one of them is
// an error for every note that declares it. An override takes only those ids.

import { mkdir, readFile, rm, writeFile } from 'node:fs/promises'
import { dirname, join } from 'node:path'
import { HostError } from '../shared/dispatch.ts'
import type { Params, Result } from '../shared/messages.ts'
import { OutsideRoots, resolveInside } from './roots.ts'

// Two or more `/`-separated segments of letters, digits, `_` and `-`, as `Is_Safe_Schema_Id` of the
// CLI has it.
export const SCHEMA_ID = /^[A-Za-z0-9_-]+(\/[A-Za-z0-9_-]+)+$/

// The kinds of the schemas the Synapse package ships.
const RESERVED_KINDS = ['vault-note', 'vault-design-note', 'vault-task-note']

// The vault's folder of note schemas.
export function schemaFolder(vault: string): string {
  return join(vault, '.synapse', 'schema')
}

// The vault's folder of overrides of the shipped schemas.
export function overrideFolder(vault: string): string {
  return join(vault, '.synapse', 'schema-overrides')
}

// The real path of a file or folder, refused when it is not inside the folder.
async function inside(path: string, folder: string): Promise<string> {
  try {
    return await resolveInside(path, [folder])
  } catch (error) {
    if (error instanceof OutsideRoots) throw new HostError('forbidden', error.message)
    throw error
  }
}

// Writes, or removes, a note schema of the vault.
export async function writeSchema(
  vault: string,
  item: Params<'schema.write'>,
): Promise<Result<'schema.write'>> {
  // The message's schema checks the id too; this keeps the path safe for any other caller.
  if (!SCHEMA_ID.test(item.id)) throw new HostError('bad_request', `${item.id} is not a valid id`)
  const override = item.target === 'override'
  const [kind] = item.id.split('/')
  const shipped = RESERVED_KINDS.includes(kind ?? '')
  if (!override && shipped) {
    throw new HostError('forbidden', `${item.id} is the id of a shipped schema`)
  }
  if (override && !shipped) {
    throw new HostError('forbidden', `${item.id} is not the id of a shipped schema`)
  }
  const folder = override ? overrideFolder(vault) : schemaFolder(vault)
  const path = join(folder, `${item.id}.synapse`)
  if (item.mode === 'create') {
    await mkdir(dirname(path), { recursive: true })
    const real = join(await inside(dirname(path), folder), `${item.id.split('/').pop()}.synapse`)
    try {
      // `wx` fails when the file is there: a new override never replaces one.
      await writeFile(real, item.text, { flag: 'wx' })
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === 'EEXIST') {
        throw new HostError('conflict', `${item.id} already has an override`)
      }
      throw error
    }
    return { path }
  }
  const real = await inside(path, folder)
  if (item.mode === 'delete') {
    await rm(real)
    return { path }
  }
  if ((await readFile(real, 'utf8')) !== item.previous) {
    throw new HostError('conflict', 'the file has changed since it was read')
  }
  await writeFile(real, item.text)
  return { path }
}
