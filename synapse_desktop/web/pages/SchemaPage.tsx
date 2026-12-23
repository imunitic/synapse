import { type ReactNode, useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { marksFor } from '../domain/drafts.ts'
import type { Problem } from '../domain/pipelines.ts'
import type { SchemaKind } from '../domain/schema-reference.ts'
import {
  checkSchema,
  deleteOverride,
  deleteSchema,
  isShipped,
  listSchemas,
  newOverride,
  newSchema,
  overrideStart,
  saveOverride,
  saveSchema,
  schemaHealth,
  showSchema,
  type ListedSchema,
  type SchemaHealth,
  type SchemaOverride,
  type SchemaSummary,
  type ShownSchema,
} from '../domain/schemas.ts'
import { transport } from '../transport/index.ts'
import { AgentCard } from '../components/AgentCard.tsx'
import { CodeEditor } from '../components/CodeEditor.tsx'
import { SchemaReference } from '../components/SchemaReference.tsx'
import { pageId, type Page } from '../state/state.ts'
import { setUnsaved } from '../state/unsaved-pages.ts'
import { useLoad } from '../state/useLoad.ts'
import { useWatch } from '../state/useWatch.ts'
import { HowToWrite, ProblemList } from './ViewPage.tsx'

const DEBOUNCE_MS = 300

// A kind as `synapse schema new` takes it: lower case words joined by `-`, such as meeting-note.
const KIND = /^[a-z][a-z0-9-]*$/

interface Loaded {
  // The schema as the list has it; null when there is no schema with the id.
  listed: ListedSchema | null
  shown: ShownSchema | null
  // How its notes fare, or why that could not be found out.
  health: { status: 'ready'; data: SchemaHealth } | { status: 'failed'; error: string }
}

async function load(id: string): Promise<Loaded> {
  const all = await listSchemas(transport)
  const rows = all.filter((s) => s.id === id)
  const [first] = rows
  if (first === undefined) {
    return {
      listed: null,
      shown: null,
      health: { status: 'ready', data: { passing: 0, failing: [] } },
    }
  }
  const shown = await showSchema(transport, id)
  // The vault file and the shipped schema may share an id; the page is the one `show` found.
  const listed = rows.find((s) => s.source === shown.source) ?? first
  try {
    const data = await schemaHealth(transport, id, listed.notes)
    return { listed, shown, health: { status: 'ready', data } }
  } catch (error) {
    return { listed, shown, health: { status: 'failed', error: String(error) } }
  }
}

function notesCount(count: number): string {
  return count === 1 ? 'one note' : `${count} notes`
}

// The count with its verb: "one note passes", "two notes pass".
function notesDoing(count: number, one: string, many: string): string {
  return `${notesCount(count)} ${count === 1 ? one : many}`
}

// What the schema asks of a note, in words.
function Summary({ summary }: { summary: SchemaSummary }) {
  return (
    <section className="card" aria-label="What it asks for">
      <h2 className="card-title">What it asks for</h2>
      {summary.id_field !== null && (
        <p className="small">
          A note's id is in the field <span className="mono">{summary.id_field}</span>.
        </p>
      )}
      {summary.status !== null && (
        <p className="small">
          A note's status is in the{' '}
          {'field' in summary.status ? (
            <>
              field <span className="mono">{summary.status.field}</span>
            </>
          ) : (
            <>
              section <span className="mono">{summary.status.section}</span>
            </>
          )}
          .
        </p>
      )}
      {summary.fields.length > 0 && (
        <>
          <h3 className="panel-subtitle">Fields</h3>
          <ul aria-label="Fields">
            {summary.fields.map((field) => (
              <li key={field.name}>
                <span className="mono">{field.name}</span>{' '}
                <span className="muted small">
                  {field.type}
                  {field.required ? ', required' : ''}
                  {field.rules.length > 0 ? `, ${field.rules.join(', ')}` : ''}
                </span>
                {field.description !== null && <span className="small"> {field.description}</span>}
              </li>
            ))}
          </ul>
        </>
      )}
      {summary.sections.length > 0 && (
        <>
          <h3 className="panel-subtitle">Sections</h3>
          <ul aria-label="Sections">
            {summary.sections.map((section, index) => (
              <li key={index}>
                <span className="mono">
                  {'#'.repeat(section.level)} {section.title ?? section.title_pattern ?? ''}
                </span>{' '}
                <span className="muted small">
                  {[
                    section.required ? 'required' : 'optional',
                    section.repeatable ? 'repeatable' : null,
                    section.parent !== null ? `under ${section.parent}` : null,
                  ]
                    .filter((word) => word !== null)
                    .join(', ')}
                </span>
              </li>
            ))}
          </ul>
        </>
      )}
      {summary.checks.length > 0 && (
        <>
          <h3 className="panel-subtitle">Checks</h3>
          <ul aria-label="Checks">
            {summary.checks.map((check, index) => (
              <li key={index}>
                {check.name !== null && <span className="mono">{check.name}</span>}{' '}
                <span className="small">{check.message ?? ''}</span>
              </li>
            ))}
          </ul>
        </>
      )}
      {summary.lints.length > 0 && (
        <>
          <h3 className="panel-subtitle">Lints</h3>
          <ul aria-label="Lints">
            {summary.lints.map((lint, index) => (
              <li key={index}>
                {lint.name !== null && <span className="mono">{lint.name}</span>}{' '}
                {lint.severity !== null && <span className="muted small">{lint.severity}</span>}{' '}
                <span className="small">{lint.message ?? ''}</span>
              </li>
            ))}
          </ul>
        </>
      )}
    </section>
  )
}

// How the notes that declare the schema fare, each failing one with its first problem.
function Health({ health, onOpen }: { health: Loaded['health']; onOpen: (page: Page) => void }) {
  return (
    <section className="card" aria-label="Health">
      <h2 className="card-title">Health</h2>
      {health.status === 'failed' ? (
        <p role="alert">Could not check the notes: {health.error}</p>
      ) : (
        <>
          <p className="small">
            {notesDoing(health.data.passing, 'passes', 'pass')},{' '}
            {notesDoing(health.data.failing.length, 'fails', 'fail')}.
          </p>
          {health.data.failing.length > 0 && (
            <ul aria-label="Failing notes">
              {health.data.failing.map((note) => (
                <li key={note.path}>
                  <button
                    className="link mono"
                    onClick={() => onOpen({ kind: 'note', path: note.path })}
                  >
                    {note.path}
                  </button>
                  <span className="muted small"> {note.message}</span>
                </li>
              ))}
            </ul>
          )}
        </>
      )}
    </section>
  )
}

interface Checked {
  text: string
  problems: Problem[]
}

// What `synapse schema check` says about a text, a moment after it stops changing. An answer carries
// the text it is for, so that one for an older text is not taken for the text there is now.
function useSchemaCheck(text: string) {
  const [answer, setAnswer] = useState<Checked | null>(null)
  const [failure, setFailure] = useState<string | null>(null)
  const latest = useRef(0)

  useEffect(() => {
    const mine = ++latest.current
    const timer = setTimeout(() => {
      checkSchema(transport, text)
        .then((problems) => {
          if (latest.current !== mine) return
          setAnswer({ text, problems })
          setFailure(null)
        })
        .catch((error: unknown) => {
          if (latest.current === mine) setFailure(String(error))
        })
    }, DEBOUNCE_MS)
    return () => clearTimeout(timer)
  }, [text])

  return { answer, failure }
}

// The text of a vault schema, or of the vault's override of a shipped one, in an editor, checked
// as it is written, by hand or by an agent. Save writes it with `write`; over a file that was read,
// it is refused when the file changed since.
function SchemaEditor({
  id,
  original,
  isNew,
  startWith,
  written,
  label,
  write,
  onSaved,
  onCancel,
}: {
  id: string
  original: string
  // The schema was just written by `schema new`, with its starting text.
  isNew: boolean
  startWith: 'hand' | 'agent'
  written: SchemaKind
  // What the editor holds, for its label.
  label: string
  write: (text: string) => Promise<unknown>
  onSaved: () => void
  onCancel: () => void
}) {
  const [text, setText] = useState(original)
  const [mode, setMode] = useState<'hand' | 'agent'>(startWith)
  const [replacement, setReplacement] = useState<{ id: number; text: string } | null>(null)
  const [saving, setSaving] = useState(false)
  const [saveError, setSaveError] = useState<string | null>(null)
  const { answer, failure } = useSchemaCheck(text)
  const current = answer !== null && answer.text === text ? answer : null
  const checking = current === null && failure === null
  const problems = current?.problems ?? []
  const marks = useMemo(
    () => (current === null ? [] : marksFor(text, current.problems)),
    [current, text],
  )
  const page = pageId(isNew ? { kind: 'new-schema' } : { kind: 'schema', id })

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
      await write(text)
      setUnsaved(page, false)
      onSaved()
    } catch (error) {
      setSaveError(String(error))
      setSaving(false)
    }
  }

  return (
    <>
      <HowToWrite mode={mode} existing={!isNew} onChange={setMode} />
      {mode === 'agent' && (
        // The agent is given the text in the editor: for a new schema the starting text, which
        // already has the schema's name and id.
        <AgentCard
          definition="schema"
          current={text}
          existing={{ definitions: [] }}
          onWritten={(written) => setReplacement((r) => ({ id: (r?.id ?? 0) + 1, text: written }))}
        />
      )}
      <section className="card" aria-label="Editor">
        <CodeEditor
          initial={original}
          onChange={onChange}
          marks={marks}
          label={label}
          language="synapse"
          replacement={replacement}
        />
        {checking && <p className="muted small">Checking…</p>}
      </section>
      <SchemaReference kind={written} />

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
          {isNew ? 'Keep the starting text' : 'Cancel'}
        </button>
        <button className="primary" disabled={!canSave} onClick={() => void save()}>
          {saving ? 'Saving…' : 'Save'}
        </button>
      </div>
    </>
  )
}

