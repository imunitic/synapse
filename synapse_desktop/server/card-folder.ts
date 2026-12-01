// The scratchpad folder of a Home card: the folder its runs work in.

import { mkdir } from 'node:fs/promises'
import { join } from 'node:path'
import { homeCardIdSchema } from '../shared/calls.ts'

// `<workDir>/home/<card>`, made when it is not there yet; an existing folder is answered as it is.
// The card id is checked again here, so the folder cannot be outside `home`.
export async function cardFolder(workDir: string, card: string): Promise<string> {
  const id = homeCardIdSchema.parse(card)
  const folder = join(workDir, 'home', id)
  await mkdir(folder, { recursive: true })
  return folder
}
