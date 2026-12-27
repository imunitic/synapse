// The form of a Home card.

import { useCallback, useEffect, useState, type SubmitEvent } from 'react'
import type { HomeCard, HomeView } from '../../shared/transport.ts'
import { listDefinitions } from '../domain/definitions.ts'
import {
  cardInputToSave,
  isPipelineCard,
  isReportCard,
  isViewCard,
  reportCardFields,
  reportSectionField,
  viewCardFields,
  viewFields,
  viewRowsField,
  type ViewFields,
} from '../domain/home-cards.ts'
import type { HomeSection } from '../domain/home-layout.ts'
import { listReports, listViews } from '../domain/views.ts'
import { describePipeline, type InputDeclaration } from '../domain/pipelines.ts'
import type { RunInput } from '../domain/run-input.ts'
import { transport } from '../transport/index.ts'
import { useLoad } from '../state/useLoad.ts'
import { RunInputEditor } from './RunInputEditor.tsx'

// A new Home card or the change of one: its source, a pipeline or a view or report of the vault;
// its title; the run's input when the pipeline declares one; the section of Home it shows in; and
// how the result is shown. Field names are chosen from what the pipeline's final steps declare, or
// from the Fields of the view or of the report's views, never typed. A view card's list is always
// its rows; a report card is always a list of its rows grouped by their section.

type Layout = HomeView['layout']
type Source = 'pipeline' | 'view' | 'report'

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
  hint,
  onChange,
}: {
  label: string
  names: readonly string[]
  value: string
  required: boolean
  // A line under the choice that says what it takes.
  hint?: string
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
      {hint !== undefined && <span className="muted small">{hint}</span>}
    </label>
  )
}

