import { useEffect, useRef, useState, type SubmitEvent } from 'react'
import { selectionArgs } from '../../shared/selection.ts'
import type { Harness, RunSelection } from '../../shared/transport.ts'
import type { RunPrefill } from '../domain/app-link.ts'
import { checkProblems } from '../domain/input-declaration.ts'
import type { InputDeclaration } from '../domain/pipelines.ts'
import {
  interactiveProblem,
  previewInput,
  readFolder,
  writeFolder,
  type FolderPrefill,
  type RunInput,
} from '../domain/run-input.ts'
import {
  chooseHarness,
  chooseModel,
  noSelection,
  selectionFields,
  selectionOf,
  selectionProblem,
  selectionSummary,
  type SelectionDraft,
} from '../domain/run-selection.ts'
import { transport } from '../transport/index.ts'
import { ModelPicker } from './ModelPicker.tsx'
import { PromptView } from './PromptView.tsx'
import { PathInput } from './PathInput.tsx'
import { RunInputEditor } from './RunInputEditor.tsx'

// What a pipeline is to work on, as a sentence or as JSON, and the button that starts it. The
// settings of the run come before the prompt preview, which is closed until it is asked for, and the
// buttons stay in view however long the dialog gets. A native
// dialog gives the focus handling and the Escape key. A run starts on the terminal of the app, where
// a person can watch it and answer what its agents ask, or, when that is chosen, without a terminal,
// where it asks on its page only when a step needs a person. A pipeline that cannot run in a
// terminal, as `check --interactive` says, is offered only the run without one, and the dialog says
// why. The choice is not kept: each time the dialog opens it is a terminal again, unless a link chose. A pipeline that
// declares its input gets a sample to fill in, a reference of its fields, and its problems while they
// are typed; it starts only once there are none. Its JSON editor also has a pencil: a sentence that
// describes the run, from which an agent writes the JSON. That goes into the editor as one change
// that undo takes back, and is checked like anything typed; the agent never starts the run.
// The harness, model and effort every step of the run uses can be chosen instead of what the
// definitions say, in a folded line below the name and the folder, since it is seldom changed; the
// line says what is chosen, so a choice is never out of sight; the choice starts empty each time the dialog opens, a model and an effort can only
// be given once a harness is chosen, and the check of the pipeline is made with the choice, so a
// refusal shows before the run starts. A link can give the input, the name and the folder to start
// with, and choose a run without a terminal; the dialog says so, and treats them like anything the
// person gave.

// How long the input has to stay the same before it is checked.
const checkDelayMs = 400

const HARNESS_CHOICES: [Harness, string][] = [
  ['Claude', 'Claude Code'],
  ['Codex', 'Codex'],
  ['Opencode', 'OpenCode'],
]

const harnessLabel = (harness: Harness): string =>
  HARNESS_CHOICES.find(([h]) => h === harness)?.[1] ?? harness

