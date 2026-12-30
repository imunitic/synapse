import { describe, expect, it } from 'vitest'
import {
  initialState,
  openRunTerminal,
  pageId,
  pageTitle,
  reduce,
  sectionOf,
  SETTINGS_SECTIONS,
  startState,
  tabTitle,
  terminalName,
  type Action,
  type Restart,
  type ShellState,
  sidebarOf,
} from './state.ts'

function run(actions: Action[], from: ShellState = initialState): ShellState {
  return actions.reduce(reduce, from)
}

const settings = { kind: 'settings', section: 'general' } as const
const newPipeline = { kind: 'create', definition: 'pipeline' } as const
const newAgent = { kind: 'create', definition: 'agent' } as const

describe('note pages', () => {
  it('are a page for each note, named by its file, opened once', () => {
    const note = { kind: 'note', path: 'designs/p/Talk.md' } as const
    expect(pageId(note)).toBe('note:designs/p/Talk.md')
    expect(pageTitle(note)).toBe('Talk')
    const twice = [note, note, { kind: 'note', path: 'tasks/p/Work.md' } as const].reduce(
      (state, page) => reduce(state, { type: 'openPage', page }),
      initialState,
    )
    expect(twice.tabs.map((t) => t.id)).toEqual(['note:designs/p/Talk.md', 'note:tasks/p/Work.md'])
    expect(twice.activeId).toBe('note:tasks/p/Work.md')
  })

  it('have a section in the rail that shows its panel', () => {
    const state = reduce(initialState, { type: 'selectSection', section: 'vault' })
    expect(state).toMatchObject({ section: 'vault', panelOpen: true })
  })
})

describe('view and report pages', () => {
  it('are a page for each view and each report, named by its id, opened once', () => {
    const view = { kind: 'view', id: 'Ready_Without_Task' } as const
    const report = { kind: 'report', id: 'Status' } as const
    expect(pageId(view)).toBe('view:Ready_Without_Task')
    expect(pageId(report)).toBe('report:Status')
    expect(pageTitle(view)).toBe('Ready_Without_Task')
    expect(pageTitle(report)).toBe('Status')
    // A view and a report may have the same id and still be two pages.
    expect(pageId({ kind: 'view', id: 'Status' })).not.toBe(pageId(report))
    const opened = run([
      { type: 'openPage', page: view },
      { type: 'openPage', page: report },
      { type: 'openPage', page: view },
    ])
    expect(opened.tabs.map((t) => t.id)).toEqual(['view:Ready_Without_Task', 'report:Status'])
    expect(opened.activeId).toBe('view:Ready_Without_Task')
  })

  it('belong to the vault, whose panel they show, and have no sidebar', () => {
    const report = { kind: 'report', id: 'Status' } as const
    expect(sectionOf(report)).toEqual({ section: 'vault' })
    expect(sectionOf({ kind: 'view', id: 'Recently_Updated' })).toEqual({ section: 'vault' })
    expect(run([{ type: 'openPage', page: report }]).section).toBe('vault')
    expect(sidebarOf(report)).toBeNull()
    expect(sidebarOf({ kind: 'view', id: 'Recently_Updated' })).toBeNull()
  })
})

describe('the new view and report pages', () => {
  it('are one tab for each kind, in the vault, named by the kind', () => {
    const view = { kind: 'new-view', view: 'view' } as const
    const report = { kind: 'new-view', view: 'report' } as const
    expect(pageId(view)).toBe('new-view:view')
    expect(pageId(report)).toBe('new-view:report')
    expect(pageTitle(view)).toBe('New view')
    expect(pageTitle(report)).toBe('New report')
    expect(sectionOf(report)).toEqual({ section: 'vault' })
    expect(sidebarOf(view)).toBeNull()
    const opened = run([
      { type: 'openPage', page: view },
      { type: 'openPage', page: report },
      { type: 'openPage', page: view },
    ])
    expect(opened.tabs.map((t) => t.id)).toEqual(['new-view:view', 'new-view:report'])
  })

  it('give way to the page of what was saved', () => {
    const opened = run([
      { type: 'openPage', page: { kind: 'new-view', view: 'view' } },
      {
        type: 'definitionCreated',
        closeId: 'new-view:view',
        page: { kind: 'view', id: 'Open_Tasks' },
      },
    ])
    expect(opened.tabs.map((t) => t.id)).toEqual(['view:Open_Tasks'])
    expect(opened.activeId).toBe('view:Open_Tasks')
  })
})

describe('schema pages', () => {
  it('are a page for each schema, named by its id, opened once, in the vault', () => {
    const task = { kind: 'schema', id: 'vault-task-note/v1' } as const
    const meeting = { kind: 'schema', id: 'meeting-note/v1' } as const
    expect(pageId(task)).toBe('schema:vault-task-note/v1')
    expect(pageTitle(task)).toBe('vault-task-note/v1')
    expect(sectionOf(meeting)).toEqual({ section: 'vault' })
    expect(sidebarOf(meeting)).toBeNull()
    const opened = run([
      { type: 'openPage', page: task },
      { type: 'openPage', page: meeting },
      { type: 'openPage', page: task },
    ])
    expect(opened.tabs.map((t) => t.id)).toEqual([
      'schema:vault-task-note/v1',
      'schema:meeting-note/v1',
    ])
    expect(opened.activeId).toBe('schema:vault-task-note/v1')
    expect(opened.section).toBe('vault')
  })

  it('have one new schema page, in the vault, that gives way to the schema made', () => {
    const page = { kind: 'new-schema' } as const
    expect(pageId(page)).toBe('new-schema')
    expect(pageTitle(page)).toBe('New schema')
    expect(sectionOf(page)).toEqual({ section: 'vault' })
    const twice = run([
      { type: 'openPage', page },
      { type: 'openPage', page },
    ])
    expect(twice.tabs.map((t) => t.id)).toEqual(['new-schema'])
    const made = run(
      [
        {
          type: 'definitionCreated',
          closeId: 'new-schema',
          page: { kind: 'schema', id: 'meeting-note/v1' },
        },
      ],
      twice,
    )
    expect(made.tabs.map((t) => t.id)).toEqual(['schema:meeting-note/v1'])
  })
})

describe('the pages of the brain', () => {
  const lesson = { kind: 'brain-entry', id: 'f-1a2b3c4d', title: 'Water the ferns' } as const
  const stand = { kind: 'brain-entry', id: 'e-5e6f7a8b', title: 'Where it stands' } as const

  it('are a page for each entry, named by its line in the list, opened once', () => {
    expect(pageId(lesson)).toBe('brain-entry:f-1a2b3c4d')
    expect(pageTitle(lesson)).toBe('Water the ferns')
    expect(sidebarOf(lesson)).toBeNull()
    const opened = run([
      { type: 'openPage', page: lesson },
      { type: 'openPage', page: stand },
      { type: 'openPage', page: { ...lesson, title: 'Water the ferns twice' } },
    ])
    expect(opened.tabs.map((t) => t.id)).toEqual([
      'brain-entry:f-1a2b3c4d',
      'brain-entry:e-5e6f7a8b',
    ])
    expect(opened.activeId).toBe('brain-entry:f-1a2b3c4d')
  })

  it('belong to the section Brain, which the panel shows when one is opened', () => {
    expect(sectionOf(lesson)).toEqual({ section: 'brain' })
    expect(run([{ type: 'openPage', page: lesson }]).section).toBe('brain')
  })

  it('have a section in the rail that shows its panel, and hides it when chosen again', () => {
    const shown = run([{ type: 'selectSection', section: 'brain' }])
    expect(shown).toMatchObject({ section: 'brain', panelOpen: true })
    expect(run([{ type: 'selectSection', section: 'brain' }], shown).panelOpen).toBe(false)
  })
})

