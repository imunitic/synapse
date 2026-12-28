// The page of a pipeline.

import { useCallback, useMemo, useState } from 'react'
import { listDefinitions, type Definition } from '../domain/definitions.ts'
import { formatDuration } from '../domain/format.ts'
import { layoutGraph } from '../domain/graph.ts'
import { fallThrough, routesFrom } from '../domain/outcomes.ts'
import {
  caseRows,
  describePipeline,
  guardLabel,
  type Instruction,
  type PipelineChoice,
  type PipelineDescription,
  type PipelineStep,
  type Problem,
} from '../domain/pipelines.ts'
import type { RunSelection } from '../../shared/transport.ts'
import { transport } from '../transport/index.ts'
import { useConfig } from '../state/config.tsx'
import { RunDialog } from '../components/RunDialog.tsx'
import { SourceCard } from './DefinitionPage.tsx'
import { GraphView } from '../components/GraphView.tsx'
import { measureGraphText } from '../components/measure-text.ts'
import { PromptView } from '../components/PromptView.tsx'
import { saveExport } from '../components/save-export.ts'
import type { Page } from '../state/state.ts'
import { useLoad } from '../state/useLoad.ts'
import { useWatch } from '../state/useWatch.ts'

function ProblemList({ problems }: { problems: Problem[] }) {
  return (
    <section className="alert" aria-label="Problems" role="alert">
      <h2 className="card-title">This pipeline cannot run</h2>
      <ul className="problems mono">
        {problems.map((p, i) => (
          <li key={i}>
            {p.file !== null && (
              <span className="muted">
                {p.file.split(/[\\/]/).pop()}:{p.line}:{p.column}{' '}
              </span>
            )}
            {p.message}
          </li>
        ))}
      </ul>
    </section>
  )
}

// An instruction is its text, whether it was written on the step or came from a Prompt
// definition; a Prompt definition it came from is listed under "Built from".
function InstructionCell({ instruction }: { instruction: Instruction }) {
  if (instruction === null) return <span className="muted">none</span>
  return <span className="prompt">{instruction.text}</span>
}

// The outcomes a step's edges wait for, and where each leads.
function Routes({ description, step }: { description: PipelineDescription; step: PipelineStep }) {
  const routes = routesFrom(description, step.name)
  const next = fallThrough(description, step.name)
  return (
    <ul className="routes">
      {routes.map((route) => (
        <li key={route.edgeIndex}>
          <span className="mono">
            {route.outcome ?? (route.rule === null ? 'always' : `rule ${route.rule}`)}
          </span>
          <span className="muted">
            {' '}
            → {route.to}
            {route.maxIterations !== null && ` · at most ${route.maxIterations} times`}
            {route.whileDecreasing !== null && ` · while ${route.whileDecreasing} decreases`}
            {route.maxExtensions !== null && ` · up to ${route.maxExtensions} more on a yes`}
            {route.ask && ' · asks first'}
          </span>
        </li>
      ))}
      <li className="muted">otherwise → {next ?? 'the run completes'}</li>
    </ul>
  )
}

// The pipelines a step chooses from, in the order their conditions are tried. One that is not
// among the definitions has no page to open.
function Cases({
  choice,
  definitions,
  onOpen,
}: {
  choice: PipelineChoice
  definitions: Definition[]
  onOpen: (page: Page) => void
}) {
  return (
    <ul className="routes">
      {caseRows(choice).map(({ condition, pipeline }, i) => {
        const found = definitions.find((d) => d.kind === 'pipeline' && d.name === pipeline)
        return (
          <li key={i}>
            <span className="mono">{condition ?? 'otherwise'}</span>
            <span className="muted"> → </span>
            {found === undefined ? (
              <span className="mono">{pipeline}</span>
            ) : (
              <button
                className="link mono"
                onClick={() =>
                  onOpen({
                    kind: 'definition',
                    definition: 'pipeline',
                    name: pipeline,
                    path: found.path,
                  })
                }
              >
                {pipeline}
              </button>
            )}
          </li>
        )
      })}
    </ul>
  )
}

