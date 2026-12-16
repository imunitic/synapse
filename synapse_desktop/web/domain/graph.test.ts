import { describe, expect, it } from 'vitest'
import { DEVELOP_FEATURE_SHOW } from './fixtures.ts'
import type { MeasureText } from './graph.ts'
import { fitText, layoutGraph, NODE_HEIGHT, NODE_MIN_WIDTH, PIPELINE_ICON_ROOM } from './graph.ts'
import type { PipelineDescription } from './pipelines.ts'

// Eight pixels a character, whatever the kind of text.
const measure: MeasureText = (text) => text.length * 8

const develop = JSON.parse(DEVELOP_FEATURE_SHOW) as PipelineDescription

function pipeline(
  steps: string[],
  edges: [string, string, unknown?, number?][],
): PipelineDescription {
  return {
    format: 'synapse-pipeline-description/v1',
    name: 'P',
    input: null,
    steps: steps.map((name) => ({
      name,
      harness: 'Claude',
      model: null,
      permissions: 'Workspace_Write',
      timeout_seconds: 1800,
      retries: 0,
      outcomes: null,
      role: null,
      assignment: null,
      origins: [],
      data: null,
    })),
    edges: edges.map(([from, to, guard, max], index) => ({
      index,
      from,
      to,
      guard: guard ?? null,
      max_iterations: max ?? null,
    })),
    limits: { default_timeout_seconds: 1800, step_ceiling: 50, runner: 'process' },
  }
}