describe('the map of the brain', () => {
  const map = { kind: 'brain-map' } as const
  const mark = (address: string | null): Action => ({ type: 'markBrainEntry', address })

  it('is one page of the section Brain, opened once', () => {
    expect(pageId(map)).toBe('brain-map')
    expect(pageTitle(map)).toBe('Brain')
    expect(sectionOf(map)).toEqual({ section: 'brain' })
    expect(sidebarOf(map)).toBeNull()
    const opened = run([
      { type: 'openPage', page: map },
      { type: 'openPage', page: settings },
      { type: 'openPage', page: map },
    ])
    expect(opened.tabs.map((t) => t.id)).toEqual(['brain-map', 'settings:general'])
    expect(opened).toMatchObject({ activeId: 'brain-map', section: 'brain' })
  })

  it('has one marked entry at most, and marking opens no tab', () => {
    const opened = run([{ type: 'openPage', page: map }])
    expect(opened.brainMarked).toBeNull()
    const marked = run([mark('f-1a2b3c4d'), mark('stand:shop')], opened)
    expect(marked).toEqual({ ...opened, brainMarked: 'stand:shop' })
    expect(run([mark(null)], marked).brainMarked).toBeNull()
  })

  it('takes its mark with it when its tab is closed, and only then', () => {
    const marked = run([
      { type: 'openPage', page: settings },
      { type: 'openPage', page: map },
      mark('f-1a2b3c4d'),
    ])
    const other = run([{ type: 'closeTab', id: 'settings:general' }], marked)
    expect(other.brainMarked).toBe('f-1a2b3c4d')
    const closed = run([{ type: 'closeTab', id: 'brain-map' }], marked)
    expect(closed.brainMarked).toBeNull()
    expect(closed.tabs.map((t) => t.id)).toEqual(['settings:general'])
  })
})

describe('the personality', () => {
  it('is one page of the section Brain, opened once', () => {
    const page = { kind: 'personality' } as const
    expect(pageId(page)).toBe('personality')
    expect(pageTitle(page)).toBe('Personality')
    expect(sectionOf(page)).toEqual({ section: 'brain' })
    expect(sidebarOf(page)).toBeNull()
    const opened = run([
      { type: 'openPage', page },
      { type: 'openPage', page: settings },
      { type: 'openPage', page },
    ])
    expect(opened.tabs.map((t) => t.id)).toEqual(['personality', 'settings:general'])
    expect(opened).toMatchObject({ activeId: 'personality', section: 'brain' })
  })
})

describe('the new note page', () => {
  it('is one tab, with its own id and title, that opening again does not repeat', () => {
    const page = { kind: 'new-note' } as const
    expect(pageId(page)).toBe('new-note')
    expect(pageTitle(page)).toBe('New note')
    const twice = reduce(reduce(initialState, { type: 'openPage', page }), {
      type: 'openPage',
      page,
    })
    expect(twice.tabs).toHaveLength(1)
  })

  it('is replaced by the note that was written, and the lists are read again', () => {
    const opened = reduce(initialState, { type: 'openPage', page: { kind: 'new-note' } })
    const done = reduce(opened, {
      type: 'definitionCreated',
      closeId: 'new-note',
      page: { kind: 'note', path: 'research/A.md' },
    })
    expect(done.tabs.map((t) => t.id)).toEqual(['note:research/A.md'])
    expect(done.reloadToken).toBe(opened.reloadToken + 1)
  })
})

describe('the new note page of a schema', () => {
  it('is a tab of its own for each schema, apart from the plain new note page', () => {
    const page = { kind: 'new-note', schema: 'meeting-note/v1' } as const
    expect(pageId(page)).toBe('new-note:meeting-note/v1')
    expect(pageTitle(page)).toBe('New meeting-note/v1 note')
    const both = reduce(reduce(initialState, { type: 'openPage', page }), {
      type: 'openPage',
      page: { kind: 'new-note' },
    })
    expect(both.tabs.map((t) => t.id)).toEqual(['new-note:meeting-note/v1', 'new-note'])
    expect(reduce(both, { type: 'openPage', page }).tabs).toHaveLength(2)
    expect(both.section).toBe('vault')
  })
})

describe('a terminal opened for a command', () => {
  it('runs a command in a shell opened for it, with the tab called what it is for', () => {
    const state = reduce(initialState, {
      type: 'openTerminal',
      kind: 'Shell',
      cwd: '',
      id: 'a',
      command: 'npm install -g thing',
      title: 'Install Claude Code',
    })
    expect(state.terminals[0]).toMatchObject({
      kind: 'Shell',
      title: 'Install Claude Code',
      command: 'npm install -g thing',
    })
    // It counts as one of the terminals opened, so the next plain one is numbered after it.
    const plain = reduce(state, { type: 'openTerminal', kind: 'Shell', cwd: '', id: 'b' })
    expect(plain.terminals[1]?.title).toBe('Shell 2')
    expect(plain.terminals[1]).not.toHaveProperty('command')
  })
})

describe('the start', () => {
  it('has the home page open and active, and nothing else', () => {
    expect(startState.tabs).toEqual([{ id: 'home', page: { kind: 'home' } }])
    expect(startState.activeId).toBe('home')
    expect(pageId({ kind: 'home' })).toBe('home')
    expect(pageTitle({ kind: 'home' })).toBe('Home')
  })

  it('opens the home page once', () => {
    const twice = reduce(startState, { type: 'openPage', page: { kind: 'home' } })
    expect(twice.tabs).toHaveLength(1)
  })

  it('cannot close the home page, so that there is always a page to come back to', () => {
    expect(reduce(startState, { type: 'closeTab', id: 'home' })).toBe(startState)
    const more = reduce(startState, { type: 'openPage', page: { kind: 'terminals' } })
    expect(reduce(more, { type: 'closeTab', id: 'home' })).toBe(more)
  })

  it('is the page that shows when the last of the others is closed', () => {
    const state = reduce(reduce(startState, { type: 'openPage', page: { kind: 'terminals' } }), {
      type: 'openPage',
      page: { kind: 'launch' },
    })
    const closed = reduce(reduce(state, { type: 'closeTab', id: 'launch' }), {
      type: 'closeTab',
      id: 'terminals',
    })
    expect(closed.tabs.map((t) => t.id)).toEqual(['home'])
    expect(closed.activeId).toBe('home')
  })
})

describe('side panel', () => {
  it('opens on the definitions section', () => {
    expect(initialState.section).toBe('definitions')
    expect(initialState.panelOpen).toBe(true)
  })

  it('hides when the showing section is chosen again and shows when another is chosen', () => {
    const hidden = run([{ type: 'selectSection', section: 'definitions' }])
    expect(hidden.panelOpen).toBe(false)

    const other = run([{ type: 'selectSection', section: 'executions' }], hidden)
    expect(other).toMatchObject({ section: 'executions', panelOpen: true })
  })

  it('switches section without hiding when the panel is closed', () => {
    const closed = run([{ type: 'togglePanel' }])
    const next = run([{ type: 'selectSection', section: 'definitions' }], closed)
    expect(next.panelOpen).toBe(true)
  })
})

describe('page ids', () => {
  it('keeps a pipeline and an agent of the same name apart', () => {
    const a = {
      kind: 'definition',
      definition: 'pipeline',
      name: 'X',
      path: '/a/X.synapse',
    } as const
    const b = { kind: 'definition', definition: 'agent', name: 'X', path: '/b/X.synapse' } as const
    expect(pageId(a)).not.toBe(pageId(b))
  })

  it('opens an execution once', () => {
    const state = run([
      { type: 'openPage', page: { kind: 'execution', id: 'exec-1' } },
      { type: 'openPage', page: { kind: 'execution', id: 'exec-1' } },
    ])
    expect(state.tabs).toHaveLength(1)
  })
})

describe('a definition that is made', () => {
  const made = {
    kind: 'definition',
    definition: 'agent',
    name: 'Fresh',
    path: '/d/Fresh.synapse',
  } as const

  it('gives its create tab way to its page and has the lists read again', () => {
    const before = run([
      { type: 'openPage', page: settings },
      { type: 'openPage', page: newAgent },
    ])
    const after = reduce(before, { type: 'definitionCreated', closeId: 'create:agent', page: made })
    expect(after.tabs.map((t) => t.id)).toEqual(['settings:general', 'definition:agent:Fresh'])
    expect(after.activeId).toBe('definition:agent:Fresh')
    expect(after.reloadToken).toBe(before.reloadToken + 1)
  })
})

