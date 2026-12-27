// Whether the page of a tab is showing. Every open tab keeps its page mounted; the pages of the tabs
// that are not showing use this to hold back re-reading until they show again.

import { createContext, useContext, type ReactNode } from 'react'

const PageVisibleContext = createContext(true)

// Tells the components of a page whether it is showing.
export function PageVisibleProvider({
  visible,
  children,
}: {
  visible: boolean
  children: ReactNode
}) {
  return <PageVisibleContext.Provider value={visible}>{children}</PageVisibleContext.Provider>
}

// True when there is no provider around, so a page rendered by itself counts as showing.
export function usePageVisible(): boolean {
  return useContext(PageVisibleContext)
}