// The parts an override names, each by kind and name with what it sets:
// `Lint No_Hard_Wrap: Severity Error`.
function OverrideParts({ parts }: { parts: SchemaOverride['parts'] }) {
  if (parts.length === 0) return <p className="muted small">It names no part yet.</p>
  return (
    <ul aria-label="Parts it changes">
      {parts.map((part, index) => (
        <li key={index}>
          <span className="mono">
            {part.kind} {part.name}
          </span>
          {part.attributes.length > 0 && (
            <span className="small">
              :{' '}
              {part.attributes
                .map((attribute) => `${attribute.name} ${attribute.value}`)
                .join(', ')}
            </span>
          )}
        </li>
      ))}
    </ul>
  )
}

// The vault's override of a shipped schema: its text and the parts it changes.
function OverrideSection({
  override,
  busy,
  onEdit,
  onDelete,
}: {
  override: SchemaOverride
  busy: boolean
  onEdit: () => void
  onDelete: () => void
}) {
  return (
    <section className="card" aria-label="Override">
      <h2 className="card-title">Override</h2>
      <p className="muted small">
        The vault changes this schema with <span className="mono">{override.path}</span>. What it
        asks for and its health above are those of the schema with the override applied.
      </p>
      <OverrideParts parts={override.parts} />
      <CodeEditor
        key={override.text}
        initial={override.text}
        label="Override text"
        language="synapse"
        readOnly
      />
      <div className="row" role="group" aria-label="Override actions">
        <button className="secondary" disabled={busy} onClick={onEdit}>
          Edit the override
        </button>
        <button className="secondary" disabled={busy} onClick={onDelete}>
          Delete the override
        </button>
      </div>
    </section>
  )
}