describe('a definition that is changed', () => {
  it('has the lists read again and leaves the tabs as they are', () => {
    const before = reduce(initialState, { type: 'openPage', page: settings })
    const after = reduce(before, { type: 'definitionsChanged' })
    expect(after.tabs).toEqual(before.tabs)
    expect(after.activeId).toBe(before.activeId)
    expect(after.reloadToken).toBe(before.reloadToken + 1)
  })
})

describe('settings pages', () => {
  it('are a page for each category, with a title of its own, opened once', () => {
    const vault = { kind: 'settings', section: 'vault' } as const
    const graph = { kind: 'settings', section: 'graph' } as const
    expect(pageId(vault)).toBe('settings:vault')
    expect(pageTitle(vault)).toBe('Vault settings')
    expect(pageTitle(graph)).toBe('Code graph settings')
    const opened = [vault, graph, vault].reduce(
      (state, page) => reduce(state, { type: 'openPage', page }),
      initialState,
    )
    expect(opened.tabs.map((t) => t.id)).toEqual(['settings:vault', 'settings:graph'])
    expect(opened.activeId).toBe('settings:vault')
  })

  it('open the home section as a settings page titled Home', () => {
    const home = { kind: 'settings', section: 'home' } as const
    const opened = reduce(initialState, { type: 'openPage', page: home })
    expect(opened.tabs.map((t) => t.id)).toEqual(['settings:home'])
    expect(opened.activeId).toBe('settings:home')
    expect(pageTitle(home)).toBe('Home settings')
  })

  it('have a title and a line about them in the panel for every category', () => {
    expect(SETTINGS_SECTIONS.map((s) => s.section)).toEqual([
      'general',
      'home',
      'vault',
      'conventions',
      'graph',
      'brain',
      'environment',
      'integrations',
      'terminals',
    ])
    for (const { label, about } of SETTINGS_SECTIONS) {
      expect(label).not.toBe('')
      expect(about).not.toBe('')
    }
  })
})

