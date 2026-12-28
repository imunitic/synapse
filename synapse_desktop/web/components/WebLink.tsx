// A link to a web address in a text of the app. A click opens it outside the app, which stays on
// the page it is on.

import type { ReactNode } from 'react'
import { openWebAddress } from '../state/open-address.ts'

// A link to a web address, which opens outside the app.
export function WebLink({
  href,
  children,
  className,
}: {
  href: string
  children: ReactNode
  className?: string
}) {
  return (
    <a
      className={className}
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
