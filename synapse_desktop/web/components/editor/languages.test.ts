import { classHighlighter, highlightTree } from '@lezer/highlight'
import { describe, expect, it } from 'vitest'
import { languageOfPath, loadedLanguage, loadLanguage } from './languages.ts'
import type { LanguageId } from './languages.ts'

const names: Record<Exclude<LanguageId, 'plain'>, string[]> = {
  synapse: ['a.synapse'],
  json: ['a.json', 'a.webmanifest'],
  ada: ['a.ada', 'a.adb', 'a.ads', 'a.gpr'],
  python: ['a.py', 'a.pyi', 'a.pyw'],
  cpp: ['a.c', 'a.h', 'a.cc', 'a.cpp', 'a.cxx', 'a.hh', 'a.hpp', 'a.hxx'],
  java: ['a.java'],
  csharp: ['a.cs'],
  javascript: ['a.js', 'a.mjs', 'a.cjs', 'a.jsx'],
  typescript: ['a.ts', 'a.mts', 'a.cts'],
  tsx: ['a.tsx'],
  go: ['a.go'],
  rust: ['a.rs'],
  php: ['a.php', 'a.phtml'],
  sql: ['a.sql'],
  kotlin: ['a.kt', 'a.kts'],
  swift: ['a.swift'],
  ruby: ['a.rb', 'a.rake', 'a.gemspec', 'Gemfile', 'Rakefile'],
  shell: ['a.sh', 'a.bash', 'a.zsh', 'a.ksh'],
  html: ['a.html', 'a.htm'],
  css: ['a.css'],
  yaml: ['a.yaml', 'a.yml'],
  xml: ['a.xml', 'a.svg', 'a.xsd', 'a.xsl', 'a.xslt'],
  markdown: ['a.md', 'a.markdown'],
}

const languages = Object.keys(names) as (keyof typeof names)[]

describe('languageOfPath', () => {
  it.each(Object.entries(names).flatMap(([id, files]) => files.map((file) => [file, id])))(
    '%s is %s, in either case and inside a folder',
    (file, id) => {
      expect(languageOfPath(file)).toBe(id)
      expect(languageOfPath(file.toUpperCase())).toBe(id)
      expect(languageOfPath(`src/v1.py/${file}`)).toBe(id)
    },
  )

  it.each(['a.txt', 'Makefile', 'a', 'src.py/a', 'py', 'a.constructor'])('%s is plain', (file) => {
    expect(languageOfPath(file)).toBe('plain')
  })
})

describe('loadLanguage', () => {
  it.each(languages)('loads %s once, with a parser that reads a whole text', async (id) => {
    expect(loadedLanguage(id)).toBeNull()
    const language = await loadLanguage(id)
    expect(loadedLanguage(id)).toBe(language)
    expect(await loadLanguage(id)).toBe(language)

    const text = 'a = 1\nb = 2\n'
    expect(language.parser?.parse(text).length).toBe(text.length)
  })

  it('gives plain text no parser', async () => {
    expect((await loadLanguage('plain')).parser).toBeNull()
  })
})

describe('Ada', () => {
  // The coloured words of a text, each with its class.
  async function coloured(text: string): Promise<[string, string][]> {
    const { parser } = await loadLanguage('ada')
    const found: [string, string][] = []
    highlightTree(parser!.parse(text), classHighlighter, (from, to, classes) =>
      found.push([text.slice(from, to), classes]),
    )
    return found
  }

  it('tells an attribute from a character', async () => {
    const found = await coloured(
      `if S (S'First) = ''' or C = 'x' then Run (P.all'Access, (A)'Size);`,
    )
    expect(found).toContainEqual([`'First`, 'tok-propertyName'])
    expect(found).toContainEqual([`'''`, 'tok-string'])
    expect(found).toContainEqual([`'x'`, 'tok-string'])
    expect(found).toContainEqual([`'Access`, 'tok-propertyName'])
    expect(found).toContainEqual([`'Size`, 'tok-propertyName'])
  })

  it('colours reserved words in any case, numbers, strings and comments', async () => {
    const found = await coloured('PROCEDURE X is N := 16#FF_0#; -- is it\nS := "a -- b";')
    expect(found).toContainEqual(['PROCEDURE', 'tok-keyword'])
    expect(found).toContainEqual(['16#FF_0#', 'tok-number'])
    expect(found).toContainEqual(['-- is it', 'tok-comment'])
    expect(found).toContainEqual(['"a -- b"', 'tok-string'])
  })
})