describe('terminals', () => {
  const open = (state: ShellState, id: string, kind: 'Shell' | 'Claude' = 'Shell', cwd = '') =>
    reduce(state, { type: 'openTerminal', kind, cwd, id })

  it('are sessions on one page, each with a title of its own, the newest selected', () => {
    const state = open(open(open(initialState, 'a'), 'b'), 'c', 'Claude', '/work')
    expect(state.tabs.map((t) => t.id)).toEqual(['terminals'])
    expect(state.activeId).toBe('terminals')
    expect(state.terminals.map((t) => [t.id, t.title, t.cwd])).toEqual([
      ['a', 'Shell 1', ''],
      ['b', 'Shell 2', ''],
      ['c', 'Claude Code 3', '/work'],
    ])
    expect(state.activeTerminal).toBe('c')
    expect(pageId({ kind: 'terminals' })).toBe('terminals')
    expect(pageTitle({ kind: 'terminals' })).toBe('Terminals')
  })

  it('are selected by id, and a session that is not there is left alone', () => {
    const state = open(open(initialState, 'a'), 'b')
    expect(reduce(state, { type: 'selectTerminal', id: 'a' }).activeTerminal).toBe('a')
    expect(reduce(state, { type: 'selectTerminal', id: 'zz' })).toBe(state)
  })

  it('leave the selection alone when a run is selected: a run is not among the terminals', () => {
    const state = reduce(open(initialState, 'a'), {
      type: 'openTerminal',
      kind: 'Pipeline',
      cwd: '',
      id: 'r',
      pipeline: 'Develop',
    })
    expect(state.activeTerminal).toBe('a')
    expect(reduce(state, { type: 'selectTerminal', id: 'r' })).toBe(state)
    // Closing the last shell closes the page, though a run's session is still there.
    const closed = reduce(state, { type: 'closeTerminal', id: 'a' })
    expect(closed.terminals.map((t) => t.id)).toEqual(['r'])
    expect(closed.activeTerminal).toBeNull()
    expect(closed.tabs.some((t) => t.id === 'terminals')).toBe(false)
  })

  it('are put in another order, within the list, and the selection stays', () => {
    const three = open(open(open(initialState, 'a'), 'b'), 'c')
    const ids = (s: typeof three) => s.terminals.map((t) => t.id)
    const moved = reduce(three, { type: 'moveTerminal', id: 'c', to: 0 })
    expect(ids(moved)).toEqual(['c', 'a', 'b'])
    expect(moved.activeTerminal).toBe(three.activeTerminal)
    expect(ids(reduce(three, { type: 'moveTerminal', id: 'a', to: 99 }))).toEqual(['b', 'c', 'a'])
    expect(ids(reduce(three, { type: 'moveTerminal', id: 'b', to: -5 }))).toEqual(['b', 'a', 'c'])
    // Nowhere new, or a session that is not there, leaves the state alone.
    expect(reduce(three, { type: 'moveTerminal', id: 'b', to: 1 })).toBe(three)
    expect(reduce(three, { type: 'moveTerminal', id: 'zz', to: 0 })).toBe(three)
  })

  it('give their place to a neighbour when the selected one closes, and go away with the last', () => {
    const three = open(open(open(initialState, 'a'), 'b'), 'c')
    const middle = reduce(reduce(three, { type: 'selectTerminal', id: 'b' }), {
      type: 'closeTerminal',
      id: 'b',
    })
    expect(middle.terminals.map((t) => t.id)).toEqual(['a', 'c'])
    expect(middle.activeTerminal).toBe('c')
    // A session that is not selected closing does not move the selection.
    expect(reduce(three, { type: 'closeTerminal', id: 'a' }).activeTerminal).toBe('c')

    const last = reduce(open(initialState, 'only'), { type: 'closeTerminal', id: 'only' })
    expect(last.terminals).toEqual([])
    expect(last.activeTerminal).toBeNull()
    expect(last.tabs).toEqual([])
  })

  it('end with the page: closing its tab closes every session', () => {
    const state = reduce(open(open(initialState, 'a'), 'b'), { type: 'closeTab', id: 'terminals' })
    expect(state.terminals).toEqual([])
    expect(state.activeTerminal).toBeNull()
  })

  it('keep an interactive run that is going on when the page is closed, and end the rest', () => {
    const run = reduce(open(initialState, 'a'), {
      type: 'openTerminal',
      kind: 'Pipeline',
      cwd: '',
      id: 'r',
      title: 'Develop',
      pipeline: 'Develop',
      input: 'fix it',
    })
    expect(run.terminals.find((t) => t.id === 'r')).toMatchObject({
      kind: 'Pipeline',
      pipeline: 'Develop',
      input: 'fix it',
      title: 'Develop',
    })
    const closed = reduce(run, { type: 'closeTab', id: 'terminals' })
    expect(closed.terminals.map((t) => t.id)).toEqual(['r'])
    // A run is not among the terminals, so none of them is selected.
    expect(closed.activeTerminal).toBeNull()
    expect(closed.tabs.some((t) => t.id === 'terminals')).toBe(false)
    // Once it has ended, closing the page lets it go.
    const ended = reduce(reduce(run, { type: 'terminalEnded', id: 'r' }), {
      type: 'closeTab',
      id: 'terminals',
    })
    expect(ended.terminals).toEqual([])
    expect(ended.activeTerminal).toBeNull()
  })

  it('learn the id of the run they started, once', () => {
    const run = reduce(initialState, {
      type: 'openTerminal',
      kind: 'Pipeline',
      cwd: '',
      id: 'r',
      pipeline: 'Develop',
    })
    const told = reduce(run, { type: 'terminalRun', id: 'r', executionId: 'exec-1' })
    expect(told.terminals[0]?.executionId).toBe('exec-1')
    expect(reduce(told, { type: 'terminalRun', id: 'r', executionId: 'exec-2' })).toBe(told)
    expect(reduce(told, { type: 'terminalRun', id: 'other', executionId: 'x' })).toBe(told)
  })

  it('open a waiting run without a terminal in one, once while it is live', () => {
    const open = { type: 'attachRunTerminal', executionId: 'exec-1', title: 'Develop' } as const
    const attached = reduce(initialState, { ...open, id: 'a' })
    expect(attached.terminals).toEqual([
      {
        id: 'a',
        kind: 'Pipeline',
        title: 'Develop',
        cwd: '',
        executionId: 'exec-1',
        attachRun: true,
      },
    ])
    // The page stays where it is: the run's own page shows the terminal.
    expect(attached.tabs).toEqual(initialState.tabs)
    expect(reduce(attached, { ...open, id: 'b' })).toBe(attached)
    const ended = reduce(attached, { type: 'terminalEnded', id: 'a' })
    expect(reduce(ended, { ...open, id: 'b' }).terminals.map((t) => t.id)).toEqual(['b'])
  })

  it('of a run go to the page of a child run and come back', () => {
    const started = reduce(
      reduce(initialState, {
        type: 'openTerminal',
        kind: 'Pipeline',
        cwd: '',
        id: 'r',
        pipeline: 'Develop',
      }),
      { type: 'terminalRun', id: 'r', executionId: 'exec-1' },
    )
    expect(started.terminals[0]).not.toHaveProperty('holder')
    const attached = reduce(started, { type: 'attachTerminal', id: 'r', executionId: 'exec-2' })
    expect(attached.terminals[0]?.holder).toBe('exec-2')
    expect(reduce(attached, { type: 'attachTerminal', id: 'r', executionId: 'exec-2' })).toBe(
      attached,
    )
    expect(reduce(attached, { type: 'attachTerminal', id: 'zz', executionId: 'exec-2' })).toBe(
      attached,
    )
    const returned = reduce(attached, { type: 'returnTerminal', id: 'r' })
    expect(returned.terminals[0]).not.toHaveProperty('holder')
    expect(reduce(returned, { type: 'returnTerminal', id: 'r' })).toBe(returned)
    // Attached to the run the session started, it is returned.
    const own = reduce(attached, { type: 'attachTerminal', id: 'r', executionId: 'exec-1' })
    expect(own.terminals[0]).not.toHaveProperty('holder')
  })

  it('that are adopted from the host have no holder', () => {
    const adopted = reduce(initialState, {
      type: 'adoptTerminals',
      sessions: [
        {
          session: 'r',
          title: 'Develop',
          kind: 'Pipeline',
          cwd: '',
          pipeline: 'Develop',
          executionId: 'exec-1',
          loaded: false,
          note: '',
          exited: null,
        },
      ],
    })
    expect(adopted.terminals.map((t) => t.id)).toEqual(['r'])
    expect(adopted.terminals[0]).not.toHaveProperty('holder')
  })

  it('of a pipeline open a page of their own, and leave the terminals alone', () => {
    const shell = reduce(initialState, { type: 'openTerminal', kind: 'Shell', cwd: '', id: 's' })
    const run = reduce(shell, {
      type: 'openTerminal',
      kind: 'Pipeline',
      cwd: '',
      id: 'r',
      pipeline: 'Develop',
    })
    expect(run.tabs.map((t) => t.id)).toEqual(['terminals', 'run-starting:r'])
    expect(run.activeId).toBe('run-starting:r')
    expect(run.activeTerminal).toBe('s')
    expect(run.terminals.map((t) => t.id)).toEqual(['s', 'r'])
    const alone = reduce(initialState, {
      type: 'openTerminal',
      kind: 'Pipeline',
      cwd: '',
      id: 'r',
      pipeline: 'Develop',
    })
    expect(alone.tabs.map((t) => t.id)).toEqual(['run-starting:r'])
    expect(alone.activeTerminal).toBeNull()
  })

  it('of a pipeline open from one action, with the input and name when there are some', () => {
    const named = reduce(
      initialState,
      openRunTerminal('r', 'Develop', { task: 7 }, '/work', 'Fix login'),
    )
    expect(named.activeId).toBe('run-starting:r')
    expect(named.tabs.map((t) => t.page)).toEqual([{ kind: 'run-starting', session: 'r' }])
    expect(named.terminals).toEqual([
      {
        id: 'r',
        kind: 'Pipeline',
        title: 'Develop',
        cwd: '/work',
        pipeline: 'Develop',
        input: { task: 7 },
        runName: 'Fix login',
      },
    ])
    const chosen = reduce(
      initialState,
      openRunTerminal('r', 'Develop', undefined, '/work', undefined, {
        harness: 'Codex',
        model: 'm',
      }),
    )
    expect(chosen.terminals).toStrictEqual([
      {
        id: 'r',
        kind: 'Pipeline',
        title: 'Develop',
        cwd: '/work',
        pipeline: 'Develop',
        selection: { harness: 'Codex', model: 'm' },
      },
    ])
    const bare = reduce(initialState, openRunTerminal('r', 'Develop', undefined, '/work'))
    expect(bare.terminals).toStrictEqual([
      { id: 'r', kind: 'Pipeline', title: 'Develop', cwd: '/work', pipeline: 'Develop' },
    ])
  })

  it('of a pipeline swap their page for the execution page once the run is named', () => {
    const run = reduce(reduce(initialState, { type: 'openPage', page: { kind: 'launch' } }), {
      type: 'openTerminal',
      kind: 'Pipeline',
      cwd: '',
      id: 'r',
      pipeline: 'Develop',
    })
    const told = reduce(run, { type: 'terminalRun', id: 'r', executionId: 'exec-1' })
    expect(told.tabs.map((t) => t.id)).toEqual(['launch', 'execution:exec-1'])
    expect(told.activeId).toBe('execution:exec-1')
    expect(told.terminals[0]?.executionId).toBe('exec-1')
  })

  it('of a pipeline keep the page that shows when the run is named behind another tab', () => {
    const run = reduce(
      reduce(initialState, { type: 'openTerminal', kind: 'Pipeline', cwd: '', id: 'r' }),
      { type: 'openPage', page: { kind: 'launch' } },
    )
    const told = reduce(run, { type: 'terminalRun', id: 'r', executionId: 'exec-1' })
    expect(told.tabs.map((t) => t.id)).toEqual(['execution:exec-1', 'launch'])
    expect(told.activeId).toBe('launch')
  })

  it('learn the run they started without a page for it, and change only that', () => {
    const run = reduce(initialState, {
      type: 'openTerminal',
      kind: 'Pipeline',
      cwd: '',
      id: 'r',
      pipeline: 'Develop',
    })
    const closed = { ...run, tabs: run.tabs.filter((t) => t.id !== 'run-starting:r') }
    const told = reduce(closed, { type: 'terminalRun', id: 'r', executionId: 'exec-1' })
    expect(told.terminals[0]?.executionId).toBe('exec-1')
    expect(told.tabs).toBe(closed.tabs)
    expect(told.activeId).toBe(closed.activeId)
  })

  it('let go of the session of a run that is starting when its page is closed', () => {
    const run = reduce(initialState, {
      type: 'openTerminal',
      kind: 'Pipeline',
      cwd: '',
      id: 'r',
      pipeline: 'Develop',
    })
    const closed = reduce(run, { type: 'closeTab', id: 'run-starting:r' })
    expect(closed.terminals).toEqual([])
    expect(closed.tabs).toEqual([])
    expect(closed.activeId).toBeNull()
  })

  it('name a run that is starting after its pipeline', () => {
    const page = { kind: 'run-starting', session: 'r' } as const
    const run = reduce(initialState, {
      type: 'openTerminal',
      kind: 'Pipeline',
      cwd: '',
      id: 'r',
      pipeline: 'Develop',
    })
    expect(tabTitle(page, run.terminals)).toBe('Develop')
    expect(tabTitle(page, [])).toBe('Starting run')
    expect(tabTitle({ kind: 'launch' }, [])).toBe('New terminal')
  })

  it('name a run by the name it was given, and by its id when it has none', () => {
    const named = { kind: 'execution', id: 'exec-1' } as const
    const unnamed = { kind: 'execution', id: 'exec-2' } as const
    const names = new Map([['exec-1', 'Fix the login']])
    expect(tabTitle(named, [], names)).toBe('Fix the login')
    expect(tabTitle(unnamed, [], names)).toBe('exec-2')
    expect(tabTitle(named, [])).toBe('exec-1')
  })

  it('never give two sessions the same title, even after one closes', () => {
    const state = open(
      reduce(open(open(initialState, 'a'), 'b'), { type: 'closeTerminal', id: 'b' }),
      'c',
    )
    expect(state.terminals.map((t) => t.title)).toEqual(['Shell 1', 'Shell 3'])
  })

  it('are started from a page of their own, which is a tab like the others', () => {
    const state = reduce(initialState, { type: 'openPage', page: { kind: 'launch' } })
    expect(state.tabs.map((t) => t.id)).toEqual(['launch'])
    expect(state.activeId).toBe('launch')
    expect(pageTitle({ kind: 'launch' })).toBe('New terminal')
  })

  it('can continue a session of the harness, which the session keeps', () => {
    const state = reduce(initialState, {
      type: 'openTerminal',
      kind: 'Claude',
      cwd: '/work',
      id: 'a',
      resume: 'abc-123',
    })
    expect(state.terminals[0]).toMatchObject({ kind: 'Claude', cwd: '/work', resume: 'abc-123' })
    const plain = reduce(initialState, { type: 'openTerminal', kind: 'Shell', cwd: '', id: 'b' })
    expect(plain.terminals[0]).not.toHaveProperty('resume')
  })

  it('stay in their own tab when another one is started from the launch page', () => {
    const state = reduce(reduce(initialState, { type: 'openPage', page: { kind: 'launch' } }), {
      type: 'openTerminal',
      kind: 'Claude',
      cwd: '/work',
      id: 'a',
    })
    expect(state.tabs.map((t) => t.id)).toEqual(['launch', 'terminals'])
    expect(state.activeId).toBe('terminals')
    expect(state.terminals.map((t) => t.cwd)).toEqual(['/work'])
  })
})