// A note schema: its text, what it asks for in words, and how the notes that declare it fare. A
// schema of the vault can be edited and deleted. A shipped one cannot, but the vault can change it
// with an override, which can be made, edited and deleted here.
export function SchemaPage({
  id,
  onOpen,
  onChanged,
}: {
  id: string
  onOpen: (page: Page) => void
  // A schema in the vault was written or removed.
  onChanged: () => void
}) {
  const [editing, setEditing] = useState<'schema' | 'override' | null>(null)
  const [busy, setBusy] = useState(false)
  const [actionError, setActionError] = useState<string | null>(null)
  const read = useCallback(() => load(id), [id])
  const { state, reload } = useLoad(read)
  // The vault changed elsewhere: read again, unless it is being edited.
  useWatch('vault', () => {
    if (editing === null) reload()
  })

  const head = (listed: ListedSchema | null, actions?: ReactNode) => (
    <div className="page-head">
      <div>
        <p className="eyebrow">
          Schema
          {listed !== null && (
            <span className="badge">{isShipped(listed) ? 'shipped' : 'vault'}</span>
          )}
        </p>
        <h1 className="page-title">{id}</h1>
        {listed !== null && <p className="muted small mono">{listed.path}</p>}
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
        <p role="alert">Could not read the schema: {state.error}</p>
      </div>
    )
  }
  const { listed, shown, health } = state.data
  if (listed === null || shown === null) {
    return (
      <div className="page full">
        {head(null)}
        <p className="muted">There is no schema called {id}.</p>
      </div>
    )
  }
  const shipped = isShipped(listed)

  const saved = () => {
    setEditing(null)
    onChanged()
    reload()
  }

  if (editing === 'schema' && !shipped) {
    return (
      <div className="page full">
        {head(listed)}
        <SchemaEditor
          id={id}
          original={shown.text}
          isNew={false}
          startWith="hand"
          written="schema"
          label={`Text of the schema ${id}`}
          write={(text) => saveSchema(transport, id, shown.text, text)}
          onCancel={() => setEditing(null)}
          onSaved={saved}
        />
      </div>
    )
  }

  if (editing === 'override' && shipped) {
    const override = shown.override
    // A new override starts with the schema's part names; Save writes it only once it changed.
    const original = override?.text ?? overrideStart(shown)
    return (
      <div className="page full">
        {head(listed)}
        <p className="muted small">
          {override === null ? 'A new override' : 'The override'} of {id}, in the vault at{' '}
          <span className="mono">.synapse/schema-overrides/{id}.synapse</span>. It names the parts
          it changes; the others stay as the shipped schema has them.
        </p>
        <SchemaEditor
          id={id}
          original={original}
          isNew={false}
          startWith="hand"
          written="override"
          label={`Text of the override of ${id}`}
          write={(text) =>
            override === null
              ? newOverride(transport, id, text)
              : saveOverride(transport, id, override.text, text)
          }
          onCancel={() => setEditing(null)}
          onSaved={saved}
        />
      </div>
    )
  }

  async function remove(declaring: number) {
    const question =
      declaring === 0
        ? `Delete the schema ${id} from the vault? No note declares it.`
        : `Delete the schema ${id} from the vault? ${declaring === 1 ? 'One note declares' : `${declaring} notes declare`} it, and they can no longer be checked.`
    if (!window.confirm(question)) return
    setBusy(true)
    setActionError(null)
    try {
      await deleteSchema(transport, id)
      onChanged()
      reload()
    } catch (error) {
      setActionError(String(error))
    } finally {
      setBusy(false)
    }
  }

  async function removeOverride() {
    if (!window.confirm(`Delete the override of ${id}? The shipped schema is used as it is again.`))
      return
    setBusy(true)
    setActionError(null)
    try {
      await deleteOverride(transport, id)
      onChanged()
      reload()
    } catch (error) {
      setActionError(String(error))
    } finally {
      setBusy(false)
    }
  }

  return (
    <div className="page full">
      {head(
        listed,
        <>
          <button
            className="secondary"
            disabled={busy}
            onClick={() => onOpen({ kind: 'new-note', schema: id })}
          >
            New note of this kind
          </button>
          {shipped && shown.override === null && (
            <button className="secondary" disabled={busy} onClick={() => setEditing('override')}>
              Change with an override
            </button>
          )}
          {!shipped && (
            <>
              <button className="secondary" disabled={busy} onClick={() => setEditing('schema')}>
                Edit
              </button>
              <button
                className="secondary"
                disabled={busy}
                onClick={() => void remove(listed.notes)}
              >
                Delete
              </button>
            </>
          )}
        </>,
      )}
      {shipped && (
        <p className="muted small">
          This schema is shipped with Synapse, and its text cannot be edited.{' '}
          {shown.override === null
            ? 'An override in the vault can change it for this vault, or a schema of a kind of your own can be made from it.'
            : 'The vault changes it with the override below.'}
        </p>
      )}
      {actionError !== null && (
        <p className="error" role="alert">
          {actionError}
        </p>
      )}
      {shown.problem !== null && (
        <p className="error" role="alert">
          The schema cannot be used: {shown.problem}
        </p>
      )}
      {shown.summary !== null && <Summary summary={shown.summary} />}
      <Health health={health} onOpen={onOpen} />
      {shipped && shown.override !== null && (
        <OverrideSection
          override={shown.override}
          busy={busy}
          onEdit={() => setEditing('override')}
          onDelete={() => void removeOverride()}
        />
      )}
      <section className="card" aria-label="Source">
        <h2 className="card-title">Source</h2>
        <CodeEditor
          key={shown.text}
          initial={shown.text}
          label="Schema text"
          language="synapse"
          readOnly
        />
      </section>
      <SchemaReference kind="schema" />
    </div>
  )
}