describe('layoutGraph', () => {
  it('puts the steps of a real pipeline in a row with an arrow between neighbours', () => {
    const graph = layoutGraph(develop, measure)
    expect(graph.nodes.map((n) => n.name)).toEqual(['Develop', 'Test', 'Review'])
    expect(graph.nodes.every((n) => n.y === graph.nodes[0]?.y)).toBe(true)
    expect(graph.nodes[1]!.x).toBeGreaterThan(graph.nodes[0]!.x + graph.nodes[0]!.width)
    expect(graph.flows).toHaveLength(2)
  })

  it('draws a back edge below the row with its guard and bound as the label', () => {
    const graph = layoutGraph(develop, measure)
    const [arc] = graph.arcs
    expect(graph.arcs).toHaveLength(1)
    expect(arc).toMatchObject({ edgeIndex: 0, label: 'Changes_Requested · max 5' })
    expect(arc?.tip.direction).toBe('up')
    expect(arc!.tip.y).toBe(graph.nodes[0]!.y + NODE_HEIGHT)
    expect(graph.height).toBeGreaterThan(graph.nodes[0]!.y + NODE_HEIGHT)
  })

  it('labels an edge bounded by progress with the field it waits to see fall', () => {
    const description = pipeline(['A'], [['A', 'A', { '==': [{ var: 'outcome' }, 'More'] }]])
    description.edges[0]!.while_decreasing = 'remaining'
    expect(layoutGraph(description, measure).arcs[0]).toMatchObject({
      label: 'More · while remaining falls',
    })
  })

  it('adds to the label how many more times an edge may be taken on a yes', () => {
    const description = pipeline(
      ['A', 'B'],
      [['B', 'A', { '==': [{ var: 'outcome' }, 'More'] }, 5]],
    )
    description.edges[0]!.max_extensions = 3
    expect(layoutGraph(description, measure).arcs[0]).toMatchObject({
      label: 'More · max 5 · 3 more on yes',
    })
  })

  it('adds it to an edge bounded by progress alone, and nothing where it is null', () => {
    const description = pipeline(
      ['A'],
      [
        ['A', 'A', { '==': [{ var: 'outcome' }, 'More'] }],
        ['A', 'End', { '==': [{ var: 'outcome' }, 'Done'] }, 2],
      ],
    )
    description.edges[0]!.while_decreasing = 'remaining'
    description.edges[0]!.max_extensions = 2
    description.edges[1]!.max_extensions = null
    expect(layoutGraph(description, measure).arcs.map((arc) => arc.label)).toEqual([
      'More · while remaining falls · 2 more on yes',
      'Done · max 2',
    ])
  })

  it('labels an edge that asks first', () => {
    const description = pipeline(['A'], [['A', 'End', { '==': [{ var: 'outcome' }, 'Blocked'] }]])
    description.edges[0]!.ask = true
    expect(layoutGraph(description, measure).arcs[0]).toMatchObject({
      label: 'Blocked · asks first',
    })
  })

  it('draws a forward edge above the row and makes room for it', () => {
    const graph = layoutGraph(
      pipeline(['A', 'B', 'C'], [['A', 'C', { '==': [{ var: 'outcome' }, 'Skip'] }]]),
      measure,
    )
    const [arc] = graph.arcs
    expect(arc?.tip.direction).toBe('down')
    expect(arc!.labelY).toBeLessThan(graph.nodes[0]!.y)
    expect(graph.nodes[0]!.y).toBeGreaterThan(24)
  })

  it('adds an End marker after the last step when an edge leads to End', () => {
    const graph = layoutGraph(
      pipeline(['A', 'B'], [['A', 'End', { '==': [{ var: 'outcome' }, 'Done'] }]]),
      measure,
    )
    expect(graph.nodes.map((n) => [n.name, n.isEnd])).toEqual([
      ['A', false],
      ['B', false],
      ['End', true],
    ])
    expect(graph.flows).toHaveLength(2)
  })

  it('does not add an End marker when no edge leads to End', () => {
    expect(layoutGraph(develop, measure).nodes.some((n) => n.isEnd)).toBe(false)
  })

  it('stacks arcs of the same direction at different heights', () => {
    const graph = layoutGraph(
      pipeline(
        ['A', 'B', 'C'],
        [
          ['C', 'A'],
          ['C', 'B'],
        ],
      ),
      measure,
    )
    expect(graph.arcs[0]!.labelY).not.toBe(graph.arcs[1]!.labelY)
  })

  it('skips an edge that names a step that does not exist', () => {
    expect(layoutGraph(pipeline(['A'], [['A', 'Nowhere']]), measure).arcs).toEqual([])
  })

  it('has no extra height without arcs', () => {
    const plain = layoutGraph(pipeline(['A', 'B'], []), measure)
    expect(plain.height).toBe(24 + NODE_HEIGHT + 24)
  })

  it('gives a pipeline step its pipeline and room for the icon before its title', () => {
    // A title wide enough that the box is not held at the minimum width.
    const name = 'Build_The_Whole_Task'
    const plain = layoutGraph(pipeline([name], []), measure).nodes[0]!
    const described = pipeline([name], [])
    described.steps[0]!.pipeline = 'Build_Task'
    const runs = layoutGraph(described, measure).nodes[0]!
    expect(plain.pipeline).toBeNull()
    expect(runs.pipeline).toBe('Build_Task')
    expect(runs.width).toBe(plain.width + PIPELINE_ICON_ROOM)
  })

  it('gives a choosing step its choice and the same room for the icon', () => {
    const name = 'Build_The_Whole_Task'
    const choice = {
      cases: [{ when: { '==': [{ var: 'data.kind' }, 'docs'] }, pipeline: 'Docs_Change' }],
      else: 'Full_Feature',
    }
    const toEnd: [string, string, unknown] = [name, 'End', { '==': [{ var: 'outcome' }, 'Done'] }]
    const [plain, plainEnd] = layoutGraph(pipeline([name], [toEnd]), measure).nodes
    const described = pipeline([name], [toEnd])
    described.steps[0]!.choice = choice
    const [chooses, end] = layoutGraph(described, measure).nodes
    expect(plain!.choice).toBeNull()
    expect(plainEnd).toMatchObject({ isEnd: true, choice: null })
    expect(chooses).toMatchObject({ choice, pipeline: null })
    expect(chooses!.width).toBe(plain!.width + PIPELINE_ICON_ROOM)
    expect(end!.choice).toBeNull()
  })

  describe('room for the labels of the arcs', () => {
    const more = { '==': [{ var: 'outcome' }, 'Changes_Requested'] }
    // A label is drawn centred on its place: where it starts and ends along the row.
    const spans = (graph: ReturnType<typeof layoutGraph>) =>
      graph.arcs.map((arc) => ({
        from: arc.labelX - measure(arc.label, 'sub') / 2,
        to: arc.labelX + measure(arc.label, 'sub') / 2,
      }))
    function expectInside(graph: ReturnType<typeof layoutGraph>) {
      for (const span of spans(graph)) {
        expect(span.from).toBeGreaterThan(graph.left)
        expect(span.to).toBeLessThan(graph.left + graph.width)
      }
    }

    it('starts the drawing early enough for a long label on the first step', () => {
      const description = pipeline(['Implement', 'Review'], [['Implement', 'Implement', more, 5]])
      description.edges[0]!.max_extensions = 3
      const graph = layoutGraph(description, measure)
      expect(graph.left).toBeLessThan(0)
      expectInside(graph)
    })

    it('makes the drawing wide enough on both sides of a pipeline of one step', () => {
      const description = pipeline(
        ['Implement'],
        [['Implement', 'Implement', { '==': [{ var: 'outcome' }, 'More_Remaining'] }]],
      )
      description.edges[0]!.while_decreasing = 'remaining'
      description.edges[0]!.max_extensions = 2
      expectInside(layoutGraph(description, measure))
    })

    it('makes the drawing wide enough for a long label on the last step', () => {
      const description = pipeline(['Implement', 'Review'], [['Review', 'Review', more, 5]])
      description.edges[0]!.max_extensions = 3
      const graph = layoutGraph(description, measure)
      expect(graph.left).toBe(0)
      expectInside(graph)
    })

    it('says how many times a run has taken an edge, and makes room for that too', () => {
      const description = pipeline(
        ['Implement', 'Review'],
        [
          ['Implement', 'Implement', more, 5],
          ['Review', 'Implement', more, 5],
        ],
      )
      const graph = layoutGraph(description, measure, { 0: 4, 1: 0 })
      expect(graph.arcs.map((arc) => arc.label)).toEqual([
        'Changes_Requested · max 5 · taken 4×',
        'Changes_Requested · max 5',
      ])
      expect(graph.left).toBeLessThan(layoutGraph(description, measure).left)
      expectInside(graph)
    })

    it('leaves the drawing as wide as the row when every label fits', () => {
      const graph = layoutGraph(develop, measure)
      const last = graph.nodes[graph.nodes.length - 1]!
      expect(graph.left).toBe(0)
      expect(graph.width).toBe(last.x + last.width + 24)
    })
  })

  describe('the width of a box', () => {
    it('is the minimum for short names', () => {
      const graph = layoutGraph(pipeline(['A', 'Build', 'Test'], []), measure)
      expect(graph.nodes.map((n) => n.width)).toEqual([
        NODE_MIN_WIDTH,
        NODE_MIN_WIDTH,
        NODE_MIN_WIDTH,
      ])
    })

    it('fits a long name, and the next box starts one gap after it', () => {
      const graph = layoutGraph(pipeline(['Performance_Review_And_Signoff', 'Ship'], []), measure)
      const [long, next] = graph.nodes
      // 30 characters at 8 each, and 12 on each side.
      expect(long!.width).toBe(264)
      expect(next!.x).toBe(long!.x + 264 + 56)
    })

    it('fits a long harness under a short name', () => {
      const description = pipeline(['A', 'B'], [])
      description.steps[0]!.harness = 'Performance_Review_And_Signoff'
      const graph = layoutGraph(description, measure)
      expect(graph.nodes[0]!.width).toBe(264)
      expect(graph.nodes[1]!.x).toBe(graph.nodes[0]!.x + 264 + 56)
    })

    it('gives the End marker the minimum width', () => {
      const graph = layoutGraph(
        pipeline(['A'], [['A', 'End', { '==': [{ var: 'outcome' }, 'Done'] }]]),
        () => 1000,
      )
      expect(graph.nodes[1]).toMatchObject({ isEnd: true, width: NODE_MIN_WIDTH })
    })

    it('runs every arrow from the right edge of one box to the left edge of the next', () => {
      const graph = layoutGraph(
        pipeline(['Plan', 'Performance_Review_And_Signoff', 'Ship'], []),
        measure,
      )
      graph.flows.forEach((flow, i) => {
        const left = graph.nodes[i]!
        expect(flow.x1).toBe(left.x + left.width)
        expect(flow.x2).toBe(graph.nodes[i + 1]!.x)
      })
    })

    it('makes the diagram as wide as the right edge of the last box and the margin', () => {
      const graph = layoutGraph(
        pipeline(['Plan', 'Performance_Review_And_Signoff', 'Ship'], []),
        measure,
      )
      const last = graph.nodes[graph.nodes.length - 1]!
      expect(graph.width).toBe(last.x + last.width + 24)
    })
  })

  describe('handlers', () => {
    // Build and Test in the step row, Diagnose and Notify handlers: Diagnose is Build's own,
    // Notify the pipeline's. Diagnose leads back to Build.
    function withHandlers(onFail: string | null = 'Diagnose'): PipelineDescription {
      const description = pipeline(
        ['Build', 'Diagnose', 'Test', 'Notify'],
        [
          ['Diagnose', 'Build', { '==': [{ var: 'outcome' }, 'Fixed'] }, 2],
          ['Notify', 'End'],
        ],
      )
      description.on_fail = 'Notify'
      const step = (name: string) => description.steps.find((s) => s.name === name)!
      step('Build').on_fail = onFail
      step('Diagnose').handler = true
      step('Notify').handler = true
      return description
    }
    const node = (graph: ReturnType<typeof layoutGraph>, name: string) =>
      graph.nodes.find((n) => n.name === name)!

    it('puts a handler in a second row below the steps, in declared order, without a flow', () => {
      const graph = layoutGraph(withHandlers(), measure)
      const build = node(graph, 'Build')
      expect(node(graph, 'Test').y).toBe(build.y)
      expect(node(graph, 'Test').x).toBeGreaterThan(build.x)
      expect(node(graph, 'End').y).toBe(build.y)
      expect(node(graph, 'Diagnose')).toMatchObject({ handler: true, x: build.x })
      expect(node(graph, 'Diagnose').y).toBeGreaterThan(build.y + NODE_HEIGHT)
      expect(node(graph, 'Notify').y).toBe(node(graph, 'Diagnose').y)
      expect(node(graph, 'Notify').x).toBeGreaterThan(node(graph, 'Diagnose').x)
      expect(node(graph, 'Build').handler).toBe(false)
      // Build to Test and Test to End: none to or from a handler.
      expect(graph.flows).toHaveLength(2)
      expect(graph.flows.every((f) => f.y === build.y + NODE_HEIGHT / 2)).toBe(true)
      expect(graph.height).toBe(node(graph, 'Diagnose').y + NODE_HEIGHT + 24)
    })

    it('draws an edge out of a handler from the top of its box up to its step', () => {
      const graph = layoutGraph(withHandlers(), measure)
      const arc = graph.arcs.find((a) => a.edgeIndex === 0)!
      const [, , start] = arc.path.split(' ').map(Number)
      expect(start).toBe(node(graph, 'Diagnose').y)
      expect(arc.tip).toMatchObject({ y: node(graph, 'Build').y + NODE_HEIGHT, direction: 'up' })
    })

    it('joins a step to the handler its own on_fail names with one catch line', () => {
      const graph = layoutGraph(withHandlers(), measure)
      expect(graph.catches).toHaveLength(1)
      expect(graph.catches[0]).toMatchObject({
        from: 'Build',
        to: 'Diagnose',
        y1: node(graph, 'Build').y + NODE_HEIGHT,
        y2: node(graph, 'Diagnose').y,
        taken: false,
      })
    })

    it('marks the catch line taken when the run says the handler caught the step', () => {
      const graph = layoutGraph(withHandlers(), measure, {}, { Build: 'Diagnose' })
      expect(graph.catches[0]?.taken).toBe(true)
    })

    it('draws no catch line for on_fail continue', () => {
      expect(layoutGraph(withHandlers('continue'), measure).catches).toEqual([])
    })

    it("marks the pipeline's handler as catching all, and no other step", () => {
      const graph = layoutGraph(withHandlers(), measure)
      expect(graph.nodes.filter((n) => n.catchesAll).map((n) => n.name)).toEqual(['Notify'])
    })

    it('has no handler row and no catch lines without handlers', () => {
      const graph = layoutGraph(develop, measure)
      expect(graph.nodes.every((n) => !n.handler && !n.catchesAll)).toBe(true)
      expect(graph.catches).toEqual([])
    })
  })

  describe('a pipeline with several loops', () => {
    const when = (outcome: string) => ({ '==': [{ var: 'outcome' }, outcome] })
    // The same pipeline, with the second step under another name.
    function shipNamed(implement: string): PipelineDescription {
      return pipeline(
        ['Plan', implement, 'Test', 'Review', 'Document', 'Release'],
        [
          ['Plan', 'End', when('Rejected')],
          ['Test', implement, when('Failing'), 3],
          ['Test', 'Document', when('Skip_Review')],
          ['Review', implement, when('Changes_Requested'), 5],
          ['Review', 'Plan', when('Redesign'), 2],
        ],
      )
    }
    const ship = layoutGraph(shipNamed('Implement'), measure)
    const arc = (label: string) => ship.arcs.find((a) => a.label.startsWith(label))!
    // The path of an arc is `M <x> <y> V <y> H <x> V <y>`.
    // The three straight pieces of an arc, from its path.
    function segments(path: string) {
      const [, x1, top, , y, , x2] = path.split(' ').map(Number)
      return [
        { x1: x1!, y1: top!, x2: x1!, y2: y! },
        { x1: x1!, y1: y!, x2: x2!, y2: y! },
        { x1: x2!, y1: y!, x2: x2!, y2: top! },
      ]
    }
    // Pairs of arcs where a vertical piece of one passes through a horizontal
    // piece of the other.
    function crossings(arcs: typeof ship.arcs): string[] {
      const found: string[] = []
      for (const a of arcs) {
        for (const b of arcs) {
          if (a === b) continue
          for (const v of segments(a.path).filter((s) => s.x1 === s.x2)) {
            for (const h of segments(b.path).filter((s) => s.y1 === s.y2)) {
              const inX = v.x1 > Math.min(h.x1, h.x2) && v.x1 < Math.max(h.x1, h.x2)
              const inY = h.y1 > Math.min(v.y1, v.y2) && h.y1 < Math.max(v.y1, v.y2)
              if (inX && inY) found.push(`${a.label} crosses ${b.label}`)
            }
          }
        }
      }
      return found
    }
    const startX = (label: string) => Number(arc(label).path.split(' ')[1])
    const endX = (label: string) => Number(arc(label).path.split(' ')[6])

    it('puts a shorter arc closer to the row than a longer one, so that they nest', () => {
      // Below the row, closer is smaller; above it, closer is larger.
      expect(arc('Failing').labelY).toBeLessThan(arc('Changes_Requested').labelY)
      expect(arc('Changes_Requested').labelY).toBeLessThan(arc('Redesign').labelY)
      expect(arc('Skip_Review').labelY).toBeGreaterThan(arc('Rejected').labelY)
    })

    it('does not run two arcs out of the same step along the same line', () => {
      expect(startX('Changes_Requested')).not.toBe(startX('Redesign'))
      expect(endX('Failing')).not.toBe(endX('Changes_Requested'))
    })

    it('lets no two arcs cross', () => {
      expect(crossings(ship.arcs)).toEqual([])
    })

    it('draws every edge once', () => {
      expect(ship.arcs).toHaveLength(5)
      expect(new Set(ship.arcs.map((a) => a.edgeIndex)).size).toBe(5)
    })

    it('keeps the arcs apart and on their boxes when one box is wider', () => {
      const description = shipNamed('Implement_The_Plan_Step_By_One')
      const wide = layoutGraph(description, measure)
      expect(wide.nodes[1]!.width).toBeGreaterThan(150)
      expect(crossings(wide.arcs)).toEqual([])
      const box = (name: string) => wide.nodes.find((n) => n.name === name)!
      for (const a of wide.arcs) {
        const edge = description.edges[a.edgeIndex]!
        const [, x1, , , , , x2] = a.path.split(' ').map(Number)
        for (const [name, x] of [
          [edge.from, x1!],
          [edge.to, x2!],
        ] as const) {
          expect(x).toBeGreaterThan(box(name).x)
          expect(x).toBeLessThan(box(name).x + box(name).width)
        }
      }
    })
  })
})

describe('fitText', () => {
  it('keeps a text that fits', () => {
    expect(fitText('on Review', 72, measure)).toBe('on Review')
  })

  it('cuts a text that does not fit, with an ellipsis that fits too', () => {
    const cut = fitText('on Wait_One · step 1', 80, measure)
    expect(cut).toBe('on Wait_O…')
    expect(measure(cut, 'sub')).toBeLessThanOrEqual(80)
  })

  it('drops the space before the ellipsis', () => {
    expect(fitText('on Wait_One', 32, measure)).toBe('on…')
  })

  it('gives the ellipsis alone when nothing else fits', () => {
    expect(fitText('anything', 4, measure)).toBe('…')
  })
})