// A time limit in words: `none` for no limit.
function limitText(seconds: number | null): string {
  return seconds === null ? 'none' : formatDuration(seconds)
}

function StepDetails({
  description,
  step,
  definitions,
  onOpen,
}: {
  description: PipelineDescription
  step: PipelineStep
  definitions: Definition[]
  onOpen: (page: Page) => void
}) {
  return (
    <section className="card" aria-label={`Step ${step.name}`}>
      <h2 className="card-title">
        Step <span className="mono accent">{step.name}</span>
      </h2>
      <dl className="facts">
        <dt>Harness</dt>
        <dd className="mono">{step.harness}</dd>
        <dt>Model</dt>
        <dd className="mono">{step.model ?? 'the harness default'}</dd>
        <dt>Permissions</dt>
        <dd className="mono">{step.permissions}</dd>
        <dt>Timeout</dt>
        <dd className="mono">{limitText(step.timeout_seconds)}</dd>
        {step.idle_timeout_seconds != null && (
          <>
            <dt>Idle timeout</dt>
            <dd className="mono">{limitText(step.idle_timeout_seconds)}</dd>
          </>
        )}
        {step.command_timeout_seconds != null && (
          <>
            <dt>Command timeout</dt>
            <dd className="mono">{limitText(step.command_timeout_seconds)}</dd>
          </>
        )}
        <dt>Retries</dt>
        <dd className="mono">{step.retries}</dd>
        {!!step.choice && (
          <>
            <dt>Runs</dt>
            <dd>
              <Cases choice={step.choice} definitions={definitions} onOpen={onOpen} />
            </dd>
          </>
        )}
        <dt>Built from</dt>
        <dd>
          {step.origins.length === 0 && <span className="muted">the step alone</span>}
          {step.origins.map((origin) => (
            <button
              key={origin.name}
              className="link mono"
              onClick={() =>
                onOpen({
                  kind: 'definition',
                  definition: origin.kind,
                  name: origin.name,
                  path: origin.file,
                })
              }
            >
              {origin.kind} {origin.name}
            </button>
          ))}
        </dd>
        <dt>Role</dt>
        <dd>
          <InstructionCell instruction={step.role} />
        </dd>
        <dt>Assignment</dt>
        <dd>
          <InstructionCell instruction={step.assignment} />
        </dd>
        <dt>Outcomes</dt>
        <dd>
          {step.outcomes === null ? (
            <span className="muted">any word: the step declares none</span>
          ) : (
            <ul className="outcomes">
              {step.outcomes.map((outcome) => (
                <li key={outcome.word}>
                  <span className="mono">{outcome.word}</span>
                  <span className="muted"> · {outcome.meaning}</span>
                </li>
              ))}
            </ul>
          )}
        </dd>
        <dt>Routes on</dt>
        <dd>
          <Routes description={description} step={step} />
        </dd>
        <dt>Prompt</dt>
        <dd>
          <PromptView pipeline={description.name} step={step.name} />
        </dd>
      </dl>
    </section>
  )
}

function Edges({ description }: { description: PipelineDescription }) {
  const { limits } = description
  return (
    <section className="card" aria-label="Edges and limits">
      <h2 className="card-title">Edges and limits</h2>
      {description.edges.length === 0 && <p className="muted">No edges: the steps run in order.</p>}
      <ul className="problems mono">
        {description.edges.map((edge) => (
          <li key={edge.index}>
            {edge.from} → {edge.to}
            <span className="muted">
              {' '}
              · {guardLabel(edge.guard) ?? 'always'}
              {edge.max_iterations !== null && ` · at most ${edge.max_iterations} times`}
              {edge.while_decreasing && ` · while ${edge.while_decreasing} decreases`}
              {!!edge.max_extensions && ` · up to ${edge.max_extensions} more on a yes`}
              {edge.ask && ' · asks first'}
            </span>
          </li>
        ))}
      </ul>
      <p className="muted">
        Step ceiling {limits.step_ceiling ?? 'none'} · default timeout{' '}
        {limitText(limits.default_timeout_seconds)}
        {limits.default_idle_timeout_seconds != null &&
          ` · default idle timeout ${limitText(limits.default_idle_timeout_seconds)}`}
        {limits.default_command_timeout_seconds != null &&
          ` · default command timeout ${limitText(limits.default_command_timeout_seconds)}`}{' '}
        · runner {limits.runner}
      </p>
    </section>
  )
}

