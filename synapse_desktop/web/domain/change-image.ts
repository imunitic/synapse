// How a changed image is shown: which versions of it there are, what each is, and how a size reads.

import type { ChangedFileBytes } from '../../shared/changes.ts'
import type { Transport, VaultImage } from '../../shared/transport.ts'
import type { ChangedFile } from './changes.ts'
import { imageMime } from './vault-image.ts'

// The types of image a changed file can be shown as.
export type ChangeImageMime = VaultImage['mime'] | 'image/svg+xml'

// One side of a changed image.
export interface ImageVersion {
  side: 'old' | 'new'
  // Where the version is, from the root of the repository.
  path: string
  mime: ChangeImageMime
  // Whether it may be opened outside the app. An SVG may not: what opens it may run its scripts.
  openable: boolean
}

function versionAt(side: ImageVersion['side'], path: string): ImageVersion | null {
  if (/\.svg$/i.test(path)) return { side, path, mime: 'image/svg+xml', openable: false }
  const mime = imageMime(path)
  return mime === null ? null : { side, path, mime, openable: true }
}

// The versions of a file shown as an image, the old one first; null for a file that is not shown as
// one. The extension decides, not whether git calls the file binary. A file renamed to or from
// another kind of file is not shown as an image.
export function imageVersions(file: ChangedFile): ImageVersion[] | null {
  const versions: (ImageVersion | null)[] = []
  if (file.status !== 'added') versions.push(versionAt('old', file.oldPath ?? file.path))
  if (file.status !== 'deleted') versions.push(versionAt('new', file.path))
  return versions.every((version) => version !== null) ? versions : null
}

// Where the versions of a changed image are: in the working tree and the commit it differs from, or
// in a commit and its first parent.
export type ImageSource = { before: string } | { commit: string }

// The versions of the changed images of one list, each by its side and its path: reading one, and
// opening it outside the app.
export interface ImageFiles {
  read: (side: ImageVersion['side'], path: string) => Promise<ChangedFileBytes>
  open: (side: ImageVersion['side'], path: string) => Promise<void>
}

// What the host is asked for to get one side; nothing for the file on disk.
function versionOf(source: ImageSource, side: ImageVersion['side']) {
  if ('commit' in source) return { at: source.commit, parent: side === 'old' }
  return side === 'old' ? { at: source.before } : undefined
}

// How the versions of the images of one change are read and opened.
export function imageFiles(
  host: Pick<Transport, 'readChangedFile' | 'openChangedFile'>,
  folder: string,
  source: ImageSource,
): ImageFiles {
  return {
    read: (side, path) => host.readChangedFile(folder, path, versionOf(source, side)),
    open: (side, path) => host.openChangedFile(folder, path, versionOf(source, side)),
  }
}

// Whether a version that was read is offered to be opened outside the app: one too large to show,
// whose content the host leaves out, of a kind that may be opened.
export function offersOpen(version: ImageVersion, bytes: ChangedFileBytes): boolean {
  return version.openable && bytes.base64 === null
}

const SIZE_UNITS = ['KB', 'MB', 'GB'] as const

// A file size in the largest unit of 1024 it reaches, to one decimal: `1 byte`, `512 bytes`,
// `1.5 KB`, `5 MB`.
export function fileSizeText(bytes: number): string {
  if (bytes < 1024) return `${bytes} ${bytes === 1 ? 'byte' : 'bytes'}`
  let value = bytes / 1024
  let unit = 0
  // What would round to 1024 of a unit is written in the next one.
  while (Math.round(value * 10) >= 10240 && unit < SIZE_UNITS.length - 1) {
    value /= 1024
    unit += 1
  }
  return `${Math.round(value * 10) / 10} ${SIZE_UNITS[unit]}`
}