// The dialog that starts a run of a pipeline, unattended or interactive.
export function RunDialog({
  pipeline,
  firstStep,
  firstStepPending,
  onClose,
  onStarted,
  onStartInteractive,
  defaultFolder,
  input: declared,
  prefill: harnessFolder,
  link,
  harnessesIn,
}: {
  pipeline: string
  // The step the input goes to, whose prompt can be looked at with the input in it.
  firstStep?: string
  // The first step is still being read; the preview says so until it is known.
  firstStepPending?: boolean
  onClose: () => void
  onStarted: (executionId: string) => void
  // An interactive run is started with this input, none when there is none, in this folder, with
  // this name and this harness, model and effort when it was given them.
  onStartInteractive: (
    input: unknown,
    folder: string,
    runName?: string,
    selection?: RunSelection,
  ) => void
  // Where a run works unless it was told otherwise; empty is the home folder.
  defaultFolder: string
  // What the pipeline declares as its input: null when it declares none, undefined while the
  // pipeline is still being read.
  input?: InputDeclaration | null
  // The folder of the harness on screen, which takes the place of the one remembered.
  prefill?: FolderPrefill | null
  // What a link fills the dialog in with. Its folder comes before every other.
  link?: RunPrefill
  // The running harnesses that work in a folder, by their labels.
  harnessesIn?: (folder: string) => string[]
}) {
  const dialog = useRef<HTMLDialogElement>(null)
  const prefill = link?.folder === undefined ? harnessFolder : null
  const filledByLink = link !== undefined && Object.keys(link).length > 0
  // The input as the editor has it now.
  const [typed, setTyped] = useState<RunInput>({ ok: true, value: undefined })
  // The answer of the last check, for the input it was asked about.
  const [check, setCheck] = useState<{ stdin: string; problems: string[] } | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const [folder, setFolder] = useState(
    () => link?.folder ?? prefill?.folder ?? readFolder(localStorage, pipeline, defaultFolder),
  )
  // The folder is still the one of the harness on screen, until it is typed over.
  const [fromPrefill, setFromPrefill] = useState(prefill != null)
  // The run's name, empty each time the dialog opens unless a link gives one: a name belongs to one
  // run.
  const [name, setName] = useState(link?.name ?? '')
  // The harness, model and effort of the run, empty each time the dialog opens too.
  const [draft, setDraft] = useState<SelectionDraft>(noSelection)
  const fields = selectionFields(draft)
  const selectionIssue = selectionProblem(draft)
  const selection = selectionIssue === null ? selectionOf(draft) : undefined
  // The flags the checks are made with, as text that stays the same while the choice does.
  const flags = JSON.stringify(selectionArgs(selection))
  // Why the pipeline cannot be run interactively, once that is known.
  const [problem, setProblem] = useState<string | null>(null)
  const [checked, setChecked] = useState(false)
  // Whether a run without a terminal is chosen, by the person or by a link.
  const [withoutTerminal, setWithoutTerminal] = useState(link?.terminal === false)

  useEffect(() => {
    dialog.current?.showModal()
  }, [])

  useEffect(() => {
    let current = true
    setChecked(false)
    const args = ['check', pipeline, '--interactive', ...(JSON.parse(flags) as string[])]
    transport
      .cli('synapse-pipeline', args)
      .then((result) => current && setProblem(interactiveProblem(result)))
      .catch((failure: unknown) => current && setProblem(String(failure)))
      .finally(() => current && setChecked(true))
    return () => {
      current = false
    }
  }, [pipeline, flags])

  // Until the check has answered it is not known how the run starts, so it cannot be started yet.
  const terminalOffered = !checked || problem === null
  const interactive = checked && problem === null && !withoutTerminal

  const stdin = typed.ok ? JSON.stringify(typed.value ?? null) : null
  const checking = declared !== undefined && declared !== null

  useEffect(() => {
    if (!checking || stdin === null) return
    let current = true
    const timer = setTimeout(() => {
      transport
        .cli(
          'synapse-pipeline',
          ['check', pipeline, '--input', '-', ...(JSON.parse(flags) as string[])],
          {
            stdin,
          },
        )
        .then((result) => current && setCheck({ stdin, problems: checkProblems(result) }))
        .catch(
          (failure: unknown) =>
            current &&
            setCheck({ stdin, problems: [`The input was not checked: ${String(failure)}`] }),
        )
    }, checkDelayMs)
    return () => {
      current = false
      clearTimeout(timer)
    }
  }, [checking, pipeline, stdin, flags])

  // What is wrong with the input as it is now; a check of an earlier input does not count.
  const pending = checking && stdin !== null && check?.stdin !== stdin
  const inputProblems: string[] = !checking
    ? []
    : !typed.ok
      ? [typed.error]
      : check?.stdin === stdin
        ? check.problems
        : []
  const blocked = (checking && (pending || inputProblems.length > 0)) || selectionIssue !== null

  async function submit(event: SubmitEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!checked || blocked) return
    const input = typed
    if (!input.ok) {
      setError(input.error)
      return
    }
    writeFolder(localStorage, pipeline, folder)
    const runName = name.trim() === '' ? undefined : name.trim()
    if (interactive) {
      onStartInteractive(input.value, folder.trim(), runName, selection)
      return
    }
    setBusy(true)
    setError(null)
    try {
      const { executionId } = await transport.startRun(
        pipeline,
        input.value ?? null,
        folder.trim(),
        runName,
        selection,
      )
      onStarted(executionId)
    } catch (startError) {
      setError(`The run did not start: ${String(startError)}`)
      setBusy(false)
    }
  }

  return (
    <dialog ref={dialog} className="dialog" aria-labelledby="run-title" onClose={onClose}>
      <form onSubmit={(event) => void submit(event)}>
        <h2 id="run-title" className="card-title">
          Run <span className="mono">{pipeline}</span>
        </h2>
        {filledByLink && (
          <p role="note" className="muted">
            A link filled this in. Check it before you start the run.
          </p>
        )}
        <RunInputEditor
          pipeline={pipeline}
          declaration={declared}
          value={link?.input}
          onChange={(input) => {
            setTyped(input)
            setError(null)
          }}
        />
        <div role="status" aria-label="Problems with the input">
          {inputProblems.length > 0 && (
            <ul className="problems">
              {inputProblems.map((p) => (
                <li key={p}>{p}</li>
              ))}
            </ul>
          )}
        </div>
        <div role="radiogroup" aria-label="How the run asks you">
          {terminalOffered && (
            <label className="check-row">
              <input
                type="radio"
                name="run-answering"
                checked={!withoutTerminal}
                onChange={() => setWithoutTerminal(false)}
              />
              <span>In a terminal</span>
            </label>
          )}
          <label className="check-row">
            <input
              type="radio"
              name="run-answering"
              checked={withoutTerminal || !terminalOffered}
              onChange={() => setWithoutTerminal(true)}
            />
            <span>
              Without a terminal{' '}
              <span className="muted small">(asks you only when a step needs you)</span>
            </span>
          </label>
        </div>
        {checked && problem !== null && (
          <p className="muted small">
            This pipeline runs without a terminal, and asks you here when a step needs you:{' '}
            {problem}
          </p>
        )}
        <label htmlFor="run-name" className="muted">
          Name (optional)
        </label>
        <input
          id="run-name"
          type="text"
          maxLength={120}
          value={name}
          placeholder="For example: Fix login"
          onChange={(event) => setName(event.target.value)}
        />
        <label htmlFor="run-folder" className="muted">
          Folder its agents work in (empty is your home folder)
        </label>
        <PathInput
          id="run-folder"
          className="mono"
          value={folder}
          placeholder="/path/to/a/project"
          onChange={(value) => {
            setFolder(value)
            setFromPrefill(false)
          }}
        />
        {fromPrefill && prefill != null && <p className="muted small">From {prefill.source}</p>}
        {(harnessesIn?.(folder) ?? []).map((label) => (
          <p key={label} className="warn-line" role="status">
            {label} is working in this folder. Its changes and the run&apos;s will mix.
          </p>
        ))}
        <details className="run-selection">
          <summary>
            Harness, model and effort:{' '}
            <span className="muted">{selectionSummary(draft, harnessLabel)}</span>
          </summary>
          <div className="run-selection-row">
            <div className="run-selection-part">
              <label htmlFor="run-harness" className="muted small">
                Harness
              </label>
              <select
                id="run-harness"
                value={draft.harness ?? ''}
                onChange={(event) =>
                  setDraft(
                    chooseHarness(
                      event.target.value === '' ? null : (event.target.value as Harness),
                    ),
                  )
                }
              >
                <option value="">As the definitions say</option>
                {HARNESS_CHOICES.map(([harness, label]) => (
                  <option key={harness} value={harness}>
                    {label}
                  </option>
                ))}
              </select>
            </div>
            <div className="run-selection-part">
              <span className="muted small">Model</span>
              <ModelPicker
                // Another harness has another list and begins with no model.
                key={draft.harness ?? 'none'}
                harness={draft.harness ?? 'Claude'}
                label="Model of the run"
                // The picker keeps its own text, and tells of it as it is typed: a click on "Start
                // run" straight after typing uses it.
                value={null}
                onChange={(model) => setDraft((now) => chooseModel(now, model ?? ''))}
                onDraft={(text) => setDraft((now) => chooseModel(now, text))}
                floating
                disabled={!fields.modelEnabled}
                placeholder={fields.modelEnabled ? 'Its default' : ''}
              />
            </div>
            <div className="run-selection-part">
              <label htmlFor="run-effort" className="muted small">
                Effort
              </label>
              {fields.efforts === null ? (
                <input
                  id="run-effort"
                  type="text"
                  className="mono"
                  disabled={!fields.effortEnabled}
                  value={draft.effort}
                  placeholder={draft.harness === 'Opencode' ? 'A variant' : ''}
                  onChange={(event) => setDraft({ ...draft, effort: event.target.value })}
                />
              ) : (
                <select
                  id="run-effort"
                  disabled={!fields.effortEnabled}
                  value={draft.effort}
                  onChange={(event) => setDraft({ ...draft, effort: event.target.value })}
                >
                  <option value="">Its default</option>
                  {fields.efforts.map((effort) => (
                    <option key={effort} value={effort}>
                      {effort}
                    </option>
                  ))}
                </select>
              )}
            </div>
          </div>
        </details>
        {selectionIssue !== null && (
          <p className="error" role="alert">
            {selectionIssue}
          </p>
        )}
        {firstStep === undefined && firstStepPending === true && (
          <details className="prompt-view">
            <summary>The prompt of the first step, with this input</summary>
            <p className="muted">Building the prompt…</p>
          </details>
        )}
        {firstStep !== undefined && (
          <PromptView
            pipeline={pipeline}
            step={firstStep}
            input={previewInput(typed)}
            label="The prompt of the first step, with this input"
            answering={terminalOffered && !withoutTerminal ? 'terminal' : 'question'}
            openAdded
          />
        )}
        {error !== null && (
          <p className="error" role="alert">
            {error}
          </p>
        )}
        <div className="row end dialog-actions">
          <button type="button" className="secondary" onClick={() => dialog.current?.close()}>
            Cancel
          </button>
          <button type="submit" className="primary" disabled={busy || !checked || blocked}>
            {busy ? 'Starting…' : 'Start run'}
          </button>
        </div>
      </form>
    </dialog>
  )
}
