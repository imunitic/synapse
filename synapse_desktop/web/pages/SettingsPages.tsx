// The pages of the settings.

import { useCapabilities } from '../state/capabilities.ts'
import { useCallback, useEffect, useState, type ReactNode } from 'react'
import type {
  Harness,
  HomeCard,
  HomeColumns,
  HomeLayout,
  IntegrationState,
} from '../../shared/transport.ts'
import {
  loadSettings,
  settingsOf,
  type SynapseSetting,
  type SynapseSettings,
} from '../domain/settings.ts'
import {
  HARNESS_NAMES,
  harnessesToConfigure,
  installOffer,
  stateLabel,
  writesFor,
  type InstallOffer,
} from '../domain/integrations.ts'
import { isAbsolutePath } from '../domain/vaults.ts'
import { PencilIcon, TrashIcon } from '../components/icons.tsx'
import { cardKind, cardSource } from '../domain/home-cards.ts'
import { placeInSection, sectionOf, shownLayout } from '../domain/home-layout.ts'
import {
  BUILT_IN_FONT,
  BUILT_IN_MONO,
  appRootPixels,
  fontStack,
  terminalPixels,
} from '../domain/fonts.ts'
import { PathInput } from '../components/PathInput.tsx'
import { transport } from '../transport/index.ts'
import { THEMES, type ThemeChoice } from '../domain/theme.ts'
import { useConfig } from '../state/config.tsx'
import { useDiagnosis, useHarnesses } from '../state/diagnosis.tsx'
import { EnvCard } from '../components/EnvCard.tsx'
import { HomeCardForm } from '../components/HomeCardForm.tsx'
import { ModelPicker } from '../components/ModelPicker.tsx'
import { EffortPicker } from '../components/EffortPicker.tsx'
import { Conventions } from './ConventionsPage.tsx'
import { SettingsForm } from '../components/SettingsForm.tsx'
import type { SettingsSection } from '../state/state.ts'
import { currentThemeChoice, setTheme } from '../state/theme.ts'
import { useLoad } from '../state/useLoad.ts'
import { VaultCard } from '../components/VaultCard.tsx'

// A card with one path in it, saved with its button; empty is none.
function PathCard({
  title,
  hint,
  label,
  placeholder,
  initial,
  onSave,
}: {
  title: string
  hint: string
  label: string
  placeholder: string
  initial: string
  onSave: (path: string | null) => Promise<void>
}) {
  const [draft, setDraft] = useState(initial)
  const [message, setMessage] = useState<string | null>(null)

  async function submit(event: React.SubmitEvent<HTMLFormElement>) {
    event.preventDefault()
    try {
      const trimmed = draft.trim()
      await onSave(trimmed === '' ? null : trimmed)
      setMessage('Saved.')
    } catch (error) {
      setMessage(`Not saved: ${String(error)}`)
    }
  }

  return (
    <form className="card" aria-label={title} onSubmit={(event) => void submit(event)}>
      <h2 className="card-title">{title}</h2>
      <p className="muted">{hint}</p>
      <PathInput
        aria-label={label}
        className="mono"
        value={draft}
        placeholder={placeholder}
        onChange={(value) => {
          setDraft(value)
          setMessage(null)
        }}
      />
      <div className="row">
        <button type="submit" className="primary">
          Save
        </button>
        {message !== null && <span role="status">{message}</span>}
      </div>
    </form>
  )
}

const HARNESS_OPTIONS: readonly { value: Harness; label: string }[] = [
  { value: 'Claude', label: 'Claude Code' },
  { value: 'Codex', label: 'Codex' },
  { value: 'Opencode', label: 'OpenCode' },
]

// The harness that writes a definition for you, until another is chosen on the
// page that asks.
function DefaultHarnessCard() {
  const { state, save } = useConfig()
  const harnesses = useHarnesses()
  const [failure, setFailure] = useState<string | null>(null)
  if (state.status !== 'ready') return null
  const chosen = state.config.defaultHarness
  const used = HARNESS_OPTIONS.find((h) => h.value === harnesses.defaultHarness)?.label
  return (
    <section className="card" aria-label="Default harness">
      <h2 className="card-title">Default harness</h2>
      <p className="muted">
        The harness that writes a definition or a note when you ask an agent to, and that a step
        uses when it names none. Without one, the first that is installed is used.
      </p>
      {chosen !== null && harnesses.isMissing(chosen) && (
        <p className="warn-line" role="status">
          {harnesses.reason(chosen)}, so {used} is used instead.
        </p>
      )}
      <select
        aria-label="Default harness"
        value={state.config.defaultHarness ?? ''}
        onChange={(event) => {
          const value = event.target.value
          save({ defaultHarness: value === '' ? null : (value as Harness) }).then(
            () => setFailure(null),
            (error: unknown) => setFailure(String(error)),
          )
        }}
      >
        <option value="">Not chosen ({used})</option>
        {HARNESS_OPTIONS.map((h) => (
          <option key={h.value} value={h.value} disabled={harnesses.isMissing(h.value)}>
            {h.label}
            {harnesses.isMissing(h.value) ? ' (not installed)' : ''}
          </option>
        ))}
      </select>
      {failure !== null && (
        <p className="error" role="alert">
          {failure}
        </p>
      )}
    </section>
  )
}

