import { useCallback, useEffect, useState, type SubmitEvent } from 'react'
import type { HomeCard, HomeView } from '../../shared/transport.ts'
import { listDefinitions } from '../domain/definitions.ts'
import { cardInputToSave, viewFields, type ViewFields } from '../domain/home-cards.ts'
import { describePipeline, type InputDeclaration } from '../domain/pipelines.ts'
import type { RunInput } from '../domain/run-input.ts'
import { transport } from '../transport/index.ts'
import { useLoad } from '../state/useLoad.ts'
import { RunInputEditor } from './RunInputEditor.tsx'

// A new Home card or the change of one: the pipeline it runs, its title, the run's input when the
// pipeline declares one, and how the result is shown. Field names are chosen from what the
// pipeline's final steps declare, never typed.

type Layout = HomeView['layout']

interface ListChoice {
  items: string
  title: string
  subtitle: string
  link: string
  badge: string
  tone: string
  link2: string
  link2Label: string
  details: string
  detailsLabel: string
  group: string
}

interface TileChoice {
  label: string
  tone: string
}

// What the pipeline offers to the form, once it is read.
type Read =
  | { status: 'none' }
  | { status: 'loading' }
  | { status: 'failed'; error: string }
  | { status: 'ready'; fields: ViewFields; input: InputDeclaration | null }

const noList: ListChoice = {
  items: '',
  title: '',
  subtitle: '',
  link: '',
  badge: '',
  tone: '',
  link2: '',
  link2Label: '',
  details: '',
  detailsLabel: '',
  group: '',
}

function listOf(view: HomeView | undefined): ListChoice {
  if (view?.layout !== 'list') return noList
  return {
    items: view.items,
    title: view.title,
    subtitle: view.subtitle ?? '',
    link: view.link ?? '',
    badge: view.badge ?? '',
    tone: view.tone ?? '',
    link2: view.link2 ?? '',
    link2Label: view.link2Label ?? '',
    details: view.details ?? '',
    detailsLabel: view.detailsLabel ?? '',
    group: view.group ?? '',
  }
}

function tilesOf(view: HomeView | undefined): Map<string, TileChoice> {
  if (view?.layout !== 'tiles') return new Map()
  return new Map(
    view.tiles.map((tile) => [tile.field, { label: tile.label, tone: tile.tone ?? '' }]),
  )
}

// The names offered in a choice, with the one chosen now kept even when the pipeline no longer
// declares it.
function offered(names: readonly string[], chosen: string): string[] {
  return chosen === '' || names.includes(chosen) ? [...names] : [chosen, ...names]
}

function optional(value: string): string | undefined {
  return value === '' ? undefined : value
}

function FieldChoice({
  label,
  names,
  value,
  required,
  onChange,
}: {
  label: string
  names: readonly string[]
  value: string
  required: boolean
  onChange: (value: string) => void
}) {
  return (
    <label className="field">
      <span className="muted small">{label}</span>
      <select aria-label={label} value={value} onChange={(event) => onChange(event.target.value)}>
        <option value="">{required ? 'Choose a field' : 'None'}</option>
        {offered(names, value).map((name) => (
          <option key={name} value={name}>
            {name}
          </option>
        ))}
      </select>
    </label>
  )
}

