// The languages a text is coloured in, chosen by the name of its file. Each language's package is
// in a chunk of its own, loaded when a text of it is first shown.

import { StreamLanguage, syntaxHighlighting } from '@codemirror/language'
import type { Language, LanguageSupport, StreamParser } from '@codemirror/language'
import type { Extension } from '@codemirror/state'
import { classHighlighter } from '@lezer/highlight'

// A language a text can be coloured in; `plain` is none.
export type LanguageId =
  | 'synapse'
  | 'json'
  | 'plain'
  | 'ada'
  | 'python'
  | 'cpp'
  | 'java'
  | 'csharp'
  | 'javascript'
  | 'typescript'
  | 'tsx'
  | 'go'
  | 'rust'
  | 'php'
  | 'sql'
  | 'kotlin'
  | 'swift'
  | 'ruby'
  | 'shell'
  | 'html'
  | 'css'
  | 'yaml'
  | 'xml'
  | 'markdown'

// A language whose package is loaded.
export interface LoadedLanguage {
  // What an editor is given: the language and its colours.
  editor: Extension
  // What reads a text without an editor; null for plain text.
  parser: Language['parser'] | null
}

const extensions: Record<Exclude<LanguageId, 'plain'>, readonly string[]> = {
  synapse: ['synapse'],
  json: ['json', 'webmanifest'],
  ada: ['ada', 'adb', 'ads', 'gpr'],
  python: ['py', 'pyi', 'pyw'],
  cpp: ['c', 'h', 'cc', 'cpp', 'cxx', 'hh', 'hpp', 'hxx'],
  java: ['java'],
  csharp: ['cs'],
  javascript: ['js', 'mjs', 'cjs', 'jsx'],
  typescript: ['ts', 'mts', 'cts'],
  tsx: ['tsx'],
  go: ['go'],
  rust: ['rs'],
  php: ['php', 'phtml'],
  sql: ['sql'],
  kotlin: ['kt', 'kts'],
  swift: ['swift'],
  ruby: ['rb', 'rake', 'gemspec'],
  shell: ['sh', 'bash', 'zsh', 'ksh'],
  html: ['html', 'htm'],
  css: ['css'],
  yaml: ['yaml', 'yml'],
  xml: ['xml', 'svg', 'xsd', 'xsl', 'xslt'],
  markdown: ['md', 'markdown'],
}

const languageOfExtension = new Map(
  Object.entries(extensions).flatMap(([id, names]) =>
    names.map((name) => [name, id as LanguageId] as const),
  ),
)

const languageOfName = new Map<string, LanguageId>([
  ['gemfile', 'ruby'],
  ['rakefile', 'ruby'],
])

// The language of a file by its name or extension; `plain` when neither is known.
export function languageOfPath(path: string): LanguageId {
  const name = path.slice(path.lastIndexOf('/') + 1).toLowerCase()
  const dot = name.lastIndexOf('.')
  const byExtension = dot === -1 ? undefined : languageOfExtension.get(name.slice(dot + 1))
  return languageOfName.get(name) ?? byExtension ?? 'plain'
}

const classColours = syntaxHighlighting(classHighlighter)

function supported(support: LanguageSupport): LoadedLanguage {
  return { editor: [support, classColours], parser: support.language.parser }
}

function streamed<State>(mode: StreamParser<State>): LoadedLanguage {
  const language = StreamLanguage.define(mode)
  return { editor: [language, classColours], parser: language.parser }
}

const loaders: Record<LanguageId, () => Promise<LoadedLanguage>> = {
  plain: () => Promise.resolve({ editor: [], parser: null }),
  synapse: async () => {
    const { synapseHighlight, synapseLanguage } = await import('./synapse-language.ts')
    return { editor: [synapseLanguage, synapseHighlight], parser: synapseLanguage.parser }
  },
  json: async () => {
    const [own, base] = await Promise.all([
      import('./json-language.ts'),
      import('@codemirror/lang-json'),
    ])
    return {
      editor: [own.jsonLanguage, own.rainbowBrackets],
      parser: base.jsonLanguage.parser,
    }
  },
  ada: async () => streamed((await import('./ada-language.ts')).ada),
  python: async () => supported((await import('@codemirror/lang-python')).python()),
  cpp: async () => supported((await import('@codemirror/lang-cpp')).cpp()),
  java: async () => supported((await import('@codemirror/lang-java')).java()),
  csharp: async () => streamed((await import('@codemirror/legacy-modes/mode/clike')).csharp),
  javascript: async () =>
    supported((await import('@codemirror/lang-javascript')).javascript({ jsx: true })),
  typescript: async () =>
    supported((await import('@codemirror/lang-javascript')).javascript({ typescript: true })),
  tsx: async () =>
    supported(
      (await import('@codemirror/lang-javascript')).javascript({ jsx: true, typescript: true }),
    ),
  go: async () => supported((await import('@codemirror/lang-go')).go()),
  rust: async () => supported((await import('@codemirror/lang-rust')).rust()),
  php: async () => supported((await import('@codemirror/lang-php')).php()),
  sql: async () => supported((await import('@codemirror/lang-sql')).sql()),
  kotlin: async () => streamed((await import('@codemirror/legacy-modes/mode/clike')).kotlin),
  swift: async () => streamed((await import('@codemirror/legacy-modes/mode/swift')).swift),
  ruby: async () => streamed((await import('@codemirror/legacy-modes/mode/ruby')).ruby),
  shell: async () => streamed((await import('@codemirror/legacy-modes/mode/shell')).shell),
  html: async () => supported((await import('@codemirror/lang-html')).html()),
  css: async () => supported((await import('@codemirror/lang-css')).css()),
  yaml: async () => supported((await import('@codemirror/lang-yaml')).yaml()),
  xml: async () => supported((await import('@codemirror/lang-xml')).xml()),
  markdown: async () => supported((await import('@codemirror/lang-markdown')).markdown()),
}

const loading = new Map<LanguageId, Promise<LoadedLanguage>>()
const loaded = new Map<LanguageId, LoadedLanguage>()

async function load(id: LanguageId): Promise<LoadedLanguage> {
  try {
    const language = await loaders[id]()
    loaded.set(id, language)
    return language
  } catch (error) {
    // Forgotten, so that the next text of the language tries again.
    loading.delete(id)
    throw error
  }
}

// Loads a language's package once; a load that fails is tried again the next time.
export function loadLanguage(id: LanguageId): Promise<LoadedLanguage> {
  const started = loading.get(id) ?? load(id)
  loading.set(id, started)
  return started
}

// The language when it has been loaded already, so that an editor starts with its colours.
export function loadedLanguage(id: LanguageId): LoadedLanguage | null {
  return loaded.get(id) ?? null
}