// The model each harness is asked to use when nothing says another, found among the models it
// lists or typed. Without one the harness uses its own.
function DefaultModelsCard() {
  const { state, save } = useConfig()
  const harnesses = useHarnesses()
  const [failure, setFailure] = useState<string | null>(null)
  if (state.status !== 'ready') return null
  const models = state.config.defaultModels

  function change(harness: Harness, model: string | null) {
    const next = { ...models }
    if (model === null) delete next[harness]
    else next[harness] = model
    save({ defaultModels: next }).then(
      () => setFailure(null),
      (error: unknown) => setFailure(String(error)),
    )
  }

  return (
    <section className="card" aria-label="Default models">
      <h2 className="card-title">Default models</h2>
      <p className="muted">
        The model a harness is asked to use when an agent writes a definition or a note for you.
        Without one, the harness uses its own. A step of a pipeline names its own in the definition.
      </p>
      {HARNESS_OPTIONS.map(({ value, label }) => (
        <div key={value} className="model-row">
          <span className="model-row-label">{label}</span>
          <ModelPicker
            harness={value}
            label={`Default model of ${label}`}
            value={models[value] ?? null}
            onChange={(model) => change(value, model)}
            disabled={harnesses.isMissing(value)}
          />
        </div>
      ))}
      {failure !== null && (
        <p className="error" role="alert">
          {failure}
        </p>
      )}
    </section>
  )
}

// The effort each harness is asked for when an agent runs from the app and nothing chooses another.
function DefaultEffortsCard() {
  const { state, save } = useConfig()
  const harnesses = useHarnesses()
  const [failure, setFailure] = useState<string | null>(null)
  if (state.status !== 'ready') return null
  const efforts = state.config.defaultEfforts
  const models = state.config.defaultModels

  function change(harness: Harness, effort: string | null) {
    const next = { ...efforts }
    if (effort === null) delete next[harness]
    else next[harness] = effort
    save({ defaultEfforts: next }).then(
      () => setFailure(null),
      (error: unknown) => setFailure(String(error)),
    )
  }

  return (
    <section className="card" aria-label="Default efforts">
      <h2 className="card-title">Default efforts</h2>
      <p className="muted">
        Applies to agent runs started from the app. A pipeline step takes its effort from the
        pipeline.
      </p>
      {HARNESS_OPTIONS.map(({ value, label }) => (
        <div key={value} className="model-row">
          <span className="model-row-label">{label}</span>
          <EffortPicker
            key={efforts[value] ?? ''}
            harness={value}
            label={`Default effort of ${label}`}
            value={efforts[value] ?? null}
            onChange={(effort) => change(value, effort)}
            hasModel={models[value] !== undefined}
            disabled={harnesses.isMissing(value)}
          />
        </div>
      ))}
      {failure !== null && (
        <p className="error" role="alert">
          {failure}
        </p>
      )}
    </section>
  )
}

// The folders of definitions besides the default one.
function DefinitionFoldersCard({ onChanged }: { onChanged: () => void }) {
  const { state, save } = useConfig()
  const [draft, setDraft] = useState('')
  const [failure, setFailure] = useState<string | null>(null)
  if (state.status !== 'ready') return null
  const folders = state.config.definitionPaths

  async function change(next: string[]) {
    try {
      await save({ definitionPaths: next })
      setFailure(null)
      onChanged()
    } catch (error) {
      setFailure(String(error))
    }
  }

  async function add(event: React.SubmitEvent<HTMLFormElement>) {
    event.preventDefault()
    const path = draft.trim()
    if (!isAbsolutePath(path)) {
      setFailure('The path must be absolute.')
      return
    }
    if (!folders.includes(path)) await change([...folders, path])
    setDraft('')
  }

  return (
    <section className="card" aria-label="Definition folders">
      <h2 className="card-title">Definition folders</h2>
      <p className="muted">
        Folders of definitions besides the default one, which is{' '}
        <span className="mono">synapse-pipeline</span> in your configuration folder. They are looked
        in after the folders of <span className="mono">SYNAPSE_PIPELINE_PATH</span>.
      </p>
      {folders.length === 0 && <p className="muted">None are added.</p>}
      <ul className="env-list">
        {folders.map((folder) => (
          <li key={folder} className="env-row">
            <span className="mono env-value">{folder}</span>
            <span />
            <button
              className="link"
              onClick={() => void change(folders.filter((f) => f !== folder))}
            >
              Remove
            </button>
          </li>
        ))}
      </ul>
      <form className="row" onSubmit={(event) => void add(event)}>
        <PathInput
          className="mono"
          aria-label="Folder to add"
          placeholder="/path/to/definitions"
          value={draft}
          onChange={setDraft}
        />
        <button type="submit" className="secondary" disabled={draft.trim() === ''}>
          Add
        </button>
      </form>
      {failure !== null && (
        <p className="error" role="alert">
          {failure}
        </p>
      )}
    </section>
  )
}

