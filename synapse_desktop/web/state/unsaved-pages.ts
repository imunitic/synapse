// The pages whose edits are not saved, by page id, kept outside the pages so that the tab bar can
// ask about them before it closes one. A page says so itself while it has such edits.

const unsaved = new Set<string>()

// Records whether a page has changes that are not saved.
export function setUnsaved(pageId: string, has: boolean): void {
  if (has) unsaved.add(pageId)
  else unsaved.delete(pageId)
}

// The ids of the pages with unsaved changes.
export function unsavedPages(): ReadonlySet<string> {
  return unsaved
}
