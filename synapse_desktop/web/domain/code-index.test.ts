import { describe, expect, it } from 'vitest'
import type { CliResult, Transport } from '../../shared/transport.ts'
import {
  areasAbove,
  askText,
  childrenOf,
  find,
  loadChildren,
  loadMap,
  sites,
  type AreaNode,
  type CodeArea,
  type CodeCluster,
  type ClusterNode,
} from './code-index.ts'
import { fakeTransport } from './fake-transport.ts'

const NAMESPACE = 'shop@main'

function answering(result: Partial<CliResult>): { transport: Transport; calls: unknown[][] } {
  const calls: unknown[][] = []
  const transport = fakeTransport({
    files: {},
    paths: { definitionDirs: [], recordsDir: null },
    cli: (...args) => {
      calls.push(args.slice(0, 2))
      return { code: 0, stdout: '', stderr: '', ...result }
    },
  })
  return { transport, calls }
}

const answeringJson = (value: unknown) => answering({ stdout: `${JSON.stringify(value)}\n` })

const area = (key: string, more: Partial<CodeArea> = {}): CodeArea => ({
  key,
  name: key === '' ? '(root)' : key,
  folder: key,
  parent: '',
  cluster_count: 1,
  file_count: 2,
  words: [],
  entry_symbols: [],
  uses: [],
  ...more,
})

const cluster = (key: string, more: Partial<CodeCluster> = {}): CodeCluster => ({
  key,
  name: key === '' ? '(root)' : key,
  folder: key,
  area: key,
  file_count: 2,
  words: [],
  entry_symbols: [],
  uses: [],
  ...more,
})

const areaNode = (key: string): AreaNode => ({ kind: 'area', ...area(key) })
const clusterNode = (key: string): ClusterNode => ({ kind: 'cluster', ...cluster(key) })

describe('loadMap', () => {
  it('reads the areas at the top level, ignoring members it does not know', async () => {
    const { transport, calls } = answeringJson({
      repo: 'shop',
      branch: 'main',
      built: 'today',
      areas: [{ ...area('web', { words: ['cart'] }), sub_areas: ['web/cart'] }],
    })
    expect(await loadMap(transport, NAMESPACE)).toEqual({
      repo: 'shop',
      branch: 'main',
      areas: [area('web', { words: ['cart'] })],
    })
    expect(calls).toEqual([['synapse', ['index', 'map', '--json', '--namespace', NAMESPACE]]])
  })
})

describe('loadChildren', () => {
  it('asks for an area by its key', async () => {
    const { transport, calls } = answeringJson({ ...area('web'), areas: [area('web/cart')] })
    expect(await loadChildren(transport, NAMESPACE, areaNode('web'))).toEqual([
      areaNode('web/cart'),
    ])
    expect(calls).toEqual([
      ['synapse', ['index', 'show', 'web', '--json', '--namespace', NAMESPACE]],
    ])
  })

  it('asks for a cluster as a cluster, since an area can have the same key', async () => {
    const { transport, calls } = answeringJson({
      ...cluster('web'),
      files: ['web/a.ts'],
      reading_set: [],
    })
    expect(await loadChildren(transport, NAMESPACE, clusterNode('web'))).toEqual([
      { kind: 'file', path: 'web/a.ts', readFirst: false },
    ])
    expect(calls).toEqual([
      ['synapse', ['index', 'show', 'web', '--cluster', '--json', '--namespace', NAMESPACE]],
    ])
  })

  it('names the area and the cluster of the top folder, whose key is empty', async () => {
    const ofArea = answeringJson({ ...area(''), clusters: [cluster('')] })
    expect(await loadChildren(ofArea.transport, NAMESPACE, areaNode(''))).toEqual([clusterNode('')])
    expect(ofArea.calls).toEqual([
      ['synapse', ['index', 'show', '(root)', '--json', '--namespace', NAMESPACE]],
    ])
    const ofCluster = answeringJson({ ...cluster(''), files: ['a.ts'], reading_set: [] })
    await loadChildren(ofCluster.transport, NAMESPACE, clusterNode(''))
    expect(ofCluster.calls).toEqual([
      ['synapse', ['index', 'show', '.', '--cluster', '--json', '--namespace', NAMESPACE]],
    ])
  })
})