// Dark, light, or what the computer is set to, which is kept in this browser and takes effect at
// once.
function ThemeCard() {
  const [choice, setChoice] = useState<ThemeChoice>(currentThemeChoice())
  return (
    <section className="card" aria-label="Theme">
      <h2 className="card-title">Theme</h2>
      <p className="muted">
        The colours of the whole app. System follows the computer&apos;s light or dark setting and
        changes when it does. This is kept in this browser.
      </p>
      <select
        aria-label="Theme"
        value={choice}
        onChange={(event) => {
          const next = event.target.value as ThemeChoice
          setTheme(next)
          setChoice(next)
        }}
      >
        {THEMES.map((theme) => (
          <option key={theme.choice} value={theme.choice}>
            {theme.label}
          </option>
        ))}
      </select>
    </section>
  )
}

// A few lines of aligned columns: a font that is not monospaced shows them misaligned.
const TERMINAL_SAMPLE = [
  'name     size  state',
  'alpha    1024  ready',
  'beta       88  failed',
].join('\n')

// The font, size and scale of the app and of the terminal. A sample under each font shows the
// typed values before they are saved.
function FontsCard() {
  const { state, save } = useConfig()
  const config = state.status === 'ready' ? state.config : null
  const [scale, setScale] = useState(String(config?.fontScale ?? 100))
  const [appFont, setAppFont] = useState(config?.appFont ?? '')
  const [appSize, setAppSize] = useState(String(config?.appFontSize ?? 18))
  const [terminalFont, setTerminalFont] = useState(config?.terminalFont ?? '')
  const [terminalSize, setTerminalSize] = useState(String(config?.terminalFontSize ?? 15))
  const [message, setMessage] = useState<string | null>(null)

  async function submit(event: React.SubmitEvent<HTMLFormElement>) {
    event.preventDefault()
    try {
      await save({
        fontScale: Number(scale),
        appFont: appFont.trim() === '' ? null : appFont.trim(),
        appFontSize: Number(appSize),
        terminalFont: terminalFont.trim() === '' ? null : terminalFont.trim(),
        terminalFontSize: Number(terminalSize),
      })
      setMessage('Saved.')
    } catch (error) {
      setMessage(`Not saved: ${String(error)}`)
    }
  }

  function edit(set: (value: string) => void) {
    return (event: React.ChangeEvent<HTMLInputElement>) => {
      set(event.target.value)
      setMessage(null)
    }
  }

  // The pixel size a sample is drawn at; a draft that is not a number draws at the saved size.
  const scaleNumber = Number(scale) > 0 ? Number(scale) : (config?.fontScale ?? 100)
  const appPixels = appRootPixels(Number(appSize) > 0 ? Number(appSize) : 18, scaleNumber)
  const terminalSamplePixels = terminalPixels(
    Number(terminalSize) > 0 ? Number(terminalSize) : 15,
    scaleNumber,
  )

  return (
    <form className="card" aria-label="Fonts" onSubmit={(event) => void submit(event)}>
      <h2 className="card-title">Fonts</h2>
      <p className="muted">
        A font is a CSS font list such as &quot;Fira Code&quot;, Menlo, used as typed and followed
        by the built-in fonts. The scale multiplies both sizes.
      </p>
      <label className="field">
        <span className="muted small">Scale (percent, 50 to 300)</span>
        <input
          type="number"
          min={50}
          max={300}
          step={1}
          aria-label="Font scale"
          value={scale}
          onChange={edit(setScale)}
        />
      </label>
      <label className="field">
        <span className="muted small">App font</span>
        <span className="row">
          <input
            type="text"
            aria-label="App font"
            placeholder={BUILT_IN_FONT}
            value={appFont}
            onChange={edit(setAppFont)}
          />
          <button type="button" className="link" onClick={() => setAppFont('')}>
            Clear app font
          </button>
        </span>
      </label>
      <label className="field">
        <span className="muted small">App font size (pixels, 10 to 32)</span>
        <input
          type="number"
          min={10}
          max={32}
          step={1}
          aria-label="App font size"
          value={appSize}
          onChange={edit(setAppSize)}
        />
      </label>
      <p
        aria-label="App font sample"
        style={{ fontFamily: fontStack(appFont, BUILT_IN_FONT), fontSize: `${appPixels}px` }}
      >
        The quick brown fox jumps over the lazy dog 0123456789
      </p>
      <label className="field">
        <span className="muted small">Terminal font</span>
        <span className="row">
          <input
            type="text"
            aria-label="Terminal font"
            placeholder={BUILT_IN_MONO}
            value={terminalFont}
            onChange={edit(setTerminalFont)}
          />
          <button type="button" className="link" onClick={() => setTerminalFont('')}>
            Clear terminal font
          </button>
        </span>
      </label>
      <label className="field">
        <span className="muted small">Terminal font size (pixels, 8 to 40)</span>
        <input
          type="number"
          min={8}
          max={40}
          step={1}
          aria-label="Terminal font size"
          value={terminalSize}
          onChange={edit(setTerminalSize)}
        />
      </label>
      <pre
        aria-label="Terminal font sample"
        style={{
          fontFamily: fontStack(terminalFont, BUILT_IN_MONO),
          fontSize: `${terminalSamplePixels}px`,
        }}
      >
        {TERMINAL_SAMPLE}
      </pre>
      <div className="row">
        <button type="submit" className="primary">
          Save
        </button>
        {message !== null && <span role="status">{message}</span>}
      </div>
    </form>
  )
}

