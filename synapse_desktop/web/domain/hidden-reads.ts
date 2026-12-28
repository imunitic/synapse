// The rule for a page that is not showing: a change is only recorded, and `onShow` runs once
// when the page shows again after at least one change.
export interface HiddenReads {
  change(): void
  setVisible(visible: boolean): void
}

// The rule for one page, which starts out showing.
export function hiddenReads(onShow: () => void): HiddenReads {
  let visible = true
  let changed = false
  return {
    change() {
      if (!visible) changed = true
    },
    setVisible(next) {
      visible = next
      if (next && changed) {
        changed = false
        onShow()
      }
    },
  }
}
