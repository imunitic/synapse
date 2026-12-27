// The side panel of the documentation: its table of contents.

import { Fragment, type Dispatch } from 'react'
import { DOCS_SECTIONS, shownPage } from '../domain/docs.ts'
import { docs } from '../domain/docs-loader.ts'
import type { Action, ShellState } from '../state/state.ts'

// The chapters of the section the documentation's page is in, or of every section on the page
// that is in none. The chapter that shows is marked.
export function DocsPanel({ state, dispatch }: { state: ShellState; dispatch: Dispatch<Action> }) {
  const tab = state.tabs.find((t) => t.id === 'docs')?.page
  const shown = shownPage(docs, tab?.kind === 'docs' ? tab.path : undefined)
  const sections = DOCS_SECTIONS.filter(({ id }) => !shown?.section || id === shown.section)
  return sections.map(({ id, title }) => (
    <Fragment key={id}>
      <div className="panel-header">
        <h2 className="panel-title">{title}</h2>
      </div>
      <nav className="tree docs-chapters" aria-label={title}>
        {docs.chapters[id].map(({ path, title, depth, group }, at) => (
          <Fragment key={path}>
            {group !== undefined && group !== docs.chapters[id][at - 1]?.group && (
              <h3 className="docs-group">{group}</h3>
            )}
            <button
              className="tree-item"
              style={{ paddingLeft: `${0.5 + depth}rem` }}
              aria-current={path === shown?.path ? 'true' : undefined}
              onClick={() => dispatch({ type: 'openPage', page: { kind: 'docs', path } })}
            >
              <span className="tree-name">{title}</span>
            </button>
          </Fragment>
        ))}
      </nav>
    </Fragment>
  ))
}
