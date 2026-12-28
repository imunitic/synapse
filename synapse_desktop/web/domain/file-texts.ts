// The versions of a changed file as text, and a file as it is on disk, for the views that show whole
// files.

import type { Transport } from '../../shared/transport.ts'
import type { ImageFiles } from './change-image.ts'
import type { ChangedFile } from './changes.ts'

// Where the versions of one list's changed files are read, and the name and the folder of the
// repository they are in.
export interface TextFiles {
  repository: string
  folder: string
  read: ImageFiles['read']
}

// A file and its text.
export interface TextVersion {
  path: string
  text: string
}

// The versions a file has; null for the side an added or a deleted file has not.
export interface FileTexts {
  old: TextVersion | null
  new: TextVersion | null
}

// The text of a version; null for one that is too large, whose content the host leaves out, and
// for one that holds a NUL byte, which is how git tells a binary file. A byte order mark is kept,
// as it is in the diff's first line.
function textOf(base64: string | null): string | null {
  if (base64 === null) return null
  const binary = atob(base64)
  if (binary.includes('\0')) return null
  const bytes = Uint8Array.from(binary, (byte) => byte.charCodeAt(0))
  return new TextDecoder('utf-8', { ignoreBOM: true }).decode(bytes)
}

// The text of a file on disk, named from the top folder of its repository. Rejects with what to say
// to the person when it is too large, not text or not there.
export async function readDiskText(
  host: Pick<Transport, 'readChangedFile'>,
  root: string,
  path: string,
): Promise<string> {
  const { base64 } = await host.readChangedFile(root, path)
  if (base64 === null) throw new Error('This file is over 5 MB, too large to show.')
  const text = textOf(base64)
  if (text === null) throw new Error('This is a binary file, which cannot be shown as text.')
  return text
}

// Both versions of a file, each read at its own path; null when one of them cannot be shown as
// text. Rejects when a read fails.
export async function readFileTexts(
  read: TextFiles['read'],
  file: ChangedFile,
): Promise<FileTexts | null> {
  const oldPath = file.status === 'added' ? null : (file.oldPath ?? file.path)
  const newPath = file.status === 'deleted' ? null : file.path
  const [oldBytes, newBytes] = await Promise.all([
    oldPath === null ? null : read('old', oldPath),
    newPath === null ? null : read('new', newPath),
  ])
  const texts: FileTexts = { old: null, new: null }
  if (oldPath !== null && oldBytes !== null) {
    const text = textOf(oldBytes.base64)
    if (text === null) return null
    texts.old = { path: oldPath, text }
  }
  if (newPath !== null && newBytes !== null) {
    const text = textOf(newBytes.base64)
    if (text === null) return null
    texts.new = { path: newPath, text }
  }
  return texts
}