describe('tabs', () => {
  it('opens a page once and activates it again instead of duplicating it', () => {
    const state = run([
      { type: 'openPage', page: settings },
      { type: 'openPage', page: newPipeline },
      { type: 'openPage', page: settings },
    ])
    expect(state.tabs.map((t) => t.id)).toEqual(['settings:general', 'create:pipeline'])
    expect(state.activeId).toBe('settings:general')
  })

  it('gives each kind of definition its own create tab', () => {
    expect(pageId(newPipeline)).not.toBe(pageId(newAgent))
  })

  it('activates only a tab that exists', () => {
    const state = run([{ type: 'openPage', page: settings }])
    expect(run([{ type: 'activateTab', id: 'nope' }], state).activeId).toBe('settings:general')
  })

  it('closing the active tab activates the one that took its place', () => {
    const state = run([
      { type: 'openPage', page: settings },
      { type: 'openPage', page: newPipeline },
      { type: 'openPage', page: newAgent },
      { type: 'activateTab', id: 'create:pipeline' },
      { type: 'closeTab', id: 'create:pipeline' },
    ])
    expect(state.activeId).toBe('create:agent')
  })

  it('closing the last tab of the row activates the one before it', () => {
    const state = run([
      { type: 'openPage', page: settings },
      { type: 'openPage', page: newPipeline },
      { type: 'closeTab', id: 'create:pipeline' },
    ])
    expect(state.activeId).toBe('settings:general')
  })

  it('closing a tab that is not active keeps the active one', () => {
    const state = run([
      { type: 'openPage', page: settings },
      { type: 'openPage', page: newPipeline },
      { type: 'closeTab', id: 'settings' },
    ])
    expect(state.activeId).toBe('create:pipeline')
  })

  it('closing the only tab leaves none active', () => {
    const state = run([
      { type: 'openPage', page: settings },
      { type: 'closeTab', id: 'settings:general' },
    ])
    expect(state).toMatchObject({ tabs: [], activeId: null })
  })
})

describe('tabs', () => {
  const open = (state: ShellState, ...names: string[]) =>
    names.reduce(
      (s, name) => reduce(s, { type: 'openPage', page: { kind: 'note', path: `${name}.md` } }),
      state,
    )
  const ids = (state: ShellState) => state.tabs.map((t) => t.id)
  const home = reduce(initialState, { type: 'openPage', page: { kind: 'home' } })

  it('can be moved, to an index of the list once the tab is taken out', () => {
    const state = open(home, 'a', 'b', 'c')
    expect(ids(state)).toEqual(['home', 'note:a.md', 'note:b.md', 'note:c.md'])
    expect(ids(reduce(state, { type: 'moveTab', id: 'note:c.md', to: 1 }))).toEqual([
      'home',
      'note:c.md',
      'note:a.md',
      'note:b.md',
    ])
    expect(ids(reduce(state, { type: 'moveTab', id: 'note:a.md', to: 3 }))).toEqual([
      'home',
      'note:b.md',
      'note:c.md',
      'note:a.md',
    ])
  })

  it('never go before the Home tab, and the Home tab is not moved', () => {
    const state = open(home, 'a', 'b')
    expect(ids(reduce(state, { type: 'moveTab', id: 'note:b.md', to: 0 }))).toEqual([
      'home',
      'note:b.md',
      'note:a.md',
    ])
    expect(reduce(state, { type: 'moveTab', id: 'home', to: 2 })).toBe(state)
  })

  it('keep the state when a tab is put where it is, or is not there', () => {
    const state = open(home, 'a', 'b')
    expect(reduce(state, { type: 'moveTab', id: 'note:a.md', to: 1 })).toBe(state)
    expect(reduce(state, { type: 'moveTab', id: 'note:nope.md', to: 1 })).toBe(state)
  })

  it('keep the active tab when another is moved', () => {
    const state = reduce(open(home, 'a', 'b'), { type: 'activateTab', id: 'note:a.md' })
    expect(reduce(state, { type: 'moveTab', id: 'note:b.md', to: 1 }).activeId).toBe('note:a.md')
  })

  it('note a session the host holds, once, so that its view attaches when it is made again', () => {
    const state = reduce(initialState, { type: 'openTerminal', kind: 'Shell', cwd: '', id: 'a' })
    expect(state.terminals[0]?.attach).toBeUndefined()
    const claimed = reduce(state, { type: 'terminalClaimed', id: 'a' })
    expect(claimed.terminals[0]?.attach).toBe(true)
    expect(reduce(claimed, { type: 'terminalClaimed', id: 'a' })).toBe(claimed)
    expect(reduce(state, { type: 'terminalClaimed', id: 'nope' })).toBe(state)
  })

  it('name a session, show the name, and give it back its title when the name is blank', () => {
    const state = reduce(initialState, { type: 'openTerminal', kind: 'Shell', cwd: '', id: 'a' })
    const title = state.terminals[0]?.title ?? ''
    const named = reduce(state, { type: 'renameTerminal', id: 'a', name: '  build  ' })
    expect(named.terminals[0]?.name).toBe('build')
    expect(terminalName(named.terminals[0]!)).toBe('build')
    // The title the host was given stays what it was.
    expect(named.terminals[0]?.title).toBe(title)
    expect(reduce(named, { type: 'renameTerminal', id: 'a', name: 'build' })).toBe(named)
    const unnamed = reduce(named, { type: 'renameTerminal', id: 'a', name: '  ' })
    expect(unnamed.terminals[0]).not.toHaveProperty('name')
    expect(terminalName(unnamed.terminals[0]!)).toBe(title)
    expect(reduce(state, { type: 'renameTerminal', id: 'nope', name: 'x' })).toBe(state)
  })

  it('note a session whose program ended, once', () => {
    const state = reduce(initialState, { type: 'openTerminal', kind: 'Shell', cwd: '', id: 'a' })
    const ended = reduce(state, { type: 'terminalEnded', id: 'a' })
    expect(ended.terminals[0]?.ended).toBe(true)
    expect(reduce(ended, { type: 'terminalEnded', id: 'a' })).toBe(ended)
    expect(reduce(state, { type: 'terminalEnded', id: 'nope' })).toBe(state)
  })

  it('give the tab of an ended harness session to one that resumes its conversation', () => {
    const state = run([
      { type: 'openTerminal', kind: 'Shell', cwd: '', id: 's' },
      { type: 'openTerminal', kind: 'Claude', cwd: '/work', id: 'a' },
      { type: 'renameTerminal', id: 'a', name: 'fix' },
      { type: 'terminalClaimed', id: 'a' },
    ])
    const resume = { type: 'resumeTerminal', id: 'a', newId: 'b', resume: 'conv-1' } as const
    // A session that is still going is not replaced.
    expect(reduce(state, resume)).toBe(state)
    const ended = reduce(state, { type: 'terminalEnded', id: 'a', failure: 'host restarted' })
    const resumed = reduce(ended, resume)
    expect(resumed.terminals.map((t) => t.id)).toEqual(['s', 'b'])
    expect(resumed.terminals[1]).toEqual({
      id: 'b',
      kind: 'Claude',
      title: ended.terminals[1]!.title,
      cwd: '/work',
      resume: 'conv-1',
      name: 'fix',
    })
    expect(resumed.activeTerminal).toBe('b')
    // A shell has nothing to resume.
    const shell = reduce(ended, { type: 'terminalEnded', id: 's' })
    expect(reduce(shell, { ...resume, id: 's' })).toBe(shell)
  })

  it('keep why the host ended a session when it said why, and have no reason without one', () => {
    const state = reduce(initialState, { type: 'openTerminal', kind: 'Shell', cwd: '', id: 'a' })
    const failed = reduce(state, {
      type: 'terminalEnded',
      id: 'a',
      failure: '/gone is not a folder',
    })
    expect(failed.terminals[0]).toMatchObject({ ended: true, failure: '/gone is not a folder' })
    const exited = reduce(state, { type: 'terminalEnded', id: 'a' })
    expect(exited.terminals[0]).not.toHaveProperty('failure')
  })
})

