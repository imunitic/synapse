// The pages of views and reports: showing one and writing a new one.

import { type ReactNode, useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { marksFor } from '../domain/drafts.ts'
import type { Problem } from '../domain/pipelines.ts'
import {
  checkDraft,
  checkSource,
  idTakenInVault,
  listReports,
  listViews,
  previewSource,
  reportsUsing,
  runReport,
  runView,
  templateFor,
  type ReportDefinition,
  type SearchRow,
  type SearchSection,
  type ViewDefinition,
  type ViewKind,
} from '../domain/views.ts'
import { transport } from '../transport/index.ts'
import { AgentCard } from '../components/AgentCard.tsx'
import { CodeEditor } from '../components/CodeEditor.tsx'
import { FoldingCard } from '../components/FoldingCard.tsx'
import { ViewReference } from '../components/ViewReference.tsx'
import { pageId, type Page } from '../state/state.ts'
import { setUnsaved } from '../state/unsaved-pages.ts'
import { useLoad } from '../state/useLoad.ts'
import { useWatch } from '../state/useWatch.ts'

const DEBOUNCE_MS = 300

const LABEL: Record<ViewKind, string> = { view: 'View', report: 'Report' }

interface Loaded {
  // The definition with the id; null when there is none.
  definition: ViewDefinition | ReportDefinition | null
  // Its text, as the file holds it.
  text: string
  // What it gives now; empty when it cannot run.
  sections: SearchSection[]
  // Why it cannot run; null when it can.
  runError: string | null
  // Every view, to say whether a shipped report can be copied to the vault.
  views: ViewDefinition[]
  // Every report, to say which ones use a view before it is deleted.
  reports: ReportDefinition[]
}

async function load(kind: ViewKind, id: string): Promise<Loaded> {
  const [views, reports] = await Promise.all([listViews(transport), listReports(transport)])
  const definition =
    (kind === 'view' ? views : reports).find((candidate) => candidate.id === id) ?? null
  if (definition === null) {
    return { definition, text: '', sections: [], runError: null, views, reports }
  }
  const text = await transport.readText(definition.file)
  try {
    const sections = await (kind === 'view' ? runView(transport, id) : runReport(transport, id))
    return { definition, text, sections, runError: null, views, reports }
  } catch (error) {
    return { definition, text, sections: [], runError: String(error), views, reports }
  }
}

// A value of a row as text: a string as it is, anything else as JSON, nothing for no value.
function cellText(value: unknown): string {
  if (value === undefined || value === null) return ''
  return typeof value === 'string' ? value : JSON.stringify(value)
}

// The rows of a section, one column for each field; the path when it shows no field. A click on a
// row opens its note.
// A field path as a column heading: its last part, in words, such as "Note id" for
// frontmatter.note_id. The path itself is the heading's title.
export function columnLabel(path: string): string {
  const last = path.split('.').pop() ?? path
  const words = last.replace(/[_-]+/g, ' ').trim()
  return words === '' ? path : words.charAt(0).toUpperCase() + words.slice(1)
}

function Rows({ section, onOpen }: { section: SearchSection; onOpen: (page: Page) => void }) {
  const columns = useMemo(() => {
    const seen: string[] = []
    for (const row of section.rows) {
      for (const field of Object.keys(row.fields)) if (!seen.includes(field)) seen.push(field)
    }
    return seen
  }, [section.rows])
  if (section.rows.length === 0) return <p className="muted">No notes.</p>
  const open = (row: SearchRow) => onOpen({ kind: 'note', path: row.path })
  const first = (row: SearchRow) =>
    columns.length === 0 ? row.path : cellText(row.fields[columns[0] ?? '']) || row.path
  return (
    <table className="dsl-table view-rows" aria-label={`Rows of ${section.title}`}>
      <thead>
        <tr>
          {columns.length === 0 ? (
            <th scope="col">Path</th>
          ) : (
            columns.map((column) => (
              <th key={column} scope="col" title={column}>
                {columnLabel(column)}
              </th>
            ))
          )}
        </tr>
      </thead>
      <tbody>
        {section.rows.map((row) => (
          <tr key={row.path} onClick={() => open(row)}>
            <td>
              <button
                type="button"
                className="link"
                title={row.path}
                onClick={(event) => {
                  event.stopPropagation()
                  open(row)
                }}
              >
                {first(row)}
              </button>
            </td>
            {columns.slice(1).map((column) => (
              <td key={column}>{cellText(row.fields[column])}</td>
            ))}
          </tr>
        ))}
      </tbody>
    </table>
  )
}

// What a view or a report gives: a view's rows, or each section of a report in a card of its own.
function Result({
  kind,
  id,
  sections,
  onOpen,
}: {
  kind: ViewKind
  id: string
  sections: SearchSection[]
  onOpen: (page: Page) => void
}) {
  if (kind === 'view') {
    const section = sections[0]
    return (
      <section className="card" aria-label="Rows">
        {section === undefined ? (
          <p className="muted">No notes.</p>
        ) : (
          <Rows section={section} onOpen={onOpen} />
        )}
      </section>
    )
  }
  return (
    <>
      {sections.map((section) => (
        <FoldingCard
          key={section.id}
          label={section.title}
          count={String(section.rows.length)}
          storageKey={`report-section.${id}.${section.id}`}
          openByDefault
        >
          <Rows section={section} onOpen={onOpen} />
        </FoldingCard>
      ))}
    </>
  )
}

interface Answer {
  text: string
  problems: Problem[]
  sections: SearchSection[]
}

// What the program says about a draft, a moment after it stops changing: its problems, and the rows
// it would give. An answer carries the text it is for, so that one for an older text is not taken
// for the text there is now.
function useDraftCheck(kind: ViewKind, id: string, text: string) {
  const [answer, setAnswer] = useState<Answer | null>(null)
  const [failure, setFailure] = useState<string | null>(null)
  const latest = useRef(0)

  useEffect(() => {
    const mine = ++latest.current
    const timer = setTimeout(() => {
      Promise.all([checkSource(transport, text), previewSource(transport, kind, id, text)])
        .then(([problems, preview]) => {
          if (latest.current !== mine) return
          // The check names every problem of the text; the preview's are the same ones, or why
          // it cannot be run as this id.
          const all = problems.length > 0 ? problems : preview.problems
          setAnswer({ text, problems: all, sections: preview.sections })
          setFailure(null)
        })
        .catch((error: unknown) => {
          if (latest.current === mine) setFailure(String(error))
        })
    }, DEBOUNCE_MS)
    return () => clearTimeout(timer)
  }, [kind, id, text])

  return { answer, failure }
}

// What is wrong with a text, each with its line and column when it has one.
export function ProblemList({ problems }: { problems: Problem[] }) {
  return (
    <ul className="problems mono">
      {problems.map((p, i) => (
        <li key={i}>
          {p.line !== null && (
            <span className="muted">
              line {p.line}:{p.column}{' '}
            </span>
          )}
          {p.message}
        </li>
      ))}
    </ul>
  )
}

// Whether the text is written by hand or by an agent, as on the definition editor.
export function HowToWrite({
  mode,
  existing,
  onChange,
}: {
  mode: 'hand' | 'agent'
  existing: boolean
  onChange: (mode: 'hand' | 'agent') => void
}) {
  return (
    <div className="row" role="group" aria-label="How to write it">
      <button
        className={mode === 'hand' ? 'primary' : 'secondary'}
        aria-pressed={mode === 'hand'}
        onClick={() => onChange('hand')}
      >
        Write by hand
      </button>
      <button
        className={mode === 'agent' ? 'primary' : 'secondary'}
        aria-pressed={mode === 'agent'}
        onClick={() => onChange('agent')}
      >
        {existing ? 'Revise with an agent' : 'Build with an agent'}
      </button>
    </div>
  )
}

// The text of a view or a report of the vault in an editor, checked as it is written, with the rows
// it would give under it.
function ViewEditor({
  kind,
  id,
  original,
  onSaved,
  onCancel,
  onOpen,
}: {
  kind: ViewKind
  id: string
  original: string
  onSaved: () => void
  onCancel: () => void
  onOpen: (page: Page) => void
}) {
  const [text, setText] = useState(original)
  const [mode, setMode] = useState<'hand' | 'agent'>('hand')
  const [replacement, setReplacement] = useState<{ id: number; text: string } | null>(null)
  const [saving, setSaving] = useState(false)
  const [saveError, setSaveError] = useState<string | null>(null)
  const { answer, failure } = useDraftCheck(kind, id, text)
  const current = answer !== null && answer.text === text ? answer : null
  const checking = current === null && failure === null
  const problems = current?.problems ?? []
  const marks = useMemo(
    () => (current === null ? [] : marksFor(text, current.problems)),
    [current, text],
  )
  const page = pageId({ kind, id })

  useEffect(() => {
    setUnsaved(page, text !== original)
  }, [page, text, original])
  useEffect(() => () => setUnsaved(page, false), [page])

  const onChange = useCallback((next: string) => {
    setText(next)
    setSaveError(null)
  }, [])

  const canSave =
    !checking && !saving && failure === null && problems.length === 0 && text !== original

  async function save() {
    setSaving(true)
    setSaveError(null)
    try {
      await transport.writeView({ mode: 'replace', kind, id, previous: original, text })
      setUnsaved(page, false)
      onSaved()
    } catch (error) {
      setSaveError(String(error))
      setSaving(false)
    }
  }

  return (
    <>
      <HowToWrite mode={mode} existing onChange={setMode} />
      {mode === 'agent' && (
        <AgentCard
          definition={kind}
          current={text}
          existing={null}
          onWritten={(written) => setReplacement((r) => ({ id: (r?.id ?? 0) + 1, text: written }))}
        />
      )}
      <div className="view-editor">
        <section className="card" aria-label="Editor">
          <CodeEditor
            initial={original}
            onChange={onChange}
            marks={marks}
            label={`Text of the ${kind} ${id}`}
            replacement={replacement}
          />
          {checking && <p className="muted small">Checking…</p>}
        </section>
        <ViewReference kind={kind} />
      </div>

      <section
        className={problems.length > 0 ? 'alert' : 'card'}
        aria-label="Problems"
        role={problems.length > 0 ? 'alert' : undefined}
      >
        <h2 className="card-title">
          {problems.length > 0 ? 'To fix before it can be saved' : 'Problems'}
        </h2>
        {failure !== null && <p>The program could not be asked: {failure}</p>}
        {failure === null && problems.length === 0 && (
          <p className="muted">{checking ? 'Checking…' : 'None.'}</p>
        )}
        <ProblemList problems={problems} />
        {saveError !== null && <p className="error">{saveError}</p>}
      </section>

      <div className="row actions">
        <button className="secondary" onClick={onCancel}>
          Cancel
        </button>
        <button className="primary" disabled={!canSave} onClick={() => void save()}>
          {saving ? 'Saving…' : 'Save'}
        </button>
      </div>

      <h2 className="card-title">Preview</h2>
      {current !== null && current.problems.length === 0 && (
        <Result kind={kind} id={id} sections={current.sections} onOpen={onOpen} />
      )}
      {current !== null && current.problems.length > 0 && (
        <p className="muted">The rows show once the text has no problems.</p>
      )}
    </>
  )
}

// A view or a report of the vault: what it gives first, then Edit, Save and Delete for the vault's
// own, and Copy to the vault for a shipped one, which can only be read.
export function ViewPage({
  kind,
  id,
  onOpen,
  onChanged,
}: {
  kind: ViewKind
  id: string
  onOpen: (page: Page) => void
  // A definition in the vault was written or removed.
  onChanged: () => void
}) {
  const [editing, setEditing] = useState(false)
  const [busy, setBusy] = useState(false)
  const [actionError, setActionError] = useState<string | null>(null)
  const read = useCallback(() => load(kind, id), [kind, id])
  const { state, reload } = useLoad(read)
  // The vault changed elsewhere: read again, unless it is being edited.
  useWatch('vault', () => {
    if (!editing) reload()
  })

  const changed = () => {
    onChanged()
    reload()
  }

  async function act(action: () => Promise<unknown>) {
    setBusy(true)
    setActionError(null)
    try {
      await action()
      changed()
    } catch (error) {
      setActionError(String(error))
    } finally {
      setBusy(false)
    }
  }

  const head = (definition: ViewDefinition | ReportDefinition | null, actions?: ReactNode) => (
    <div className="page-head">
      <div>
        <p className="eyebrow">
          {LABEL[kind]}
          {definition !== null && (
            <span className="badge">{definition.shipped ? 'shipped' : 'vault'}</span>
          )}
        </p>
        <h1 className="page-title">{id}</h1>
        {definition !== null && definition.description !== '' && (
          <p className="muted">{definition.description}</p>
        )}
      </div>
      {actions !== undefined && (
        <div className="head-actions" role="group" aria-label="Actions">
          {actions}
        </div>
      )}
    </div>
  )

  if (state.status === 'loading') return <p className="muted">Loading…</p>
  if (state.status === 'failed') {
    return (
      <div className="page full">
        {head(null)}
        <p role="alert">
          Could not read the {kind}: {state.error}
        </p>
      </div>
    )
  }
  const { definition, text, sections, runError, views, reports } = state.data
  if (definition === null) {
    return (
      <div className="page full">
        {head(null)}
        <p className="muted">
          There is no {kind} called {id}.
        </p>
      </div>
    )
  }

  if (editing) {
    return (
      <div className="page full">
        {head(definition)}
        <ViewEditor
          kind={kind}
          id={id}
          original={text}
          onOpen={onOpen}
          onCancel={() => setEditing(false)}
          onSaved={() => {
            setEditing(false)
            changed()
          }}
        />
      </div>
    )
  }

  // A shipped definition can be copied only when the vault has no view or report with its id.
  const copyBlocked = definition.shipped ? idTakenInVault(kind, id, views, reports) : null

  function remove() {
    const users = kind === 'view' ? reportsUsing(reports, id).map((r) => r.id) : []
    const question =
      users.length === 0
        ? `Delete the ${kind} ${id} from the vault?`
        : `Delete the view ${id} from the vault? These reports use it: ${users.join(', ')}.`
    if (!window.confirm(question)) return
    void act(() => transport.writeView({ mode: 'delete', kind, id }))
  }

  return (
    <div className="page full">
      {head(
        definition,
        <>
          {definition.shipped ? (
            <button
              className="secondary"
              disabled={busy || copyBlocked !== null}
              onClick={() => void act(() => transport.writeView({ mode: 'new', kind, id, text }))}
            >
              Copy to the vault
            </button>
          ) : (
            <>
              <button className="secondary" disabled={busy} onClick={() => setEditing(true)}>
                Edit
              </button>
              <button className="secondary" disabled={busy} onClick={remove}>
                Delete
              </button>
            </>
          )}
        </>,
      )}
      {copyBlocked !== null && (
        <p className="error" role="alert">
          It cannot be copied: {copyBlocked}
        </p>
      )}
      {definition.shipped && (
        <p className="muted small">
          This {kind} is shipped with Synapse and can only be read. Copy it to the vault to change
          it; the copy then takes its place.
        </p>
      )}
      {actionError !== null && (
        <p className="error" role="alert">
          {actionError}
        </p>
      )}
      {runError !== null ? (
        <p role="alert">
          The {kind} cannot run: {runError}
        </p>
      ) : (
        <Result kind={kind} id={id} sections={sections} onOpen={onOpen} />
      )}
      {/* The text it is written in, shipped or the vault's own, as a definition shows its source. */}
      <section className="card" aria-label="Source">
        <h2 className="card-title">Source</h2>
        <CodeEditor key={text} initial={text} label="Source text" language="synapse" readOnly />
      </section>
    </div>
  )
}

interface NewAnswer {
  text: string
  // The id the text declares; null when it does not declare one view or report of the kind.
  id: string | null
  problems: Problem[]
  sections: SearchSection[]
}

function problem(message: string): Problem {
  return { severity: 'error', file: null, line: null, column: null, message }
}

// What the program says about a new draft, a moment after it stops changing: its problems, the id
// it declares and, when it declares one view or report of the kind, the rows it would give.
function useNewDraftCheck(kind: ViewKind, text: string) {
  const [answer, setAnswer] = useState<NewAnswer | null>(null)
  const [failure, setFailure] = useState<string | null>(null)
  const latest = useRef(0)

  useEffect(() => {
    const mine = ++latest.current
    const timer = setTimeout(() => {
      const ask = async (): Promise<NewAnswer> => {
        const check = await checkDraft(transport, text)
        if (check.problems.length > 0) {
          return { text, id: null, problems: check.problems, sections: [] }
        }
        const [declared, ...more] = check.definitions
        if (declared === undefined) {
          return {
            text,
            id: null,
            problems: [problem(`The text declares no ${kind}.`)],
            sections: [],
          }
        }
        if (more.length > 0) {
          const one = problem('The text declares more than one definition; a file holds one.')
          return { text, id: null, problems: [one], sections: [] }
        }
        if (declared.kind !== kind) {
          const other = problem(`The text declares a ${declared.kind}, not a ${kind}.`)
          return { text, id: null, problems: [other], sections: [] }
        }
        const preview = await previewSource(transport, kind, declared.id, text)
        return { text, id: declared.id, problems: preview.problems, sections: preview.sections }
      }
      ask()
        .then((next) => {
          if (latest.current !== mine) return
          setAnswer(next)
          setFailure(null)
        })
        .catch((error: unknown) => {
          if (latest.current === mine) setFailure(String(error))
        })
    }, DEBOUNCE_MS)
    return () => clearTimeout(timer)
  }, [kind, text])

  return { answer, failure }
}

// A new view or report of the vault: written by hand in the editor, or described for an agent whose
// text goes into the editor to be read first. Save writes it into the vault's own folder.
export function NewViewPage({
  kind,
  onCreated,
  onOpen,
  onCancel,
}: {
  kind: ViewKind
  // The new view or report was saved; its page takes the place of this one.
  onCreated: (page: Page) => void
  onOpen: (page: Page) => void
  // Nothing is saved, and the page closes.
  onCancel: () => void
}) {
  const [mode, setMode] = useState<'hand' | 'agent'>('hand')
  const initial = useMemo(
    () => templateFor(kind, kind === 'view' ? 'New_View' : 'New_Report'),
    [kind],
  )
  const [text, setText] = useState(initial)
  const [replacement, setReplacement] = useState<{ id: number; text: string } | null>(null)
  const [saving, setSaving] = useState(false)
  const [saveError, setSaveError] = useState<string | null>(null)
  const lists = useLoad(
    useCallback(async () => {
      const [views, reports] = await Promise.all([listViews(transport), listReports(transport)])
      return { views, reports }
    }, []),
  ).state
  const { answer, failure } = useNewDraftCheck(kind, text)
  const current = answer !== null && answer.text === text ? answer : null
  const checking = current === null && failure === null
  const id = current?.id ?? null
  const same =
    id === null || lists.status !== 'ready'
      ? undefined
      : (kind === 'view' ? lists.data.views : lists.data.reports).find((d) => d.id === id)
  const taken =
    id === null || lists.status !== 'ready'
      ? null
      : idTakenInVault(kind, id, lists.data.views, lists.data.reports)
  const problems = [...(current?.problems ?? []), ...(taken === null ? [] : [problem(taken)])]
  const marks = useMemo(
    () => (current === null ? [] : marksFor(text, current.problems)),
    [current, text],
  )
  const page = pageId({ kind: 'new-view', view: kind })

  useEffect(() => {
    setUnsaved(page, text !== initial)
  }, [page, text, initial])
  useEffect(() => () => setUnsaved(page, false), [page])

  const onChange = useCallback((next: string) => {
    setText(next)
    setSaveError(null)
  }, [])

  const canSave = id !== null && !checking && !saving && failure === null && problems.length === 0

  async function save() {
    if (id === null) return
    setSaving(true)
    setSaveError(null)
    try {
      await transport.writeView({ mode: 'new', kind, id, text })
      setUnsaved(page, false)
      onCreated({ kind, id })
    } catch (error) {
      setSaveError(String(error))
      setSaving(false)
    }
  }

  const existing =
    lists.status === 'ready'
      ? {
          definitions: [
            ...lists.data.views.map((v) => ({ name: v.id, kind: 'view' as const })),
            ...lists.data.reports.map((r) => ({ name: r.id, kind: 'report' as const })),
          ],
        }
      : null

  return (
    <div className="page full">
      <div className="page-head">
        <div>
          <p className="eyebrow">Create</p>
          <h1 className="page-title">New {kind}</h1>
          <p className="muted">
            {id === null
              ? `The name is in the text, after ${LABEL[kind]}.`
              : `Saved as .synapse/${kind}s/${id}.synapse in the vault.`}
          </p>
        </div>
      </div>

      <HowToWrite mode={mode} existing={false} onChange={setMode} />
      {mode === 'agent' && (
        <AgentCard
          definition={kind}
          existing={existing}
          onWritten={(written) => setReplacement((r) => ({ id: (r?.id ?? 0) + 1, text: written }))}
        />
      )}

      <div className="view-editor">
        <section className="card" aria-label="Editor">
          <CodeEditor
            initial={initial}
            onChange={onChange}
            marks={marks}
            label={`Text of the new ${kind}`}
            replacement={replacement}
          />
          {checking && <p className="muted small">Checking…</p>}
        </section>
        <ViewReference kind={kind} />
      </div>

      <section
        className={problems.length > 0 ? 'alert' : 'card'}
        aria-label="Problems"
        role={problems.length > 0 ? 'alert' : undefined}
      >
        <h2 className="card-title">
          {problems.length > 0 ? 'To fix before it can be saved' : 'Problems'}
        </h2>
        {failure !== null && <p>The program could not be asked: {failure}</p>}
        {failure === null && problems.length === 0 && (
          <p className="muted">{checking ? 'Checking…' : 'None.'}</p>
        )}
        <ProblemList problems={problems} />
        {same !== undefined && same.shipped && taken === null && (
          <p className="muted small">
            Saved, it takes the place of the shipped {kind} {same.id}.
          </p>
        )}
        {saveError !== null && <p className="error">{saveError}</p>}
      </section>

      <div className="row actions">
        <button className="secondary" onClick={onCancel}>
          Cancel
        </button>
        <button className="primary" disabled={!canSave} onClick={() => void save()}>
          {saving ? 'Saving…' : 'Save'}
        </button>
      </div>

      <h2 className="card-title">Preview</h2>
      {current !== null && id !== null && current.problems.length === 0 ? (
        <Result kind={kind} id={id} sections={current.sections} onOpen={onOpen} />
      ) : (
        <p className="muted">The rows show once the text has no problems.</p>
      )}
    </div>
  )
}
