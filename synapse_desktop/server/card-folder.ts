// The scratchpad folder of a Home card: the folder its runs work in.

import { mkdir } from 'node:fs/promises'
import { basename, dirname, isAbsolute, join, resolve } from 'node:path'
import { homeCardIdSchema } from '../shared/calls.ts'

// `<workDir>/home/<card>`, made when it is not there yet; an existing folder is answered as it is.
// The card id is checked again here, so the folder cannot be outside `home`.
export async function cardFolder(workDir: string, card: string): Promise<string> {
  const id = homeCardIdSchema.parse(card)
  const folder = join(workDir, 'home', id)
  await mkdir(folder, { recursive: true })
  return folder
}

// `<workDir>/home-records/<card>`, made when it is not there yet: where the card's runs are recorded.
// The card id is checked again here, so the folder cannot be outside `home-records`.
export async function cardRecords(workDir: string, card: string): Promise<string> {
  const id = homeCardIdSchema.parse(card)
  const folder = join(workDir, 'home-records', id)
  await mkdir(folder, { recursive: true })
  return folder
}

// Whether `records` is a card's records folder of `workDir`: `<workDir>/home-records/<card>`.
export function isCardRecords(workDir: string, records: string): boolean {
  if (!isAbsolute(records)) return false
  const path = resolve(records)
  return (
    dirname(path) === resolve(workDir, 'home-records') &&
    homeCardIdSchema.safeParse(basename(path)).success
  )
}