function General({ onChanged }: { onChanged: () => void }) {
  const { state, save } = useConfig()
  return (
    <>
      {state.status === 'loading' && <p className="muted">Loading…</p>}
      {state.status === 'failed' && <p role="alert">The server did not answer: {state.error}</p>}
      {state.status === 'ready' && (
        <PathCard
          title="Work directory"
          hint="Where Synapse keeps its working files: the code index has a folder in it for each repository and branch, and runs are recorded in pipelines/ under it. Without a choice here it is ~/.cache/synapse/work. The SYNAPSE_WORK_DIR variable, when the app was started with it or you set it under Environment, is used instead of what is saved here."
          label="Work directory path"
          placeholder="~/.cache/synapse/work"
          initial={state.config.workDir ?? ''}
          onSave={(path) => save({ workDir: path }).then(() => onChanged())}
        />
      )}
      <ThemeCard />
      {state.status === 'ready' && <FontsCard />}
      {state.status === 'ready' && <NotificationsCard on={state.config.notifyWhenWaiting} />}
      <DefaultHarnessCard />
      <DefaultModelsCard />
      <DefaultEffortsCard />
      <DefinitionFoldersCard onChanged={onChanged} />
    </>
  )
}

// Whether a run that starts waiting for a person shows a system notification while the app's
// window is not in front. Saved as soon as it is changed.
function NotificationsCard({ on }: { on: boolean }) {
  const { save } = useConfig()
  const [saving, setSaving] = useState(false)
  const [failure, setFailure] = useState<string | null>(null)

  async function change(next: boolean) {
    setSaving(true)
    try {
      await save({ notifyWhenWaiting: next })
      setFailure(null)
    } catch (error) {
      setFailure(`Not saved: ${String(error)}`)
    } finally {
      setSaving(false)
    }
  }

  return (
    <section className="card" aria-label="Notifications">
      <h2 className="card-title">Notifications</h2>
      <p className="muted">
        When a run starts waiting for you and the app is not in front, the system shows a
        notification with the pipeline and what the run asks. Every run in the work directory
        counts, also one started outside the app.
      </p>
      <label className="row">
        <input
          type="checkbox"
          checked={on}
          disabled={saving}
          onChange={(event) => void change(event.target.checked)}
        />
        <span>Notify me when a run waits for me</span>
      </label>
      {failure !== null && <p role="alert">{failure}</p>}
    </section>
  )
}