describe('the side panel', () => {
  it('is put open or shut, and is the same state when it already is', () => {
    const open = reduce(initialState, { type: 'setPanel', open: true })
    expect(open.panelOpen).toBe(true)
    const shut = reduce(open, { type: 'setPanel', open: false })
    expect(shut.panelOpen).toBe(false)
    expect(reduce(shut, { type: 'setPanel', open: false })).toBe(shut)
  })
})

describe('the side panel following the page', () => {
  const note = { kind: 'note', path: 'research/A.md' } as const
  const definition = { kind: 'definition', definition: 'agent', name: 'Dev', path: '/x' } as const
  const base = { ...initialState, section: 'definitions', panelOpen: true } as ShellState

  it('is on the vault for a note, on the executions for a run, and on the kind of a definition', () => {
    expect(reduce(base, { type: 'openPage', page: note }).section).toBe('vault')
    expect(reduce(base, { type: 'openPage', page: { kind: 'execution', id: 'r1' } }).section).toBe(
      'executions',
    )
    const opened = reduce(base, { type: 'openPage', page: definition })
    expect(opened.section).toBe('definitions')
    expect(opened.definitionKind).toBe('agent')
    expect(
      reduce(base, { type: 'openPage', page: { kind: 'settings', section: 'vault' } }).section,
    ).toBe('settings')
    expect(reduce(base, { type: 'openPage', page: { kind: 'new-note' } }).section).toBe('vault')
  })

  it('shows the kind of a definition that is being made', () => {
    const state = reduce(base, { type: 'openPage', page: { kind: 'create', definition: 'prompt' } })
    expect(state.section).toBe('definitions')
    expect(state.definitionKind).toBe('prompt')
  })

  it('is left where it was by the pages that belong to no section', () => {
    const onVault = { ...base, section: 'vault' } as ShellState
    for (const page of [{ kind: 'home' }, { kind: 'launch' }, { kind: 'terminals' }] as const) {
      expect(reduce(onVault, { type: 'openPage', page }).section).toBe('vault')
    }
  })

  it('does not open a panel that is shut, and does not shut one that is open', () => {
    const shut = { ...base, panelOpen: false } as ShellState
    const shown = reduce(shut, { type: 'openPage', page: note })
    expect(shown.section).toBe('vault')
    expect(shown.panelOpen).toBe(false)
    expect(reduce(base, { type: 'openPage', page: note }).panelOpen).toBe(true)
  })

  it('goes with the tab that is chosen, and with the tab that takes the place of a closed one', () => {
    const both = reduce(reduce(base, { type: 'openPage', page: note }), {
      type: 'openPage',
      page: { kind: 'execution', id: 'r1' },
    })
    expect(both.section).toBe('executions')
    expect(reduce(both, { type: 'activateTab', id: 'note:research/A.md' }).section).toBe('vault')
    expect(reduce(both, { type: 'closeTab', id: 'execution:r1' }).section).toBe('vault')
  })

  it('does not undo the person choosing another section for the page that is showing', () => {
    const state = reduce(base, { type: 'openPage', page: note })
    expect(reduce(state, { type: 'selectSection', section: 'executions' }).section).toBe(
      'executions',
    )
  })
})