// A pipeline: its steps and edges as the CLI resolves them, the step chosen,
// and the file.
export function PipelinePage({
  name,
  path,
  onOpen,
  onEdit,
  onStartInteractive,
}: {
  name: string
  path: string
  onOpen: (page: Page) => void
  onEdit: () => void
  // An interactive run of this pipeline is started in the terminals, with this input and name.
  onStartInteractive: (
    input: unknown,
    folder: string,
    runName?: string,
    selection?: RunSelection,
  ) => void
}) {
  const load = useCallback(async () => {
    const [described, definitions] = await Promise.all([
      describePipeline(transport, name),
      // Only for the links to a step's pipelines, so the page opens without it.
      listDefinitions(transport).catch(() => []),
    ])
    return { described, definitions }
  }, [name])
  const { state, reload } = useLoad(load)
  useWatch('definitions', reload)
  const [chosen, setChosen] = useState<string | null>(null)
  const [running, setRunning] = useState(false)
  const [exportError, setExportError] = useState<string | null>(null)
  const { state: config } = useConfig()
  const hasWorkDir = config.status === 'ready' && config.config.workDir !== null

  const description =
    state.status === 'ready' && state.data.described.ok ? state.data.described.description : null
  const graph = useMemo(
    () => (description === null ? null : layoutGraph(description, measureGraphText)),
    [description],
  )
  const selected = description?.steps.find((s) => s.name === chosen) ?? description?.steps[0]

  async function handleExport() {
    setExportError(null)
    try {
      await saveExport(name)
    } catch (error) {
      setExportError(error instanceof Error ? error.message : String(error))
    }
  }

  return (
    <div className="page full">
      <div className="page-head">
        <div>
          <p className="eyebrow">Pipeline</p>
          <h1 className="page-title">{name}</h1>
        </div>
        <div className="head-actions">
          {description !== null && !hasWorkDir && (
            <span className="muted small">Set a work directory first.</span>
          )}
          <button
            className="secondary"
            disabled={description === null}
            onClick={() => void handleExport()}
          >
            Export
          </button>
          <button className="secondary" onClick={onEdit}>
            Edit
          </button>
          <button
            className="primary"
            disabled={description === null || !hasWorkDir}
            onClick={() => setRunning(true)}
          >
            Run
          </button>
        </div>
      </div>
      {exportError !== null && (
        <p className="alert" role="alert">
          Could not export the pipeline: {exportError}
        </p>
      )}
      {running && (
        <RunDialog
          pipeline={name}
          firstStep={description?.steps[0]?.name}
          input={description?.input}
          onClose={() => setRunning(false)}
          // The pipeline's page stays; the run is in the Executions list.
          onStarted={() => setRunning(false)}
          onStartInteractive={(input, folder, runName, selection) => {
            setRunning(false)
            onStartInteractive(input, folder, runName, selection)
          }}
          defaultFolder={config.status === 'ready' ? (config.config.terminalFolder ?? '') : ''}
        />
      )}
      {state.status === 'loading' && <p className="muted">Loading…</p>}
      {state.status === 'failed' && (
        <p role="alert">Could not describe the pipeline: {state.error}</p>
      )}
      {state.status === 'ready' && !state.data.described.ok && (
        <ProblemList problems={state.data.described.problems} />
      )}
      {state.status === 'ready' &&
        description !== null &&
        graph !== null &&
        selected !== undefined && (
          <>
            <section className="card graph-card" aria-label="Graph">
              <GraphView
                graph={graph}
                selected={selected.name}
                onSelect={setChosen}
                subtitles={Object.fromEntries(description.steps.map((s) => [s.name, s.harness]))}
              />
            </section>
            <StepDetails
              description={description}
              step={selected}
              definitions={state.data.definitions}
              onOpen={onOpen}
            />
            <Edges description={description} />
          </>
        )}
      <SourceCard path={path} />
    </div>
  )
}
