// Gives the headings of a documentation page the ids the documentation site gives them, and makes
// each heading a link to itself, unless it holds a link already.

import { headingIds } from '../domain/docs.ts'

// The parts of the tree the Markdown is turned into that are looked at here.
interface Node {
  type: string
  tagName?: string
  value?: string
  properties?: Record<string, unknown>
  children?: Node[]
}

function textOf(node: Node): string {
  return node.type === 'text' ? (node.value ?? '') : (node.children ?? []).map(textOf).join('')
}

function hasLink(node: Node): boolean {
  return node.tagName === 'a' || (node.children ?? []).some(hasLink)
}

// The rehype plugin that sets the headings' ids and self-links.
export function docsAnchors() {
  return (tree: Node) => {
    const idOf = headingIds()
    const visit = (node: Node) => {
      if (/^h[1-6]$/.test(node.tagName ?? '')) {
        const id = idOf(textOf(node))
        node.properties = { ...node.properties, id }
        if (!hasLink(node)) {
          node.children = [
            {
              type: 'element',
              tagName: 'a',
              properties: { href: `#${id}`, className: ['docs-anchor'] },
              children: node.children ?? [],
            },
          ]
        }
        return
      }
      node.children?.forEach(visit)
    }
    visit(tree)
  }
}
