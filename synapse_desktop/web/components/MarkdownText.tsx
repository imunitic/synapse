// A text shown as Markdown, as a note's body is. The text is something an agent or a person wrote:
// raw HTML in it creates no element, and only web addresses are links.

import Markdown, { type Components } from 'react-markdown'
import remarkGfm from 'remark-gfm'
import { outsideUrl } from '../domain/web-links.ts'
import { CodeBlock } from './CodeBlock.tsx'
import { WebLink } from './WebLink.tsx'

// A link with no address left is its text: an anchor with an empty address opens the app itself.
const COMPONENTS: Components = {
  a({ href, children }) {
    return href ? <WebLink href={href}>{children}</WebLink> : <>{children}</>
  },
  pre: ({ children }) => <CodeBlock>{children}</CodeBlock>,
}

// A Markdown text, with its links and code blocks as the app shows them.
export function MarkdownText({ text }: { text: string }) {
  return (
    <div className="markdown">
      <Markdown remarkPlugins={[remarkGfm]} urlTransform={outsideUrl} components={COMPONENTS}>
        {text}
      </Markdown>
    </div>
  )
}