// How often every Home card is refreshed while the app runs, in whole hours.
function RefreshCard({ hours }: { hours: number }) {
  const { save } = useConfig()
  const [draft, setDraft] = useState(String(hours))
  const [message, setMessage] = useState<string | null>(null)

  async function submit(event: React.SubmitEvent<HTMLFormElement>) {
    event.preventDefault()
    const next = Number(draft)
    if (!Number.isInteger(next) || next < 1 || next > 168) {
      setMessage('Not saved: the hours are a whole number from 1 to 168.')
      return
    }
    try {
      await save({ homeRefreshHours: next })
      setMessage('Saved.')
    } catch (error) {
      setMessage(`Not saved: ${String(error)}`)
    }
  }

  return (
    <form className="card" aria-label="Refresh interval" onSubmit={(event) => void submit(event)}>
      <h2 className="card-title">Refresh</h2>
      <p className="muted">
        While the app runs, every card starts a run of its pipeline this often, unless one is still
        going. The app starts none when it opens.
      </p>
      <label className="field">
        <span className="muted small">Refresh Home pipelines every (hours)</span>
        <input
          type="number"
          min={1}
          max={168}
          step={1}
          aria-label="Refresh Home pipelines every"
          value={draft}
          onChange={(event) => {
            setDraft(event.target.value)
            setMessage(null)
          }}
        />
      </label>
      <div className="row">
        <button type="submit" className="primary">
          Save
        </button>
        {message !== null && <span role="status">{message}</span>}
      </div>
    </form>
  )
}

// How the width of Home is shared between its two columns. Saved as soon as it is changed.
function ColumnsCard({ columns }: { columns: HomeColumns }) {
  const { save } = useConfig()
  const [saving, setSaving] = useState(false)
  const [failure, setFailure] = useState<string | null>(null)

  async function change(next: HomeColumns) {
    setSaving(true)
    try {
      await save({ homeColumns: next })
      setFailure(null)
    } catch (error) {
      setFailure(`Not saved: ${String(error)}`)
    } finally {
      setSaving(false)
    }
  }

  return (
    <section className="card" aria-label="Columns">
      <h2 className="card-title">Columns</h2>
      <p className="muted">
        How the two columns of Home share the width. In a narrow window they stand one under the
        other.
      </p>
      <label className="field">
        <span className="muted small">Columns</span>
        <select
          aria-label="Columns"
          value={columns}
          disabled={saving}
          onChange={(event) => void change(event.target.value as HomeColumns)}
        >
          <option value="equal">Equal</option>
          <option value="left-wider">Left wider</option>
          <option value="right-wider">Right wider</option>
        </select>
      </label>
      {failure !== null && <p role="alert">{failure}</p>}
    </section>
  )
}

// The cards of Home, each to change or remove, and a form for a new one. They are arranged on
// Home; the form only moves a card between the wide section and the columns. Every change saves
// the whole list.
function HomeCards({ cards, homeLayout }: { cards: HomeCard[]; homeLayout: HomeLayout }) {
  const { save } = useConfig()
  // The card in the form: its id, 'new' for a new one, or null when the form is closed.
  const [editing, setEditing] = useState<string | null>(null)
  const [failure, setFailure] = useState<string | null>(null)

  async function change(next: HomeCard[]) {
    try {
      await save({ homeCards: next })
      setFailure(null)
    } catch (error) {
      setFailure(`Not saved: ${String(error)}`)
    }
  }

  const editedCard = cards.find((c) => c.id === editing) ?? null
  return (
    <>
      <section className="card" aria-label="Home cards">
        <h2 className="card-title">Home cards</h2>
        <p className="muted">
          Each card shows on Home the result of the last run of a pipeline, or the notes of a view
          or a report of the vault. A pipeline card's runs work in a folder the app keeps for the
          card. Arrange the cards on Home by dragging a card's header, also into the full-width
          section.
        </p>
        {cards.length === 0 && <p className="muted">There are no cards yet.</p>}
        <ul className="env-list">
          {cards.map((card) => (
            <li key={card.id} className="home-card-row">
              <span className="home-card-name">
                <span>{card.title}</span>
                <span className="muted small">
                  {cardKind(card)} <span className="mono">{cardSource(card)}</span>
                </span>
              </span>
              <button
                className="icon-button"
                aria-label={`Edit ${card.title}`}
                title="Edit"
                onClick={() => setEditing(card.id)}
              >
                <PencilIcon />
              </button>
              <button
                className="icon-button"
                aria-label={`Remove ${card.title}`}
                title="Remove"
                onClick={() => {
                  if (editing === card.id) setEditing(null)
                  void change(cards.filter((c) => c.id !== card.id))
                }}
              >
                <TrashIcon />
              </button>
            </li>
          ))}
        </ul>
        {editing === null && (
          <div className="row">
            <button className="secondary" onClick={() => setEditing('new')}>
              Add a card
            </button>
          </div>
        )}
        {failure !== null && (
          <p className="error" role="alert">
            {failure}
          </p>
        )}
      </section>
      {editing !== null && (editing === 'new' || editedCard !== null) && (
        <HomeCardForm
          key={editing}
          card={editedCard}
          section={editedCard === null ? 'columns' : sectionOf(homeLayout, editedCard.id)}
          onCancel={() => setEditing(null)}
          onSave={async (card, section) => {
            const next =
              editedCard === null
                ? [...cards, card]
                : cards.map((c) => (c.id === card.id ? card : c))
            const shown = shownLayout(
              homeLayout,
              next.map((c) => c.id),
            )
            const placed = section === null ? shown : placeInSection(shown, card.id, section)
            await save(
              placed === shown ? { homeCards: next } : { homeCards: next, homeLayout: placed },
            )
            setEditing(null)
          }}
        />
      )}
    </>
  )
}

