// The text of a documentation page: Markdown with its links leading through the documentation,
// its images from the app's bundle, and its code blocks coloured.

import { createContext, isValidElement, useContext, type ReactNode } from 'react'
import Markdown, { type Components } from 'react-markdown'
import remarkGfm from 'remark-gfm'
import { resolveDocsLink, resolveDocsPath, type DocsLink } from '../domain/docs.ts'
import { docs, docsImages } from '../domain/docs-loader.ts'
import { CodeBlock } from './CodeBlock.tsx'
import { docsAnchors } from './docs-anchors.ts'
import { DocsCode } from './DocsCode.tsx'
import { useShowPicture, viewable } from './ImageViewer.tsx'
import { WebLink } from './WebLink.tsx'

// The page the text is of, and what follows a link to another place in the documentation.
const DocsPlace = createContext<{
  path: string
  follow: (link: Extract<DocsLink, { kind: 'page' }>) => void
}>({ path: '', follow: () => undefined })

function DocsAnchor({
  href,
  className,
  children,
}: {
  href?: string | undefined
  className?: string | undefined
  children?: ReactNode
}) {
  const { path, follow } = useContext(DocsPlace)
  const link = resolveDocsLink(docs, path, href ?? '')
  if (link.kind === 'web') return <WebLink href={link.url}>{children}</WebLink>
  if (link.kind === 'none') return <>{children}</>
  return (
    <a
      className={className}
      href={href}
      onClick={(event) => {
        event.preventDefault()
        follow(link)
      }}
      // A middle click would open the relative address as a page of its own.
      onAuxClick={(event) => event.preventDefault()}
    >
      {children}
    </a>
  )
}

function DocsImage({ src, alt }: { src: string; alt: string }) {
  const { path } = useContext(DocsPlace)
  const show = useShowPicture()
  const file = resolveDocsPath(path, src)
  const address = file === null ? undefined : docsImages.get(file)
  if (address === undefined) return <>{alt}</>
  return (
    <img {...viewable(() => show({ label: alt, src: address, alt }))} src={address} alt={alt} />
  )
}

function codeOf(children: ReactNode): ReactNode {
  if (!isValidElement<{ className?: string; children?: ReactNode }>(children)) return children
  const language = /language-(\S+)/.exec(children.props.className ?? '')?.[1]
  const text = children.props.children
  if (language === undefined || typeof text !== 'string') return children
  return <DocsCode text={text} language={language} />
}

const COMPONENTS: Components = {
  a: ({ href, className, children }) => (
    <DocsAnchor href={href} className={className}>
      {children}
    </DocsAnchor>
  ),
  img: ({ src, alt }) => <DocsImage src={typeof src === 'string' ? src : ''} alt={alt ?? ''} />,
  // An image on a line of its own is a figure.
  p: ({ node, children }) =>
    node?.children.length === 1 &&
    node.children[0]?.type === 'element' &&
    node.children[0].tagName === 'img' ? (
      <figure>{children}</figure>
    ) : (
      <p>{children}</p>
    ),
  pre: ({ children }) => <CodeBlock>{codeOf(children)}</CodeBlock>,
  table: ({ children }) => (
    <div className="docs-table">
      <table>{children}</table>
    </div>
  ),
}

// The Markdown of the page at `path`, a repository path. A click on a link to a documentation page
// goes to `follow`.
export function DocsMarkdown({
  text,
  path,
  follow,
}: {
  text: string
  path: string
  follow: (link: Extract<DocsLink, { kind: 'page' }>) => void
}) {
  return (
    <DocsPlace.Provider value={{ path, follow }}>
      <div className="markdown">
        <Markdown remarkPlugins={[remarkGfm]} rehypePlugins={[docsAnchors]} components={COMPONENTS}>
          {text}
        </Markdown>
      </div>
    </DocsPlace.Provider>
  )
}
