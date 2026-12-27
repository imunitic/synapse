// A TypeDoc plugin for the API reference of the documentation site: the `//` comment a file starts
// with is the text of its module. TypeDoc alone takes a file's comment only where it has a
// `@module` tag.

import { readFileSync } from 'node:fs'
import { Comment, Converter, ReflectionKind, type Application, type Context } from 'typedoc'

// The text of the `//` lines a file starts with.
function leadingComment(source: string): string {
  const lines: string[] = []
  for (const line of source.split('\n')) {
    const comment = /^\/\/(?!\/) ?(.*)$/.exec(line.trimEnd())
    if (!comment) break
    lines.push(comment[1]!)
  }
  return lines.join('\n').trim()
}

export function load(app: Application): void {
  app.converter.on(Converter.EVENT_RESOLVE_BEGIN, (context: Context) => {
    for (const module of context.project.getReflectionsByKind(ReflectionKind.Module)) {
      if (!module.isDeclaration()) continue
      const file = module.sources?.[0]?.fullFileName
      const text = file === undefined ? '' : leadingComment(readFileSync(file, 'utf8'))
      if (text !== '') module.comment = new Comment([{ kind: 'text', text }])
    }
  })
}