export function HomeCardForm({
  card,
  onSave,
  onCancel,
}: {
  // The card to change, or null for a new one.
  card: HomeCard | null
  onSave: (card: HomeCard) => Promise<void>
  onCancel: () => void
}) {
  const loadPipelines = useCallback(
    async () =>
      (await listDefinitions(transport)).filter((d) => d.kind === 'pipeline').map((d) => d.name),
    [],
  )
  const { state: pipelines } = useLoad(loadPipelines)
  const [pipeline, setPipeline] = useState(card?.pipeline ?? '')
  const [title, setTitle] = useState(card?.title ?? '')
  const [layout, setLayout] = useState<Layout>(card?.view.layout ?? 'list')
  const [list, setList] = useState<ListChoice>(() => listOf(card?.view))
  const [tiles, setTiles] = useState<Map<string, TileChoice>>(() => tilesOf(card?.view))
  const [input, setInput] = useState<RunInput>({ ok: true, value: undefined })
  const [read, setRead] = useState<Read>({ status: 'none' })
  const [failure, setFailure] = useState<string | null>(null)
  const [saving, setSaving] = useState(false)

  useEffect(() => {
    if (pipeline === '') {
      setRead({ status: 'none' })
      return
    }
    let current = true
    setRead({ status: 'loading' })
    describePipeline(transport, pipeline)
      .then((described) => {
        if (!current) return
        if (!described.ok) {
          setRead({
            status: 'failed',
            error: described.problems.map((p) => p.message).join(' '),
          })
          return
        }
        setRead({
          status: 'ready',
          fields: viewFields(described.description),
          input: described.description.input,
        })
      })
      .catch((error: unknown) => current && setRead({ status: 'failed', error: String(error) }))
    return () => {
      current = false
    }
  }, [pipeline])

  const fields: ViewFields =
    read.status === 'ready' ? read.fields : { lists: [], integers: [], strings: [] }
  const declared = read.status === 'ready' ? read.input : null
  const itemFields = fields.lists.find((l) => l.name === list.items)?.itemFields ?? []

  function chooseList(change: Partial<ListChoice>) {
    setList((last) => ({ ...last, ...change }))
    setFailure(null)
  }

  function view(): HomeView | string {
    if (layout === 'text') return { layout: 'text' }
    if (layout === 'tiles') {
      if (tiles.size === 0) return 'Choose at least one count to show.'
      const chosen = [...tiles].map(([field, { label, tone }]) => ({
        field,
        label: label.trim() === '' ? field : label.trim(),
        tone: optional(tone),
      }))
      return { layout: 'tiles', tiles: chosen }
    }
    if (list.items === '' || list.title === '') {
      return 'Choose the list and the field that is the title of a row.'
    }
    const link2Label = list.link2Label.trim()
    if (list.link2 !== '' && (link2Label === '' || link2Label.length > 40)) {
      return 'Give the second link a label of 1 to 40 characters.'
    }
    const detailsLabel = list.detailsLabel.trim()
    if (list.details !== '' && (detailsLabel === '' || detailsLabel.length > 40)) {
      return 'Give the details a label of 1 to 40 characters.'
    }
    return {
      layout: 'list',
      items: list.items,
      title: list.title,
      subtitle: optional(list.subtitle),
      link: optional(list.link),
      badge: optional(list.badge),
      tone: optional(list.tone),
      link2: optional(list.link2),
      link2Label: list.link2 === '' ? undefined : link2Label,
      details: optional(list.details),
      detailsLabel: list.details === '' ? undefined : detailsLabel,
      group: optional(list.group),
    }
  }

  async function submit(event: SubmitEvent<HTMLFormElement>) {
    event.preventDefault()
    if (pipeline === '') return setFailure('Choose a pipeline.')
    if (title.trim() === '') return setFailure('Give the card a title.')
    const chosen = view()
    if (typeof chosen === 'string') return setFailure(chosen)
    if (read.status === 'none') return setFailure('Choose a pipeline.')
    const toSave = cardInputToSave({
      card,
      pipeline,
      read: read.status,
      declaresInput: declared !== null,
      typed: input,
    })
    if (!toSave.ok) return setFailure(toSave.error)
    setSaving(true)
    try {
      await onSave({
        id: card?.id ?? crypto.randomUUID(),
        pipeline,
        title: title.trim(),
        input: toSave.input,
        view: chosen,
      })
    } catch (error) {
      setFailure(`Not saved: ${String(error)}`)
      setSaving(false)
    }
  }

  const names = pipelines.status === 'ready' ? pipelines.data : []

  return (
    <form
      className="card"
      aria-label={card === null ? 'New card' : `Card ${card.title}`}
      onSubmit={(event) => void submit(event)}
    >
      <h2 className="card-title">{card === null ? 'New card' : 'Change the card'}</h2>
      <label className="field">
        <span className="muted small">Pipeline</span>
        <select
          aria-label="Pipeline"
          value={pipeline}
          onChange={(event) => {
            setPipeline(event.target.value)
            setList(noList)
            setTiles(new Map())
            setFailure(null)
          }}
        >
          <option value="">
            {pipelines.status === 'loading' ? 'Reading the pipelines…' : 'Choose a pipeline'}
          </option>
          {offered(names, pipeline).map((name) => (
            <option key={name} value={name}>
              {name}
            </option>
          ))}
        </select>
      </label>
      {pipelines.status === 'failed' && (
        <p className="error" role="alert">
          The pipelines could not be listed: {pipelines.error}
        </p>
      )}
      <label className="field">
        <span className="muted small">Title</span>
        <input
          type="text"
          aria-label="Title"
          maxLength={200}
          value={title}
          placeholder="For example: Open pull requests"
          onChange={(event) => {
            setTitle(event.target.value)
            setFailure(null)
          }}
        />
      </label>
      {read.status === 'loading' && <p className="muted">Reading the pipeline…</p>}
      {read.status === 'failed' && (
        <p className="warn-line" role="status">
          The pipeline could not be read, so no fields are offered: {read.error}
        </p>
      )}
      {read.status === 'ready' && declared !== null && (
        <RunInputEditor
          key={pipeline}
          pipeline={pipeline}
          declaration={declared}
          value={card !== null && card.pipeline === pipeline ? card.input : undefined}
          onChange={(typed) => {
            setInput(typed)
            setFailure(null)
          }}
        />
      )}
      <label className="field">
        <span className="muted small">Show the result as</span>
        <select
          aria-label="Show the result as"
          value={layout}
          onChange={(event) => {
            setLayout(event.target.value as Layout)
            setFailure(null)
          }}
        >
          <option value="list">A list</option>
          <option value="tiles">Counts</option>
          <option value="text">The summary, as text</option>
        </select>
      </label>
      {layout === 'list' && (
        <>
          <FieldChoice
            label="The list"
            names={fields.lists.map((l) => l.name)}
            value={list.items}
            required
            onChange={(items) => chooseList({ ...noList, items })}
          />
          <FieldChoice
            label="Title of a row"
            names={itemFields}
            value={list.title}
            required
            onChange={(value) => chooseList({ title: value })}
          />
          <FieldChoice
            label="Line under the title"
            names={itemFields}
            value={list.subtitle}
            required={false}
            onChange={(value) => chooseList({ subtitle: value })}
          />
          <FieldChoice
            label="Link of a row"
            names={itemFields}
            value={list.link}
            required={false}
            onChange={(value) => chooseList({ link: value })}
          />
          <FieldChoice
            label="Second link"
            names={itemFields}
            value={list.link2}
            required={false}
            onChange={(value) => chooseList({ link2: value })}
          />
          {list.link2 !== '' && (
            <label className="field">
              <span className="muted small">Label of the second link</span>
              <input
                type="text"
                aria-label="Label of the second link"
                maxLength={40}
                value={list.link2Label}
                placeholder="For example: Build"
                onChange={(event) => chooseList({ link2Label: event.target.value })}
              />
            </label>
          )}
          <FieldChoice
            label="Details, folded"
            names={itemFields}
            value={list.details}
            required={false}
            onChange={(value) => chooseList({ details: value })}
          />
          {list.details !== '' && (
            <label className="field">
              <span className="muted small">Label of the details</span>
              <input
                type="text"
                aria-label="Label of the details"
                maxLength={40}
                value={list.detailsLabel}
                placeholder="For example: Last comment"
                onChange={(event) => chooseList({ detailsLabel: event.target.value })}
              />
            </label>
          )}
          <FieldChoice
            label="Badge"
            names={itemFields}
            value={list.badge}
            required={false}
            onChange={(value) => chooseList({ badge: value })}
          />
          <FieldChoice
            label="Badge colour from"
            names={itemFields}
            value={list.tone}
            required={false}
            onChange={(value) => chooseList({ tone: value })}
          />
          <FieldChoice
            label="Group rows by"
            names={itemFields}
            value={list.group}
            required={false}
            onChange={(value) => chooseList({ group: value })}
          />
        </>
      )}
      {layout === 'tiles' && (
        <fieldset>
          <legend className="muted small">Counts to show</legend>
          {fields.integers.length === 0 && tiles.size === 0 && (
            <p className="muted">The pipeline declares no whole-number fields.</p>
          )}
          {[...new Set([...fields.integers, ...tiles.keys()])].map((field) => {
            const chosenTile = tiles.get(field)
            return (
              <div key={field} className="row">
                <label>
                  <input
                    type="checkbox"
                    checked={tiles.has(field)}
                    onChange={(event) => {
                      const next = new Map(tiles)
                      if (event.target.checked) next.set(field, { label: field, tone: '' })
                      else next.delete(field)
                      setTiles(next)
                      setFailure(null)
                    }}
                  />{' '}
                  <span className="mono">{field}</span>
                </label>
                {chosenTile !== undefined && (
                  <>
                    <input
                      type="text"
                      aria-label={`Label of ${field}`}
                      value={chosenTile.label}
                      onChange={(event) =>
                        setTiles(
                          new Map(tiles).set(field, { ...chosenTile, label: event.target.value }),
                        )
                      }
                    />
                    <label className="field">
                      <span className="muted small">Colour from</span>
                      <select
                        aria-label={`Colour of ${field}`}
                        value={chosenTile.tone}
                        onChange={(event) =>
                          setTiles(
                            new Map(tiles).set(field, { ...chosenTile, tone: event.target.value }),
                          )
                        }
                      >
                        <option value="">None</option>
                        {offered(fields.strings, chosenTile.tone).map((name) => (
                          <option key={name} value={name}>
                            {name}
                          </option>
                        ))}
                      </select>
                    </label>
                  </>
                )}
              </div>
            )
          })}
        </fieldset>
      )}
      {failure !== null && (
        <p className="error" role="alert">
          {failure}
        </p>
      )}
      <div className="row">
        <button type="submit" className="primary" disabled={saving}>
          {saving ? 'Saving…' : 'Save the card'}
        </button>
        <button type="button" className="secondary" onClick={onCancel}>
          Cancel
        </button>
      </div>
    </form>
  )
}