function Home() {
  const { state } = useConfig()
  if (state.status === 'loading') return <p className="muted">Loading the settings…</p>
  if (state.status === 'failed') {
    return <p role="alert">The server did not answer: {state.error}</p>
  }
  return (
    <>
      <RefreshCard key={state.config.homeRefreshHours} hours={state.config.homeRefreshHours} />
      <ColumnsCard columns={state.config.homeColumns} />
      <HomeCards cards={state.config.homeCards} homeLayout={state.config.homeLayout} />
    </>
  )
}

// The settings of Synapse, read again after any change: a vault, a variable or a
// setting each show up in the others.
function WithSynapseSettings({
  children,
}: {
  children: (settings: SynapseSettings, changed: () => void) => ReactNode
}) {
  const [version, setVersion] = useState(0)
  const load = useCallback(() => loadSettings(transport), [])
  const { state } = useLoad(load, undefined, version)
  if (state.status === 'loading') return <p className="muted">Loading the settings…</p>
  if (state.status === 'failed') {
    return <p role="alert">Could not read the settings of Synapse: {state.error}</p>
  }
  return <>{children(state.data, () => setVersion((v) => v + 1))}</>
}

function Vault() {
  return (
    <WithSynapseSettings>
      {(loaded, changed) => (
        <>
          <VaultCard
            vault={loaded.settings.find((s) => s.key === 'SYNAPSE_VAULT_DIR')}
            onChanged={changed}
          />
          <SettingsForm
            title="Keeping the vault"
            settings={settingsOf(loaded.settings, 'vault')}
            write={loaded.write}
            onChanged={changed}
          />
        </>
      )}
    </WithSynapseSettings>
  )
}

// The projects notes belong to, which a person adds here by hand and the New note page
// and the note skills read.
function Graph() {
  return (
    <WithSynapseSettings>
      {(loaded, changed) => (
        <SettingsForm
          title="Code graph"
          settings={settingsOf(loaded.settings, 'graph')}
          write={loaded.write}
          onChanged={changed}
        />
      )}
    </WithSynapseSettings>
  )
}

// Whether the icon in the rail glows when the brain is used. Saved as soon as it is changed.
function BrainGlowCard({ on }: { on: boolean }) {
  const { save } = useConfig()
  const [saving, setSaving] = useState(false)
  const [failure, setFailure] = useState<string | null>(null)

  async function change(next: boolean) {
    setSaving(true)
    try {
      await save({ brainGlow: next })
      setFailure(null)
    } catch (error) {
      setFailure(`Not saved: ${String(error)}`)
    } finally {
      setSaving(false)
    }
  }

  return (
    <section className="card" aria-label="The icon of the brain">
      <h2 className="card-title">The icon of the brain</h2>
      <p className="muted">
        The icon in the rail glows for about three seconds when something the brain holds comes up,
        is used or stops a command, whatever page shows.
      </p>
      <label className="row">
        <input
          type="checkbox"
          checked={on}
          disabled={saving}
          onChange={(event) => void change(event.target.checked)}
        />
        <span>Let the icon glow when the brain is used</span>
      </label>
      {failure !== null && <p role="alert">{failure}</p>}
    </section>
  )
}

function Brain() {
  const { state } = useConfig()
  return (
    <>
      <WithSynapseSettings>
        {(loaded, changed) => (
          <SettingsForm
            title="Brain"
            settings={settingsOf(loaded.settings, 'brain')}
            write={loaded.write}
            onChanged={changed}
          />
        )}
      </WithSynapseSettings>
      {state.status === 'ready' && <BrainGlowCard on={state.config.brainGlow} />}
    </>
  )
}

