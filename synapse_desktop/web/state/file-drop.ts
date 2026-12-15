// Files dropped on the app. A browser opens a file that is dropped on a page, which would replace
// the app with it, so a drop of files does nothing except where a part of the page takes it.

// Whether what is dragged is files, and not text or a link of the page. `types` is the `types` of
// the event's `dataTransfer`.
export function dragsFiles(types: readonly string[]): boolean {
  return types.includes('Files')
}

// Keeps the browser from opening a file that is dropped anywhere on the window.
export function startFileDropGuard(): void {
  for (const name of ['dragover', 'drop'] as const) {
    window.addEventListener(name, (event) => {
      if (dragsFiles(event.dataTransfer?.types ?? [])) event.preventDefault()
    })
  }
}