// Makes a card or changes one; `onSave` writes it and `onCancel` leaves it as it was.
export function HomeCardForm({
  card,
  section,
  onSave,
  onCancel,
}: {
  // The card to change, or null for a new one.
  card: HomeCard | null
  // The section of Home the card is in now; 'columns' for a new one.
  section: HomeSection
  // `section` is the one the person chose, or null when they left it alone.
  onSave: (card: HomeCard, section: HomeSection | null) => Promise<void>
  onCancel: () => void
}) {
  const loadPipelines = useCallback(
    async () =>
      (await listDefinitions(transport)).filter((d) => d.kind === 'pipeline').map((d) => d.name),
    [],
  )
  const { state: pipelines } = useLoad(loadPipelines)
  const loadViews = useCallback(() => listViews(transport), [])
  const { state: views } = useLoad(loadViews)
  const loadReports = useCallback(() => listReports(transport), [])
  const { state: reports } = useLoad(loadReports)
  const [source, setSource] = useState<Source>(() => {
    if (card === null || isPipelineCard(card)) return 'pipeline'
    return isReportCard(card) ? 'report' : 'view'
  })
  const [pipeline, setPipeline] = useState(
    card !== null && isPipelineCard(card) ? card.pipeline : '',
  )
  const [vaultView, setVaultView] = useState(
    card !== null && isViewCard(card) ? card.vaultView : '',
  )
  const [vaultReport, setVaultReport] = useState(
    card !== null && isReportCard(card) ? card.vaultReport : '',
  )
  const [title, setTitle] = useState(card?.title ?? '')
  // Only a choice made here, so that the form follows a card dragged while it is open.
  const [chosenSection, setChosenSection] = useState<HomeSection | null>(null)
  const [chosenLayout, setLayout] = useState<Layout>(card?.view.layout ?? 'list')
  // A report card is always a list.
  const layout = source === 'report' ? 'list' : chosenLayout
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

  const chosenView =
    views.status === 'ready' ? views.data.find((v) => v.id === vaultView) : undefined
  const chosenReport =
    reports.status === 'ready' ? reports.data.find((r) => r.id === vaultReport) : undefined
  const fields: ViewFields =
    source === 'view'
      ? viewCardFields(chosenView?.fields ?? [])
      : source === 'report'
        ? chosenReport !== undefined && views.status === 'ready'
          ? reportCardFields(chosenReport, views.data)
          : viewCardFields([])
        : read.status === 'ready'
          ? read.fields
          : { lists: [], integers: [], strings: [] }
  const declared = source === 'pipeline' && read.status === 'ready' ? read.input : null
  // A view or report card's list is always its rows, and a report's rows are grouped by section.
  const items = source === 'pipeline' ? list.items : viewRowsField
  const group = source === 'report' ? reportSectionField : list.group
  const itemFields = fields.lists.find((l) => l.name === items)?.itemFields ?? []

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
    if (items === '' || list.title === '') {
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
      items,
      title: list.title,
      subtitle: optional(list.subtitle),
      link: optional(list.link),
      badge: optional(list.badge),
      tone: optional(list.tone),
      link2: optional(list.link2),
      link2Label: list.link2 === '' ? undefined : link2Label,
      details: optional(list.details),
      detailsLabel: list.details === '' ? undefined : detailsLabel,
      group: optional(group),
    }
  }

  async function submit(event: SubmitEvent<HTMLFormElement>) {
    event.preventDefault()
    if (source === 'view') {
      if (vaultView === '') return setFailure('Choose a view.')
      if (title.trim() === '') return setFailure('Give the card a title.')
      const chosen = view()
      if (typeof chosen === 'string') return setFailure(chosen)
      return save({
        id: card?.id ?? crypto.randomUUID(),
        vaultView,
        title: title.trim(),
        view: chosen,
      })
    }
    if (source === 'report') {
      if (vaultReport === '') return setFailure('Choose a report.')
      if (title.trim() === '') return setFailure('Give the card a title.')
      const chosen = view()
      if (typeof chosen === 'string') return setFailure(chosen)
      return save({
        id: card?.id ?? crypto.randomUUID(),
        vaultReport,
        title: title.trim(),
        view: chosen,
      })
    }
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
    await save({
      id: card?.id ?? crypto.randomUUID(),
      pipeline,
      title: title.trim(),
      input: toSave.input,
      view: chosen,
    })
  }

  async function save(toSave: HomeCard) {
    setSaving(true)
    try {
      await onSave(toSave, chosenSection)
    } catch (error) {
      setFailure(`Not saved: ${String(error)}`)
      setSaving(false)
    }
  }

  const names = pipelines.status === 'ready' ? pipelines.data : []
  const viewIds = views.status === 'ready' ? views.data.map((v) => v.id) : []
  const reportIds = reports.status === 'ready' ? reports.data.map((r) => r.id) : []

  return (
    <form
      className="card home-card-form"
      aria-label={card === null ? 'New card' : `Card ${card.title}`}
      onSubmit={(event) => void submit(event)}
    >
      <h2 className="card-title">{card === null ? 'New card' : 'Change the card'}</h2>
      <h3 className="form-section">What it shows</h3>
      <label className="field">
        <span className="muted small">Source</span>
        <select
          aria-label="Source"
          value={source}
          onChange={(event) => {
            setSource(event.target.value as Source)
            setList(noList)
            setTiles(new Map())
            setFailure(null)
          }}
        >
          <option value="pipeline">The result of a pipeline</option>
          <option value="view">A view of the vault</option>
          <option value="report">A report of the vault</option>
        </select>
      </label>
      {source === 'view' && (
        <label className="field">
          <span className="muted small">View</span>
          <select
            aria-label="View"
            value={vaultView}
            onChange={(event) => {
              setVaultView(event.target.value)
              setList(noList)
              setTiles(new Map())
              setFailure(null)
            }}
          >
            <option value="">
              {views.status === 'loading' ? 'Reading the views…' : 'Choose a view'}
            </option>
            {offered(viewIds, vaultView).map((name) => (
              <option key={name} value={name}>
                {name}
              </option>
            ))}
          </select>
        </label>
      )}
      {source === 'view' && views.status === 'failed' && (
        <p className="error" role="alert">
          The views could not be listed: {views.error}
        </p>
      )}
      {source === 'report' && (
        <label className="field">
          <span className="muted small">Report</span>
          <select
            aria-label="Report"
            value={vaultReport}
            onChange={(event) => {
              setVaultReport(event.target.value)
              setList(noList)
              setFailure(null)
            }}
          >
            <option value="">
              {reports.status === 'loading' ? 'Reading the reports…' : 'Choose a report'}
            </option>
            {offered(reportIds, vaultReport).map((name) => (
              <option key={name} value={name}>
                {name}
              </option>
            ))}
          </select>
        </label>
      )}
      {source === 'report' && reports.status === 'failed' && (
        <p className="error" role="alert">
          The reports could not be listed: {reports.error}
        </p>
      )}
      {source === 'pipeline' && (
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
      )}
      {source === 'pipeline' && pipelines.status === 'failed' && (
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
      {source === 'pipeline' && read.status === 'loading' && (
        <p className="muted">Reading the pipeline…</p>
      )}
      {source === 'pipeline' && read.status === 'failed' && (
        <p className="warn-line" role="status">
          The pipeline could not be read, so no fields are offered: {read.error}
        </p>
      )}
      {declared !== null && (
        <RunInputEditor
          key={pipeline}
          pipeline={pipeline}
          declaration={declared}
          value={
            card !== null && isPipelineCard(card) && card.pipeline === pipeline
              ? card.input
              : undefined
          }
          onChange={(typed) => {
            setInput(typed)
            setFailure(null)
          }}
        />
      )}
      <h3 className="form-section">How it shows it</h3>
      <label className="field">
        <span className="muted small">Section</span>
        <select
          aria-label="Section"
          value={chosenSection ?? section}
          onChange={(event) => {
            setChosenSection(event.target.value as HomeSection)
            setFailure(null)
          }}
        >
          <option value="columns">Two columns</option>
          <option value="wide">Full width</option>
        </select>
      </label>
      {source !== 'report' && (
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
      )}
      {layout === 'list' && (
        <>
          {source === 'pipeline' && (
            <FieldChoice
              label="The list"
              names={fields.lists.map((l) => l.name)}
              value={list.items}
              required
              onChange={(items) => chooseList({ ...noList, items })}
            />
          )}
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
            hint={
              source === 'pipeline'
                ? 'A field with a web address.'
                : 'A row opens its note. Choose a field only for a web address.'
            }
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
          {source !== 'report' && (
            <FieldChoice
              label="Group rows by"
              names={itemFields}
              value={list.group}
              required={false}
              onChange={(value) => chooseList({ group: value })}
            />
          )}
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