describe('the Changes sidebar', () => {
  const toggle: Action = { type: 'toggleChanges' }
  const open = (id: string): Action => ({ type: 'openPage', page: { kind: 'execution', id } })

  it('is shut in every tab at first, and a toggle opens and shuts that of the tab that shows', () => {
    expect(startState.sidebarsOpen).toEqual([])
    const shown = run([open('exec-1'), toggle], startState)
    expect(shown.sidebarsOpen).toEqual(['execution:exec-1'])
    expect(reduce(shown, toggle).sidebarsOpen).toEqual([])
  })

  it('is kept for each tab on its own, while other tabs show', () => {
    let state = run([open('exec-1'), toggle, open('exec-2')], startState)
    expect(state.sidebarsOpen).not.toContain(state.activeId)
    state = run([toggle, { type: 'activateTab', id: 'execution:exec-1' }, toggle], state)
    expect(state.sidebarsOpen).toEqual(['execution:exec-2'])
  })

  it('goes with its tab, so that the page opened again starts shut', () => {
    let state = run([open('exec-1'), toggle, open('exec-2'), toggle], startState)
    state = reduce(state, { type: 'closeTab', id: 'execution:exec-1' })
    expect(state.sidebarsOpen).toEqual(['execution:exec-2'])
    expect(reduce(state, open('exec-1')).sidebarsOpen).toEqual(['execution:exec-2'])
  })

  it('goes with the terminals tab when its last session closes', () => {
    const state = run(
      [{ type: 'openTerminal', kind: 'Shell', cwd: '/w', id: 's1' }, toggle],
      startState,
    )
    expect(state.sidebarsOpen).toEqual(['terminals'])
    expect(reduce(state, { type: 'closeTerminal', id: 's1' }).sidebarsOpen).toEqual([])
  })

  it('is opened for the tab that shows, on the whole of it, by asking to see the changes', () => {
    const shown = run([open('exec-1'), { type: 'showChanges' }], startState)
    expect(shown).toMatchObject({ sidebarsOpen: ['execution:exec-1'], changesFile: null })
    expect(shown).not.toHaveProperty('changesVisit')
    expect(reduce(shown, { type: 'showChanges' }).sidebarsOpen).toEqual(['execution:exec-1'])
    expect(reduce(shown, toggle).sidebarsOpen).toEqual([])
  })

  it('belongs to the pages of terminals, runs and notes only', () => {
    expect(sidebarOf({ kind: 'terminals' })).toBe('changes')
    expect(sidebarOf({ kind: 'execution', id: 'exec-1' })).toBe('changes')
    expect(sidebarOf({ kind: 'note', path: 'inbox/A.md' })).toBe('outline')
    expect(sidebarOf({ kind: 'view', id: 'Tasks_Open' })).toBeNull()
    expect(sidebarOf({ kind: 'home' })).toBeNull()
    expect(sidebarOf({ kind: 'settings', section: 'general' })).toBeNull()
  })

  it('remembers the tab, the commit and the kinds of each session, and lets them go with the session', () => {
    let state = reduce(startState, { type: 'openTerminal', kind: 'Shell', cwd: '/w', id: 's1' })
    state = reduce(state, { type: 'openTerminal', kind: 'Shell', cwd: '/w', id: 's2' })
    state = reduce(state, { type: 'setChangesTab', owner: 's1', tab: 'git' })
    state = reduce(state, { type: 'setGitCommit', owner: 's1', commit: 'abc1234' })
    state = reduce(state, { type: 'setChangesTab', owner: 's2', tab: 'changes' })
    expect(state.changesTabs).toEqual({ s1: 'git', s2: 'changes' })
    expect(state.gitCommits).toEqual({ s1: 'abc1234' })
    expect(reduce(state, { type: 'setGitCommit', owner: 's1', commit: null }).gitCommits).toEqual({
      s1: null,
    })
    state = reduce(state, { type: 'setGitQuery', owner: 's1', query: 'fix' })
    expect(state.gitQueries).toEqual({ s1: 'fix' })
    state = reduce(state, { type: 'setActivityKinds', session: 's1', kinds: ['edit', 'write'] })
    expect(state.activityKinds).toEqual({ s1: ['edit', 'write'] })
    const closed = reduce(state, { type: 'closeTerminal', id: 's1' })
    expect(closed.changesTabs).toEqual({ s2: 'changes' })
    expect(closed.gitCommits).toEqual({})
    expect(closed.gitQueries).toEqual({})
    expect(closed.activityKinds).toEqual({})
  })

  it('keeps what is shut in its lists for each session and run, until that one is closed', () => {
    let state = run(
      [
        { type: 'openTerminal', kind: 'Shell', cwd: '/w', id: 's1' },
        { type: 'openTerminal', kind: 'Shell', cwd: '/w', id: 's2' },
        { type: 'openPage', page: { kind: 'execution', id: 'exec-1' } },
      ],
      startState,
    )
    const shut = (owner: string, item: string) =>
      reduce(state, { type: 'toggleChangesShut', owner, item })
    state = shut('s1', '/w/one')
    state = shut('s1', '/w/two')
    state = shut('s2', '/w/one')
    state = shut('exec-1', '/w/one')
    // Toggling again opens that one, and nothing else.
    state = shut('s1', '/w/one')
    expect(state.changesShut).toEqual({
      s1: ['/w/two'],
      s2: ['/w/one'],
      'exec-1': ['/w/one'],
    })
    state = reduce(state, { type: 'activateTab', id: 'home' })
    expect(state.changesShut['exec-1']).toEqual(['/w/one'])
    state = reduce(state, { type: 'closeTerminal', id: 's1' })
    state = reduce(state, { type: 'closeTab', id: 'execution:exec-1' })
    expect(state.changesShut).toEqual({ s2: ['/w/one'] })
  })

  it('keeps the file chosen in each list for each session and run, until that one is closed', () => {
    let state = run(
      [
        { type: 'openTerminal', kind: 'Shell', cwd: '/w', id: 's1' },
        { type: 'openTerminal', kind: 'Shell', cwd: '/w', id: 's2' },
        { type: 'openPage', page: { kind: 'execution', id: 'exec-1' } },
      ],
      startState,
    )
    const choose = (owner: string, scope: string, path: string) =>
      reduce(state, { type: 'chooseChangesFile', owner, scope, choice: { key: 'k', path } })
    state = choose('s1', '/w/one', 'a.txt')
    state = choose('s1', '/w/two', 'b.txt')
    state = choose('s2', '/w/one', 'c.txt')
    state = choose('exec-1', '/w/one', 'd.txt')
    // A second choice in a list takes the place of the first, and touches no other list.
    state = choose('s1', '/w/one', 'e.txt')
    expect(state.changesChosen).toEqual({
      s1: { '/w/one': { key: 'k', path: 'e.txt' }, '/w/two': { key: 'k', path: 'b.txt' } },
      s2: { '/w/one': { key: 'k', path: 'c.txt' } },
      'exec-1': { '/w/one': { key: 'k', path: 'd.txt' } },
    })
    // Another page in between changes nothing.
    state = reduce(state, { type: 'activateTab', id: 'home' })
    expect(state.changesChosen['s1']?.['/w/one']?.path).toBe('e.txt')
    state = reduce(state, { type: 'closeTerminal', id: 's1' })
    state = reduce(state, { type: 'closeTab', id: 'execution:exec-1' })
    expect(state.changesChosen).toEqual({ s2: { '/w/one': { key: 'k', path: 'c.txt' } } })
  })

  it('comes to the changes of a run when its activity names a file, whatever tab it showed', () => {
    const git: Action = { type: 'setChangesTab', owner: 'exec-1', tab: 'git' }
    const page: Action = { type: 'openPage', page: { kind: 'execution', id: 'exec-1' } }
    const state = run([page, git, { type: 'showChanges', path: '/w/a.txt' }], startState)
    expect(state.changesTabs).toEqual({})
  })

  it('keeps the tab chosen for a run, and lets it go with the run’s page', () => {
    let state = run(
      [
        { type: 'openPage', page: { kind: 'execution', id: 'exec-1' } },
        { type: 'setChangesTab', owner: 'exec-1', tab: 'activity' },
      ],
      startState,
    )
    expect(state.changesTabs).toEqual({ 'exec-1': 'activity' })
    state = reduce(state, { type: 'activateTab', id: 'home' })
    expect(state.changesTabs).toEqual({ 'exec-1': 'activity' })
    state = reduce(state, { type: 'closeTab', id: 'execution:exec-1' })
    expect(state.changesTabs).toEqual({})
  })

  it('lets go of what it showed of a run with the run’s page', () => {
    const state = run(
      [
        { type: 'openPage', page: { kind: 'execution', id: 'exec-1' } },
        { type: 'setChangesTab', owner: 'exec-1', tab: 'git' },
        { type: 'setGitCommit', owner: 'exec-1', commit: 'abc1234' },
        { type: 'setGitQuery', owner: 'exec-1', query: 'fix' },
        { type: 'closeTab', id: 'execution:exec-1' },
      ],
      startState,
    )
    expect(state.changesTabs).toEqual({})
    expect(state.gitCommits).toEqual({})
    expect(state.gitQueries).toEqual({})
  })

  it('is opened at a file when an activity names it, and asking for all of them lets it go', () => {
    const shown = reduce(startState, { type: 'showChanges', path: '/w/src/a.txt' })
    expect(shown).toMatchObject({ sidebarsOpen: ['home'], changesFile: '/w/src/a.txt' })
    expect(reduce(shown, { type: 'showChanges' }).changesFile).toBeNull()
  })
})

describe('the run dialog', () => {
  const opened = run([{ type: 'openPage', page: settings }], startState)

  it('is shut when the app starts', () => {
    expect(startState.runDialog).toBeNull()
  })

  it('opens for a pipeline over the page that is showing, and leaves the tabs as they were', () => {
    const state = reduce(opened, { type: 'openRunDialog', pipeline: 'Develop_Feature' })
    expect(state.runDialog).toEqual({ pipeline: 'Develop_Feature', opening: 1 })
    expect(state.tabs).toBe(opened.tabs)
    expect(state.activeId).toBe(opened.activeId)
    expect(state.section).toBe(opened.section)
  })

  it('opened for another pipeline takes the place of the one that was open', () => {
    const state = run(
      [
        { type: 'openRunDialog', pipeline: 'Develop_Feature' },
        { type: 'openRunDialog', pipeline: 'Fix_Bug' },
      ],
      opened,
    )
    expect(state.runDialog).toEqual({ pipeline: 'Fix_Bug', opening: 2 })
  })

  it('keeps what a link fills it in with', () => {
    const prefill = { input: { task_id: 'demo-1' }, name: 'Fix login', folder: '/work' }
    const state = reduce(opened, { type: 'openRunDialog', pipeline: 'Fix_Bug', prefill })
    expect(state.runDialog).toEqual({ pipeline: 'Fix_Bug', opening: 1, prefill })
  })

  it('opened twice for one pipeline is a new one each time, also when it was shut between', () => {
    const open: Action = { type: 'openRunDialog', pipeline: 'Fix_Bug' }
    expect(run([open, open], opened).runDialog?.opening).toBe(2)
    expect(run([open, { type: 'closeRunDialog' }, open], opened).runDialog?.opening).toBe(2)
  })

  it('opened without values after one with them has none', () => {
    const state = run(
      [
        { type: 'openRunDialog', pipeline: 'Fix_Bug', prefill: { name: 'Fix login' } },
        { type: 'openRunDialog', pipeline: 'Fix_Bug' },
      ],
      opened,
    )
    expect(state.runDialog).not.toHaveProperty('prefill')
  })

  it('is shut again', () => {
    const state = run(
      [{ type: 'openRunDialog', pipeline: 'Develop_Feature' }, { type: 'closeRunDialog' }],
      opened,
    )
    expect(state.runDialog).toBeNull()
    expect(state.tabs).toBe(opened.tabs)
  })
})