interface Made {
  id: string
  path: string
  // The starting text `schema new` wrote.
  text: string
  startWith: 'hand' | 'agent'
}

// Writing a new note schema into the vault: a kind first, which `synapse schema new` makes a
// schema `{kind}/v1` with a starting text; that text is then edited by hand or by an agent.
export function NewSchemaPage({
  onCreated,
  onCancel,
}: {
  // The schema's page takes the place of this one.
  onCreated: (page: Page) => void
  // Nothing is written, and the page closes.
  onCancel: () => void
}) {
  const [kind, setKind] = useState('')
  const [made, setMade] = useState<Made | null>(null)
  const [busy, setBusy] = useState(false)
  const [failure, setFailure] = useState<string | null>(null)
  const valid = KIND.test(kind)

  async function make(startWith: 'hand' | 'agent') {
    setBusy(true)
    setFailure(null)
    try {
      const written = await newSchema(transport, kind)
      const shown = await showSchema(transport, written.id)
      setMade({ id: written.id, path: written.path, text: shown.text, startWith })
    } catch (error) {
      setFailure(String(error))
    } finally {
      setBusy(false)
    }
  }

  const open = (id: string) => onCreated({ kind: 'schema', id })

  return (
    <div className="page full">
      <div className="page-head">
        <div>
          <p className="eyebrow">Schema</p>
          <h1 className="page-title">{made === null ? 'New schema' : made.id}</h1>
          {made !== null && (
            <p className="muted small">
              Written with a starting text at <span className="mono">{made.path}</span>.
            </p>
          )}
        </div>
      </div>
      {made === null ? (
        <>
          <label className="field">
            <span>Kind of note</span>
            <input
              value={kind}
              disabled={busy}
              placeholder="meeting-note"
              onChange={(e) => setKind(e.target.value.trim())}
            />
          </label>
          <p className="muted small">
            Lower case words joined by -, such as meeting-note. The schema is{' '}
            {valid ? kind : '{kind}'}
            /v1, and a note declares it with{' '}
            <span className="mono">schema: {valid ? kind : '{kind}'}/v1</span>.
          </p>
          {kind !== '' && !valid && (
            <p className="error">
              A kind is lower case letters, digits and -, starting with a letter.
            </p>
          )}
          {/* Cancel sits beside the two ways to write it: the form is narrow, and a row of its
              own would put it at the far edge of the page. */}
          <div className="row">
            <div className="row" role="group" aria-label="How to write it">
              <button
                className="secondary"
                disabled={busy || !valid}
                onClick={() => void make('hand')}
              >
                Write by hand
              </button>
              <button
                className="secondary"
                disabled={busy || !valid}
                onClick={() => void make('agent')}
              >
                Build with an agent
              </button>
            </div>
            <button className="secondary" onClick={onCancel}>
              Cancel
            </button>
          </div>
          {failure !== null && (
            <p className="error" role="alert">
              {failure}
            </p>
          )}
        </>
      ) : (
        <SchemaEditor
          id={made.id}
          original={made.text}
          isNew
          startWith={made.startWith}
          written="schema"
          label={`Text of the schema ${made.id}`}
          write={(text) => saveSchema(transport, made.id, made.text, text)}
          onSaved={() => open(made.id)}
          onCancel={() => open(made.id)}
        />
      )}
    </div>
  )
}
