// The files a folder's changes are made of, for the list the Changes sidebar shows: those the
// patch holds, and the new files, which the host lists by path and number of lines and whose content
// is asked for when a row is opened.

import type { AddedFile } from '../../shared/changes.ts'
import { parseUnifiedDiff, type FileDiff, type FileStatus } from './unified-diff.ts'

// A file of a set of changes.
export interface ChangedFile {
  path: string
  // Where a renamed file was.
  oldPath: string | null
  status: FileStatus
  // Null for a binary file, which has no lines to count.
  added: number | null
  removed: number | null
  binary: boolean
  // Whether its content is not in the patch, and is read when its row is opened.
  deferred: boolean
}

// The changed files and their diffs.
export interface ChangeSet {
  files: ChangedFile[]
  // The diff of each file the patch holds, by its path.
  diffs: ReadonlyMap<string, FileDiff>
}

// Puts together a patch and the new files whose content the patch leaves out.
export function changeSet(patch: string, added: readonly AddedFile[]): ChangeSet {
  const diffs = new Map<string, FileDiff>()
  const files: ChangedFile[] = []
  for (const diff of parseUnifiedDiff(patch)) {
    diffs.set(diff.path, diff)
    files.push({
      path: diff.path,
      oldPath: diff.oldPath,
      status: diff.status,
      added: diff.binary ? null : diff.added,
      removed: diff.binary ? null : diff.removed,
      binary: diff.binary,
      deferred: false,
    })
  }
  for (const file of added) {
    files.push({
      path: file.path,
      oldPath: null,
      status: 'added',
      added: file.lines,
      removed: file.lines === null ? null : 0,
      binary: file.lines === null,
      deferred: true,
    })
  }
  files.sort((a, b) => a.path.localeCompare(b.path))
  return { files, diffs }
}

// The folder a path is in, empty for one at the top.
export function folderOf(path: string): string {
  const slash = path.lastIndexOf('/')
  return slash === -1 ? '' : path.slice(0, slash)
}

// The changed files of one folder.
export interface FolderGroup {
  folder: string
  files: ChangedFile[]
}

// The files under the folder each is in, the files at the top first.
export function groupByFolder(files: readonly ChangedFile[]): FolderGroup[] {
  const groups = new Map<string, ChangedFile[]>()
  for (const file of files) {
    const folder = folderOf(file.path)
    groups.set(folder, [...(groups.get(folder) ?? []), file])
  }
  return [...groups]
    .map(([folder, inside]) => ({ folder, files: inside }))
    .sort((a, b) => a.folder.localeCompare(b.folder))
}

// How many files a set of changes has, and its lines added and removed; a binary file is a file
// with no lines.
export function groupTotals(set: ChangeSet): { files: number; added: number; removed: number } {
  return {
    files: set.files.length,
    added: set.files.reduce((sum, f) => sum + (f.added ?? 0), 0),
    removed: set.files.reduce((sum, f) => sum + (f.removed ?? 0), 0),
  }
}

// The name of a path without its folder.
export function baseName(path: string): string {
  return path.slice(path.lastIndexOf('/') + 1)
}

// What a repository's folder is called among those shown: as much of the end of its path as no
// other of them ends with, which is its own name where that is enough. A folder whose whole path is
// the end of another's is called by that path.
export function repositoryName(folder: string, shown: readonly string[]): string {
  const parts = folder.replaceAll('\\', '/').split('/').filter(Boolean)
  const others = shown
    .filter((other) => other !== folder)
    .map((other) => other.replace(/[/\\]+$/, ''))
  for (let count = 1; count <= parts.length; count += 1) {
    const end = parts.slice(-count).join('/')
    if (!others.some((other) => pathMatches(other, end))) return end
  }
  return folder
}

// Whether a file an activity names, by its whole path, is the file of a change, which is named
// from the root of the repository: the path ends with it, at a folder.
export function pathMatches(absolute: string, relative: string): boolean {
  const whole = absolute.replaceAll('\\', '/')
  return whole === relative || whole.endsWith(`/${relative}`)
}