describe('areasAbove', () => {
  // Answers `index show` of these areas, by key, with the area each is in.
  const within = (parents: Record<string, string>) => {
    const shown: string[] = []
    const transport = fakeTransport({
      files: {},
      paths: { definitionDirs: [], recordsDir: null },
      cli: (_binary, args) => {
        const key = args[2] ?? ''
        shown.push(key)
        return { code: 0, stdout: JSON.stringify(area(key, { parent: parents[key] })), stderr: '' }
      },
    })
    return { transport, shown }
  }

  it('gives the areas of a cluster, from the top level down', async () => {
    const { transport, shown } = within({ web: '', 'web/cart': 'web' })
    const node: ClusterNode = { kind: 'cluster', ...cluster('web/cart#a', { area: 'web/cart' }) }
    expect(await areasAbove(transport, NAMESPACE, node)).toEqual(['web', 'web/cart'])
    expect(shown).toEqual(['web/cart', 'web'])
  })

  it('gives the areas a sub-area is in, without itself', async () => {
    const { transport } = within({ web: '' })
    const node: AreaNode = { kind: 'area', ...area('web/cart', { parent: 'web' }) }
    expect(await areasAbove(transport, NAMESPACE, node)).toEqual(['web'])
  })

  it('reads nothing for an area at the top level or a cluster of the top folder', async () => {
    const { transport, shown } = within({})
    const top: AreaNode = { kind: 'area', ...area('web', { parent: '' }) }
    expect(await areasAbove(transport, NAMESPACE, top)).toEqual([])
    const node: ClusterNode = { kind: 'cluster', ...cluster('', { area: '' }) }
    expect(await areasAbove(transport, NAMESPACE, node)).toEqual([''])
    expect(shown).toEqual([])
  })
})

describe('childrenOf', () => {
  it('gives the sub-areas of an area that has any', () => {
    const shown = {
      kind: 'area' as const,
      areas: [area('web/cart'), area('web/pay')],
      clusters: [cluster('web/cart')],
    }
    expect(childrenOf(shown)).toEqual([areaNode('web/cart'), areaNode('web/pay')])
  })

  it('gives the clusters of an area without sub-areas', () => {
    const shown = { kind: 'area' as const, areas: [], clusters: [cluster('web#a'), cluster('web')] }
    expect(childrenOf(shown)).toEqual([clusterNode('web#a'), clusterNode('web')])
  })

  it('gives the files to read first in their order, then the others by path, none twice', () => {
    const shown = {
      kind: 'cluster' as const,
      files: ['web/d.ts', 'web/a.ts', 'web/c.ts', 'web/b.ts'],
      reading_set: ['web/c.ts', 'web/b.ts'],
    }
    expect(childrenOf(shown)).toEqual([
      { kind: 'file', path: 'web/c.ts', readFirst: true },
      { kind: 'file', path: 'web/b.ts', readFirst: true },
      { kind: 'file', path: 'web/a.ts', readFirst: false },
      { kind: 'file', path: 'web/d.ts', readFirst: false },
    ])
  })
})

describe('find', () => {
  it('asks for 50 hits and gives them with what the limit left out', async () => {
    const hits = {
      files: [
        { path: 'web/cart.ts', cluster: 'web', cluster_name: 'web', area: 'web', area_name: 'web' },
      ],
      areas: [area('web/cart')],
      clusters: [cluster('web/cart')],
      more: { files: true, areas: false, clusters: false },
    }
    const { transport, calls } = answeringJson({ repo: 'shop', branch: 'main', ...hits })
    expect(await find(transport, NAMESPACE, 'my cart')).toEqual(hits)
    expect(calls).toEqual([
      [
        'synapse',
        ['index', 'find', 'my cart', '--limit', '50', '--json', '--namespace', NAMESPACE],
      ],
    ])
  })
})

describe('sites', () => {
  const answer = {
    name: 'pay',
    rows: [
      {
        role: 'def',
        kind: 'function',
        path: 'web/pay.ts',
        line: 4,
        text: 'function pay() {',
        cluster: '',
        cluster_name: '',
        area: '',
        area_name: '',
      },
    ],
    more: false,
    symbols: true,
  }

  it('asks for the definitions of a name', async () => {
    const { transport, calls } = answeringJson(answer)
    expect(await sites(transport, NAMESPACE, 'pay', 'defs')).toEqual(answer)
    expect(calls).toEqual([
      [
        'synapse',
        ['callers', 'pay', '--defs', '--json', '--limit', '200', '--namespace', NAMESPACE],
      ],
    ])
  })

  it('asks for the calls of a name', async () => {
    const { transport, calls } = answeringJson({ ...answer, rows: [] })
    await sites(transport, NAMESPACE, 'pay', 'calls')
    expect(calls).toEqual([
      ['synapse', ['callers', 'pay', '--json', '--limit', '200', '--namespace', NAMESPACE]],
    ])
  })
})

