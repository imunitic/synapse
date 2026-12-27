// The documentation built into the app from the repository's docs/ folder: the pages' text, and
// the address of each image they use, by repository path.

import logo from '../../../docs/logo.svg'
import { buildDocs } from './docs.ts'

export { logo as docsLogo }

// From a path as the globs below give it to the one in the repository.
function byRepositoryPath(found: Record<string, unknown>): Record<string, string> {
  return Object.fromEntries(
    Object.entries(found).map(([path, value]) => [path.replace('../../../', ''), value as string]),
  )
}

export const docs = buildDocs(
  byRepositoryPath(
    import.meta.glob(['../../../docs/README.md', '../../../docs/{user,cli}/*.md'], {
      query: '?raw',
      import: 'default',
      eager: true,
    }),
  ),
)

// The diagrams are named one by one: the rest belong to the developer section.
export const docsImages: ReadonlyMap<string, string> = new Map(
  Object.entries(
    byRepositoryPath(
      import.meta.glob(
        [
          '../../../docs/user/img/*.png',
          '../../../docs/diagrams/design-task-workflow.png',
          '../../../docs/diagrams/synapse-overview.png',
        ],
        { query: '?url', import: 'default', eager: true },
      ),
    ),
  ),
)
