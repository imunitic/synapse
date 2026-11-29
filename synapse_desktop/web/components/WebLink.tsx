// A link to a web address in a text of the app. A click opens it outside the app, which stays on
// the page it is on.

import type { ReactNode } from 'react'
import { openWebAddress } from '../state/open-address.ts'

export function WebLink({ href, children }: { href: string; children: ReactNode }) {
  return (
    <a
      href={href}
      target="_blank"
      rel="noreferrer noopener"
      onClick={(event) => {
        event.preventDefault()
        openWebAddress(href)
      }}
    >
      {children}
    </a>
  )
}
