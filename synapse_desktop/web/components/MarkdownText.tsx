// A text shown as Markdown, as a note's body is. The text is something an agent or a person wrote:
// raw HTML in it creates no element, and only web and mail addresses are links.

import Markdown, { type Components } from 'react-markdown'
import remarkGfm from 'remark-gfm'
import { outsideUrl } from '../domain/web-links.ts'

// A link with no address left is its text: an anchor with an empty address opens the app itself.
const COMPONENTS: Components = {
  a({ href, children }) {
    return href ? (
      <a href={href} target="_blank" rel="noreferrer noopener">
        {children}
      </a>
    ) : (
      <>{children}</>
    )
  },
}

export function MarkdownText({ text }: { text: string }) {
  return (
    <div className="markdown">
      <Markdown remarkPlugins={[remarkGfm]} urlTransform={outsideUrl} components={COMPONENTS}>
        {text}
      </Markdown>
    </div>
  )
}
