// The pages whose edits are not saved, by page id, kept outside the pages so that the tab bar can
// ask about them before it closes one. A page says so itself while it has such edits.

const unsaved = new Set<string>()

export function setUnsaved(pageId: string, has: boolean): void {
  if (has) unsaved.add(pageId)
  else unsaved.delete(pageId)
}

export function unsavedPages(): ReadonlySet<string> {
  return unsaved
}