describe('a text that starts with a hyphen', () => {
  it('is refused before any command runs, with what to change', async () => {
    const { transport, calls } = answeringJson({})
    const why = "A search cannot start with '-'."
    await expect(find(transport, NAMESPACE, '-tests')).rejects.toThrow(why)
    await expect(sites(transport, NAMESPACE, '-pay', 'defs')).rejects.toThrow(why)
    await expect(sites(transport, NAMESPACE, '-pay', 'calls')).rejects.toThrow(why)
    expect(calls).toEqual([])
  })
})

describe('a command that does not answer as expected', () => {
  it('rejects with the last line of the error', async () => {
    const { transport } = answering({ code: 1, stderr: 'a warning\nsynapse-index: no index\n\n' })
    await expect(loadMap(transport, NAMESPACE)).rejects.toThrow(/^synapse-index: no index$/)
  })

  it('names the command when it fails without a word', async () => {
    const { transport } = answering({ code: 2 })
    await expect(find(transport, NAMESPACE, 'cart')).rejects.toThrow('index find failed')
  })

  it('rejects text that is not JSON', async () => {
    const { transport } = answering({ stdout: 'web -- web/' })
    await expect(loadMap(transport, NAMESPACE)).rejects.toThrow('index map did not answer JSON')
  })

  it('rejects a cluster where an area was asked for', async () => {
    const { transport } = answeringJson({ ...cluster(''), files: ['a.ts'], reading_set: [] })
    await expect(loadChildren(transport, NAMESPACE, areaNode(''))).rejects.toThrow(
      'index show answered a form this app does not know',
    )
  })

  it('rejects JSON of another form', async () => {
    const { transport } = answeringJson({ rows: 'none' })
    await expect(sites(transport, NAMESPACE, 'pay', 'calls')).rejects.toThrow(
      'callers answered a form this app does not know',
    )
  })
})

describe('askText', () => {
  const own = { own: true } as const
  const added = { own: false, root: '/work/shop', namespace: NAMESPACE } as const

  it.each([
    [{ kind: 'file', path: 'web/pay.ts' }, 'web/pay.ts', '/work/shop/web/pay.ts'],
    [{ kind: 'place', path: 'web/pay.ts', line: 4 }, 'web/pay.ts:4', '/work/shop/web/pay.ts:4'],
    [
      { kind: 'symbol', name: 'pay', path: 'web/pay.ts', line: 4 },
      'pay (web/pay.ts:4)',
      'pay (/work/shop/web/pay.ts:4)',
    ],
    [
      { kind: 'area', key: 'web', folder: 'web' },
      "Explain the area web: what it does and how it is used. Start with: synapse index show 'web'",
      "Explain the area /work/shop/web: what it does and how it is used. Start with: synapse index show 'web' --namespace 'shop@main'",
    ],
    [
      { kind: 'cluster', key: 'web#pay', folder: 'web' },
      "Explain the area web: what it does and how it is used. Start with: synapse index show 'web#pay' --cluster",
      "Explain the area /work/shop/web: what it does and how it is used. Start with: synapse index show 'web#pay' --cluster --namespace 'shop@main'",
    ],
    [
      { kind: 'area', key: '', folder: '' },
      "Explain the area (root): what it does and how it is used. Start with: synapse index show '(root)'",
      "Explain the area /work/shop: what it does and how it is used. Start with: synapse index show '(root)' --namespace 'shop@main'",
    ],
    [
      { kind: 'cluster', key: '', folder: '' },
      "Explain the area (root): what it does and how it is used. Start with: synapse index show '.' --cluster",
      "Explain the area /work/shop: what it does and how it is used. Start with: synapse index show '.' --cluster --namespace 'shop@main'",
    ],
  ] as const)('asks about %o', (target, inOwn, inAdded) => {
    expect(askText(target, own)).toBe(inOwn)
    expect(askText(target, added)).toBe(inAdded)
  })

  it('leaves out a line the index does not know', () => {
    expect(askText({ kind: 'place', path: 'web/pay.ts', line: 0 }, own)).toBe('web/pay.ts')
  })

  it('names a cluster with files in several folders by its key', () => {
    expect(askText({ kind: 'cluster', key: 'web/pay#card', folder: '' }, own)).toContain(
      'Explain the area web/pay: ',
    )
  })

  it('quotes a key for the shell', () => {
    expect(askText({ kind: 'area', key: "it's", folder: "it's" }, own)).toContain(
      "synapse index show 'it'\\''s'",
    )
  })
})
