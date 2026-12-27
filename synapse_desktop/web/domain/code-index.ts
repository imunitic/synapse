// The code index of a repository, as `synapse index` and `synapse callers` give it: its areas, their
// clusters and the files of each, a search over them, the places a name is defined and called, and
// the question about one of these that goes into an agent's prompt. Everything here only reads.

import { z } from 'zod'
import type { Transport } from '../../shared/transport.ts'

// The most hits asked for: of files, areas and clusters each, and of the places of a name.
export const FIND_LIMIT = 50
export const SITES_LIMIT = 200

const areaSchema = z.object({
  // The folder, or the key of the cluster it stands for; '' for the repository's top folder.
  key: z.string(),
  name: z.string(),
  folder: z.string(),
  // The key of the area it is in, '' at the top level.
  parent: z.string(),
  cluster_count: z.number(),
  file_count: z.number(),
  words: z.array(z.string()),
  entry_symbols: z.array(z.string()),
  // The keys of other areas.
  uses: z.array(z.string()),
})

const clusterSchema = z.object({
  key: z.string(),
  name: z.string(),
  // The deepest folder that holds all its files, which can be '' for a cluster that has its tests
  // elsewhere.
  folder: z.string(),
  // The key of the deepest area it is in.
  area: z.string(),
  file_count: z.number(),
  words: z.array(z.string()),
  entry_symbols: z.array(z.string()),
  uses: z.array(z.string()),
})

const mapSchema = z.object({
  repo: z.string(),
  branch: z.string(),
  areas: z.array(areaSchema),
})

// An area has `areas` when it has sub-areas, else `clusters`. An answer with neither is no area.
const shownAreaSchema = z.union([
  z.object({ areas: z.array(areaSchema), clusters: z.array(clusterSchema).default([]) }),
  z.object({ areas: z.array(areaSchema).default([]), clusters: z.array(clusterSchema) }),
])

const parentSchema = z.object({ parent: z.string() })

const shownClusterSchema = z.object({
  files: z.array(z.string()),
  // The files to read first, in that order.
  reading_set: z.array(z.string()),
})

const findSchema = z.object({
  files: z.array(
    z.object({
      path: z.string(),
      cluster: z.string(),
      cluster_name: z.string(),
      area: z.string(),
      area_name: z.string(),
    }),
  ),
  areas: z.array(areaSchema),
  clusters: z.array(clusterSchema),
  // Whether the limit left any out.
  more: z.object({ files: z.boolean(), areas: z.boolean(), clusters: z.boolean() }),
})

const sitesSchema = z.object({
  name: z.string(),
  rows: z.array(
    z.object({
      role: z.enum(['def', 'ref']),
      kind: z.string(),
      path: z.string(),
      // 0 when the index does not know the line.
      line: z.number(),
      text: z.string(),
      // These four are '' for a file that no cluster holds.
      cluster: z.string(),
      cluster_name: z.string(),
      area: z.string(),
      area_name: z.string(),
    }),
  ),
  more: z.boolean(),
  // Whether the index knows any symbol, whatever the name. None means that no file of the
  // repository is in a language with a grammar.
  symbols: z.boolean(),
})

// An area of the code index.
export type CodeArea = z.infer<typeof areaSchema>
// A cluster of files.
export type CodeCluster = z.infer<typeof clusterSchema>
// The top level of the code index of a repository.
export type CodeMap = z.infer<typeof mapSchema>
// What a search of the index finds: files, areas and clusters.
export type CodeHits = z.infer<typeof findSchema>
// The places a name is defined or called at.
export type CodeSites = z.infer<typeof sitesSchema>
// One such place.
export type CodeSite = CodeSites['rows'][number]

// An area as a row of the tree.
export type AreaNode = { kind: 'area' } & CodeArea
// A cluster as a row of the tree.
export type ClusterNode = { kind: 'cluster' } & CodeCluster
// A file as a row of the tree.
export interface FileNode {
  kind: 'file'
  path: string
  readFirst: boolean
}
// Any row of the tree.
export type CodeNode = AreaNode | ClusterNode | FileNode

// What `index show` says an area or a cluster holds.
export type Shown =
  | ({ kind: 'area' } & z.infer<typeof shownAreaSchema>)
  | ({ kind: 'cluster' } & z.infer<typeof shownClusterSchema>)

// Runs one command of `synapse` and reads its JSON. Throws when it cannot be run, with the last line
// it wrote as an error when it fails, or when it answers in a form this app does not know.
async function read<T>(transport: Transport, args: string[], schema: z.ZodType<T>): Promise<T> {
  const command = args[0] === 'index' ? `index ${args[1]}` : args[0]
  const result = await transport.cli('synapse', args)
  if (result.code !== 0) {
    const said = result.stderr.trim().split('\n').at(-1)?.trim()
    throw new Error(said === undefined || said === '' ? `${command} failed` : said)
  }
  let json: unknown
  try {
    json = JSON.parse(result.stdout)
  } catch {
    throw new Error(`${command} did not answer JSON`)
  }
  const parsed = schema.safeParse(json)
  if (!parsed.success) throw new Error(`${command} answered a form this app does not know`)
  return parsed.data
}

// The areas at the top level.
export function loadMap(transport: Transport, namespace: string): Promise<CodeMap> {
  return read(transport, ['index', 'map', '--json', '--namespace', namespace], mapSchema)
}