describe('restarts of runs', () => {
  const ask = (state: ShellState, id: string, restart: Restart | null) =>
    reduce(state, { type: 'setRestart', id, restart })

  it('are kept by run, and dropped one at a time', () => {
    const starting: Restart = { step: 'starting', from: 'row' }
    const asked = ask(ask(initialState, 'r1', { step: 'confirm' }), 'r2', starting)
    expect(asked.restarts).toEqual({ r1: { step: 'confirm' }, r2: starting })
    const failed = ask(asked, 'r2', { step: 'failed', error: 'no folder' })
    expect(failed.restarts.r2).toEqual({ step: 'failed', error: 'no folder' })
    expect(ask(failed, 'r1', null).restarts).toStrictEqual({
      r2: { step: 'failed', error: 'no folder' },
    })
  })

  it('outlive the page of the run and the section of the side panel', () => {
    const opened = reduce(initialState, {
      type: 'openPage',
      page: { kind: 'execution', id: 'r1' },
    })
    const asked = ask(opened, 'r1', { step: 'starting', from: 'page' })
    const closed = reduce(asked, { type: 'closeTab', id: 'execution:r1' })
    const away = reduce(closed, { type: 'selectSection', section: 'definitions' })
    expect(away.restarts).toEqual({ r1: { step: 'starting', from: 'page' } })
  })
})

describe('removed executions', () => {
  const opened = run(
    [
      { type: 'openPage', page: { kind: 'execution', id: 'r1' } },
      { type: 'openPage', page: { kind: 'execution', id: 'r2' } },
      { type: 'openPage', page: { kind: 'execution', id: 'r3' } },
      { type: 'activateTab', id: 'execution:r3' },
    ],
    startState,
  )

  it('closes the tabs of the removed runs and leaves another run alone', () => {
    const next = reduce(opened, { type: 'executionsRemoved', ids: ['r1', 'r2'] })
    expect(next.tabs.map((t) => t.id)).toEqual(['home', 'execution:r3'])
    expect(next.activeId).toBe('execution:r3')
  })

  it('moves the active tab as closing it would', () => {
    const onR2 = reduce(opened, { type: 'activateTab', id: 'execution:r2' })
    const next = reduce(onR2, { type: 'executionsRemoved', ids: ['r2'] })
    expect(next.tabs.map((t) => t.id)).toEqual(['home', 'execution:r1', 'execution:r3'])
    expect(next.activeId).toBe(reduce(onR2, { type: 'closeTab', id: 'execution:r2' }).activeId)
    expect(next.activeId).toBe('execution:r3')
  })

  it('changes nothing for ids with no open tab', () => {
    expect(reduce(opened, { type: 'executionsRemoved', ids: ['gone', 'other'] })).toEqual(opened)
  })
})

describe('a session the host announces', () => {
  const session = (id: string, executionId: string) => ({
    session: id,
    title: 'Develop',
    kind: 'Pipeline' as const,
    cwd: '/repo',
    pipeline: 'Develop',
    executionId,
    loaded: false,
    note: '',
    exited: null,
  })

  it('is attached to on a tab of its run, and the page that shows stays', () => {
    const shell = reduce(initialState, { type: 'openTerminal', kind: 'Shell', cwd: '', id: 's' })
    const next = reduce(shell, { type: 'announcedTerminal', session: session('a', 'exec-1') })
    expect(next.tabs.map((t) => t.id)).toEqual(['terminals', 'execution:exec-1'])
    expect(next.activeId).toBe('terminals')
    expect(next.activeTerminal).toBe('s')
    expect(next.terminals[1]).toMatchObject({ id: 'a', executionId: 'exec-1', attach: true })
  })

  it('is not added twice, nor its tab', () => {
    const action = { type: 'announcedTerminal' as const, session: session('a', 'exec-1') }
    const once = reduce(initialState, action)
    expect(reduce(once, action)).toBe(once)
    const open = reduce(initialState, {
      type: 'openPage',
      page: { kind: 'execution', id: 'exec-1' },
    })
    const next = reduce(open, action)
    expect(next.tabs).toEqual(open.tabs)
    expect(next.activeId).toBe('execution:exec-1')
  })

  it.each([
    ['ended first', ['a', 'b']],
    ['live first', ['b', 'a']],
  ])('shows the live terminal of a run adopted with its ended one, %s', (_, order) => {
    const next = reduce(initialState, {
      type: 'adoptTerminals',
      sessions: order.map((id) => ({
        ...session(id, 'exec-1'),
        exited: id === 'a' ? 1 : null,
      })),
    })
    expect(next.terminals.map((t) => t.id)).toEqual(['b'])
  })

  it('keeps the ended terminal of a run that has no live one', () => {
    const next = reduce(initialState, {
      type: 'adoptTerminals',
      sessions: [
        { ...session('a', 'exec-1'), exited: 1 },
        session('b', 'exec-2'),
        { ...session('s', 'exec-2'), kind: 'Shell' as const, exited: 0 },
      ],
    })
    expect(next.terminals.map((t) => t.id)).toEqual(['a', 'b', 's'])
  })

  it('takes the place of the ended terminal of its run', () => {
    const first = reduce(initialState, {
      type: 'announcedTerminal',
      session: session('a', 'exec-1'),
    })
    const ended = reduce(first, { type: 'terminalEnded', id: 'a' })
    const next = reduce(ended, { type: 'announcedTerminal', session: session('b', 'exec-1') })
    expect(next.terminals.map((t) => t.id)).toEqual(['b'])
    expect(next.tabs.filter((t) => t.id === 'execution:exec-1')).toHaveLength(1)
  })
})

describe('the documentation tab', () => {
  const chapter = { kind: 'docs', path: 'docs/user/home.md' } as const

  it('opens once, and goes to the page asked for', () => {
    const state = run([
      { type: 'openPage', page: { kind: 'docs' } },
      { type: 'openPage', page: chapter },
    ])
    expect(state.tabs).toEqual([{ id: 'docs', page: chapter }])
    expect(state.section).toBe('docs')
    expect(pageTitle(chapter)).toBe('Documentation')
  })

  it('stays on its page when the rail opens it again', () => {
    const state = run(
      [
        { type: 'openPage', page: chapter },
        { type: 'openPage', page: settings },
        { type: 'openDocs' },
      ],
      startState,
    )
    expect(state.tabs.find((t) => t.id === 'docs')?.page).toEqual(chapter)
    expect(state).toMatchObject({ activeId: 'docs', section: 'docs', panelOpen: true })
  })

  it('has its panel opened by the rail, and hidden when both already show', () => {
    const opened = run([{ type: 'setPanel', open: false }, { type: 'openDocs' }])
    expect(opened).toMatchObject({ activeId: 'docs', section: 'docs', panelOpen: true })
    expect(run([{ type: 'openDocs' }], opened).panelOpen).toBe(false)
  })

  it('brings the panel back to the contents from another section', () => {
    const state = run([
      { type: 'openDocs' },
      { type: 'selectSection', section: 'vault' },
      { type: 'openDocs' },
    ])
    expect(state).toMatchObject({ section: 'docs', panelOpen: true })
  })
})