// The variables Synapse reads, with what each is when nothing sets it and what is
// in force now. "Use" begins the form above with the variable and its default.
function Known({
  settings,
  onUse,
}: {
  settings: SynapseSetting[]
  onUse: (setting: SynapseSetting) => void
}) {
  const known = settings.filter((s) => s.environment)
  return (
    <section className="card" aria-label="Variables Synapse reads">
      <h2 className="card-title">Variables Synapse reads</h2>
      <p className="muted small">
        Each can be set here or in synapse.conf. The default is what applies when neither sets it.
      </p>
      <ul className="env-list">
        {known.map((s) => (
          <li key={s.key} className="known-row">
            <span className="mono env-name">{s.key}</span>
            <span className="muted small">{s.description}</span>
            <span className="small">
              Default <span className="mono">{s.default ?? '(none)'}</span>
              {' · '}
              {s.source === 'environment'
                ? 'now from the environment: '
                : s.source === 'file'
                  ? 'now from synapse.conf: '
                  : 'now: '}
              <span className="mono">{s.value ?? '(unset)'}</span>
            </span>
            <button className="link" onClick={() => onUse(s)}>
              Use
            </button>
          </li>
        ))}
      </ul>
    </section>
  )
}

function Environment() {
  const [start, setStart] = useState<{ name: string; value: string; n: number } | null>(null)
  return (
    <WithSynapseSettings>
      {(loaded, changed) => (
        <>
          <EnvCard key={start?.n ?? 0} start={start ?? undefined} onChanged={changed} />
          <Known
            settings={loaded.settings}
            onUse={(s) => setStart({ name: s.key, value: s.default ?? '', n: (start?.n ?? 0) + 1 })}
          />
        </>
      )}
    </WithSynapseSettings>
  )
}

// What each harness has of Synapse, and a button that installs it from the copy
// of Synapse this app has. Nothing is written into a harness until one is
// pressed.
function IntegrationsPage({
  onRunCommand,
}: {
  onRunCommand: (command: string, title: string) => void
}) {
  const harnessesNow = useHarnesses()
  const { recheck } = useDiagnosis()
  const capabilities = useCapabilities()
  // Whether installing is being asked about.
  const [asking, setAsking] = useState(false)
  const load = useCallback(() => transport.getIntegrations(), [])
  const { state } = useLoad(load)
  // What the page says is read again when it is opened, such as on coming back from the
  // terminal tab that installed; the setup check is told as well.
  useEffect(() => recheck(), [recheck])

  function run(offer: InstallOffer) {
    setAsking(false)
    onRunCommand(offer.command, offer.label)
  }

  if (state.status === 'loading') return <p className="muted">Looking at the harnesses…</p>
  if (state.status === 'failed') return <p role="alert">Could not look: {state.error}</p>
  const { bundled, harnesses } = state.data
  const ready = bundled.contentRoot !== null && bundled.pipelineRoot !== null
  const states = Object.fromEntries(harnesses.map((h) => [h.harness, h.state])) as Record<
    Harness,
    IntegrationState
  >
  // A host that cannot install from the app offers nothing to press.
  const configured = harnessesToConfigure(harnessesNow.isMissing)
  const skipped = harnesses.map((h) => h.harness).filter((h) => !configured.includes(h))
  const offer = capabilities.installActions
    ? installOffer(states, configured, bundled.version)
    : null
  return (
    <>
      <section className="card" aria-label="This app's Synapse">
        <h2 className="card-title">The Synapse this app has</h2>
        {bundled.hook === null ? (
          <p role="alert">
            No <span className="mono">synapse</span> program was found on PATH, so there is nothing
            to install.
          </p>
        ) : (
          <p className="muted">
            Version <span className="mono">{bundled.version ?? 'unknown'}</span>, hook program{' '}
            <span className="mono">{bundled.hook}</span>
          </p>
        )}
        {!ready && bundled.hook !== null && (
          <p role="alert">Its skills and hook templates were not found.</p>
        )}
      </section>
      {offer !== null && (
        <section className="card" aria-label="Install and update">
          <h2 className="card-title">Install and update in every harness</h2>
          <p>
            One command covers every harness found on this machine:{' '}
            <strong>{configured.map((h) => HARNESS_NAMES[h]).join(', ')}</strong>.
          </p>
          {skipped.length > 0 && (
            <p className="muted small">
              Left out, because it was not found on PATH:{' '}
              {skipped.map((h) => HARNESS_NAMES[h]).join(', ')}.
            </p>
          )}
          {offer.warning !== undefined && (
            <p className="warn-line" role="status">
              {offer.warning}
            </p>
          )}
          <div className="row">
            <button className="primary" onClick={() => setAsking(true)}>
              {offer.label}
            </button>
          </div>
          {asking && (
            <div className="confirm" role="alertdialog" aria-label="Are you sure?">
              <p>
                <strong>Are you sure?</strong> This opens a terminal tab and runs this in it:
              </p>
              <pre className="command-block mono small">{commandLines(offer.command)}</pre>
              <p>
                It installs the npm packages for every program on this machine, and writes into the
                own configuration of {configured.map((h) => HARNESS_NAMES[h]).join(', ')}:
              </p>
              <ul className="small">
                {configured.flatMap(writesFor).map((line) => (
                  <li key={line}>{line}</li>
                ))}
              </ul>
              <div className="row">
                <button className="primary" onClick={() => run(offer)}>
                  Yes, {offer.label.toLowerCase()}
                </button>
                <button className="secondary" onClick={() => setAsking(false)}>
                  Cancel
                </button>
              </div>
            </div>
          )}
        </section>
      )}
      {offer === null && capabilities.installActions && configured.length > 0 && (
        <p className="muted">Nothing needs installing or updating.</p>
      )}
      {harnesses.map((item) => (
        <section key={item.harness} className="card" aria-label={HARNESS_NAMES[item.harness]}>
          <h2 className="card-title">{HARNESS_NAMES[item.harness]}</h2>
          <p>
            <span data-state={item.state}>{stateLabel(item.state)}</span>
            {item.version !== null && (
              <span className="muted">
                {' '}
                · version <span className="mono">{item.version}</span>
              </span>
            )}
          </p>
          {harnessesNow.isMissing(item.harness) && (
            <p className="warn-line" role="status">
              {harnessesNow.reason(item.harness)}, so there is nothing to install Synapse in.
            </p>
          )}
          {item.hook !== null && (
            <p className="muted small">
              Hook program <span className="mono">{item.hook}</span>
            </p>
          )}
        </section>
      ))}
      <p className="muted small">
        {capabilities.installActions
          ? ''
          : 'This host does not install into the harnesses from the app. '}
        Install and update Synapse in your harnesses from here. It installs the same version this
        app bundles. A version installed another way — by hand with npm, or newer or older than this
        app&apos;s — is not supported: this page shows it, and offers to replace it with this
        app&apos;s. Installing and updating run npm in a terminal tab, which you can watch and stop,
        so they need Node and npm on this machine. Synapse is installed from its npm package, so the
        hook path that a harness keeps stays where it is when this app moves or updates, and the app
        writes no hook path of its own. A harness started from the Terminals page loads this
        app&apos;s Synapse for that session without any of this.
      </p>
    </>
  )
}