// What `index show` takes for an area and for a cluster. The key of the top folder is empty, which
// is no argument, so it has a name of its own.
function areaArgument(key: string): string {
  return key === '' ? '(root)' : key
}

function clusterArgument(key: string): string {
  return key === '' ? '.' : key
}

// The rows under an area or a cluster.
export async function loadChildren(
  transport: Transport,
  namespace: string,
  node: AreaNode | ClusterNode,
): Promise<CodeNode[]> {
  const inNamespace = ['--json', '--namespace', namespace]
  if (node.kind === 'area') {
    const args = ['index', 'show', areaArgument(node.key), ...inNamespace]
    return childrenOf({ kind: 'area', ...(await read(transport, args, shownAreaSchema)) })
  }
  const args = ['index', 'show', clusterArgument(node.key), '--cluster', ...inNamespace]
  return childrenOf({ kind: 'cluster', ...(await read(transport, args, shownClusterSchema)) })
}

// The sub-areas of an area, or its clusters when it has none; the files of a cluster, the ones to
// read first before the others, which are in path order.
export function childrenOf(shown: Shown): CodeNode[] {
  if (shown.kind === 'area') {
    return shown.areas.length > 0
      ? shown.areas.map((area) => ({ kind: 'area', ...area }))
      : shown.clusters.map((cluster) => ({ kind: 'cluster', ...cluster }))
  }
  const first = new Set(shown.reading_set)
  const others = [...new Set(shown.files)].filter((path) => !first.has(path)).sort()
  return [
    ...[...first].map((path): FileNode => ({ kind: 'file', path, readFirst: true })),
    ...others.map((path): FileNode => ({ kind: 'file', path, readFirst: false })),
  ]
}

// The keys of the areas an area or a cluster is in, from the top level down.
export async function areasAbove(
  transport: Transport,
  namespace: string,
  node: AreaNode | ClusterNode,
): Promise<string[]> {
  let key = node.kind === 'area' ? node.parent : node.area
  // An empty key is the top folder's area for a cluster, and no area for the parent of one.
  const above: string[] = node.kind === 'cluster' && key === '' ? [''] : []
  while (key !== '' && !above.includes(key)) {
    above.unshift(key)
    const args = ['index', 'show', areaArgument(key), '--json', '--namespace', namespace]
    key = (await read(transport, args, parentSchema)).parent
  }
  return above
}

// The hosts refuse such a text, which could be a flag, without saying what to change.
function refuseHyphen(text: string) {
  if (text.startsWith('-')) throw new Error("A search cannot start with '-'.")
}

// The files whose path holds the text, and the areas and clusters whose name, folder or words do.
export async function find(
  transport: Transport,
  namespace: string,
  text: string,
): Promise<CodeHits> {
  refuseHyphen(text)
  const limit = ['--limit', String(FIND_LIMIT)]
  return read(
    transport,
    ['index', 'find', text, ...limit, '--json', '--namespace', namespace],
    findSchema,
  )
}

// Where a name is defined, or where it is called.
export async function sites(
  transport: Transport,
  namespace: string,
  name: string,
  which: 'defs' | 'calls',
): Promise<CodeSites> {
  refuseHyphen(name)
  const defs = which === 'defs' ? ['--defs'] : []
  const limit = ['--limit', String(SITES_LIMIT)]
  return read(
    transport,
    ['callers', name, ...defs, '--json', ...limit, '--namespace', namespace],
    sitesSchema,
  )
}

// What the agent is asked about.
export type AskTarget =
  | { kind: 'file'; path: string }
  | { kind: 'place'; path: string; line: number }
  | { kind: 'symbol'; name: string; path: string; line: number }
  | { kind: 'area' | 'cluster'; key: string; folder: string }

// The repository the target is in: the one the session's program works in, where paths from its top
// folder are enough, or another one of the folder bar, which the agent has to be pointed to.
export type AskWhere = { own: true } | { own: false; root: string; namespace: string }

// An argument as a shell takes it, whatever it holds.
function quoted(argument: string): string {
  return `'${argument.replaceAll("'", "'\\''")}'`
}

// The folder a person knows an area or a cluster by: its own, or the one in its key when its files
// are in several. The key of a part of a folder has the part after a '#'.
function folderName(target: { key: string; folder: string }): string {
  return target.folder === '' ? target.key.replace(/#.*$/, '') : target.folder
}

// The text for the prompt, without a line break at its end.
export function askText(target: AskTarget, where: AskWhere): string {
  const pathOf = (path: string) =>
    where.own ? path : [where.root.replace(/[/\\]+$/, ''), path].filter((p) => p !== '').join('/')
  const placeOf = (path: string, line: number) =>
    line > 0 ? `${pathOf(path)}:${line}` : pathOf(path)
  switch (target.kind) {
    case 'file':
      return pathOf(target.path)
    case 'place':
      return placeOf(target.path, target.line)
    case 'symbol':
      return `${target.name} (${placeOf(target.path, target.line)})`
    case 'area':
    case 'cluster': {
      const folder = pathOf(folderName(target))
      const command = [
        'synapse index show',
        quoted(target.kind === 'area' ? areaArgument(target.key) : clusterArgument(target.key)),
        ...(target.kind === 'cluster' ? ['--cluster'] : []),
        ...(where.own ? [] : ['--namespace', quoted(where.namespace)]),
      ].join(' ')
      return `Explain the area ${folder === '' ? '(root)' : folder}: what it does and how it is used. Start with: ${command}`
    }
  }
}