function Terminals() {
  const { state, save } = useConfig()
  if (state.status === 'loading') return <p className="muted">Loading the settings…</p>
  if (state.status === 'failed') {
    return <p role="alert">The server did not answer: {state.error}</p>
  }
  return (
    <>
      <PathCard
        title="Start folder"
        hint="Where a new shell starts, unless you type another folder on the Terminals page. Empty is your home folder."
        label="Start folder path"
        placeholder="your home folder"
        initial={state.config.terminalFolder ?? ''}
        onSave={(path) => save({ terminalFolder: path })}
      />
      <section className="card" aria-label="About terminals">
        <h2 className="card-title">About terminals</h2>
        <p className="muted">
          A shell tab runs your login shell, so your own start-up files are read. In it,{' '}
          <span className="mono">claude</span>, <span className="mono">codex</span> and{' '}
          <span className="mono">opencode</span> load the Synapse that comes with the app for that
          run only, unless Synapse is installed in the harness, and the conversation of a Claude
          Code or Codex session shows in the Activity tab of the Changes sidebar.
        </p>
      </section>
    </>
  )
}

const TITLES: Record<SettingsSection, string> = {
  general: 'General',
  home: 'Home',
  vault: 'Vault',
  conventions: 'Conventions',
  graph: 'Code graph',
  brain: 'Brain',
  environment: 'Environment',
  integrations: 'Integrations',
  terminals: 'Terminals',
}

// A command of several steps joined by &&, one step on each line, so that it reads as a list and
// still runs as written when copied.
function commandLines(command: string): string {
  return command.split(' && ').join(' &&\n')
}

// One category of the settings.
export function SettingsPage({
  section,
  onChanged,
  onRunCommand,
}: {
  section: SettingsSection
  // Something the lists of definitions or runs show has changed.
  onChanged: () => void
  // A shell tab is opened and runs the command.
  onRunCommand: (command: string, title: string) => void
}) {
  return (
    <div className="page full settings-page">
      <h1 className="page-title">{TITLES[section]}</h1>
      {section === 'general' && <General onChanged={onChanged} />}
      {section === 'home' && <Home />}
      {section === 'vault' && <Vault />}
      {section === 'conventions' && <Conventions />}
      {section === 'graph' && <Graph />}
      {section === 'brain' && <Brain />}
      {section === 'environment' && <Environment />}
      {section === 'integrations' && <IntegrationsPage onRunCommand={onRunCommand} />}
      {section === 'terminals' && <Terminals />}
    </div>
  )
}
