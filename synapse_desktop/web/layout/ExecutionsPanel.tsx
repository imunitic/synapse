// The side panel of runs.

import { useEffect, useState, type Dispatch } from 'react'
import {
  DELETE_ONE_CONFIRM,
  keptReasonText,
  listExecutions,
  removeExecutions,
  runLabel,
  runRow,
  waitingFor,
  type CleanupResult,
  type ExecutionSummary,
} from '../domain/executions.ts'
import { canRestart, restartRun } from '../domain/restart.ts'
import { transport } from '../transport/index.ts'
import { PlayIcon, TrashIcon } from '../components/icons.tsx'
import {
  isLiveRun,
  openRunTerminal,
  type Action,
  type Restart,
  type ShellState,
} from '../state/state.ts'
import { RefreshButton } from '../components/RefreshButton.tsx'
import { StatusBadge } from '../components/StatusBadge.tsx'
import { CleanupDialog } from '../components/CleanupDialog.tsx'
import { useLoad } from '../state/useLoad.ts'
import { useWatch } from '../state/useWatch.ts'

// What no file shows, such as a run that died, is looked for now and then.
const REFRESH_MS = 30_000

function deleteMany(count: number): string {
  return `Delete the records of ${count} runs? Their transcripts, patches and outcomes are removed. The changes they made in the repository stay.`
}

function loadExecutions() {
  return listExecutions(transport)
}

function messageOf(error: unknown): string {
  return error instanceof Error ? error.message : String(error)
}

// The runs a removal kept, named as the list shows them, or null when it kept none.
function keptMessage(kept: CleanupResult['kept'], runs: ExecutionSummary[]): string | null {
  if (kept.length === 0) return null
  const named = kept.map((one) => {
    const run = runs.find((each) => each.id === one.id)
    const label = run === undefined ? one.id : runLabel(run).title
    return `${label} (${keptReasonText(one.reason)})`
  })
  return `Not removed: ${named.join(', ')}`
}

// The ids of the runs that can be deleted: every one that is not running.
function deletable(runs: ExecutionSummary[]): string[] {
  return runs.filter((run) => run.status !== 'running').map((run) => run.id)
}

// Lists the runs, opens one, and removes the records of those selected or old.
export function ExecutionsPanel({
  state,
  dispatch,
}: {
  state: ShellState
  dispatch: Dispatch<Action>
}) {
  const { state: load, reload, reading } = useLoad(loadExecutions, REFRESH_MS)
  useWatch('work', reload)
  const [problem, setProblem] = useState<string | null>(null)
  // The runs ticked in selection mode, or null when the panel is not in it.
  const [selected, setSelected] = useState<Set<string> | null>(null)
  const selecting = selected !== null
  const [cleaning, setCleaning] = useState(false)

  useEffect(() => {
    if (!selecting) return
    function onKey(event: KeyboardEvent) {
      if (event.key === 'Escape') setSelected(null)
    }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [selecting])

  function toggle(id: string) {
    setSelected((current) => {
      const next = new Set(current)
      if (next.has(id)) next.delete(id)
      else next.add(id)
      return next
    })
  }

  function setRestart(id: string, restart: Restart | null) {
    dispatch({ type: 'setRestart', id, restart })
  }

  // Selecting runs closes the confirmations that are open. A start that is under way is kept, so
  // that it cannot be asked for twice.
  function startSelecting() {
    setSelected(new Set())
    for (const [id, one] of Object.entries(state.restarts)) {
      if (one.step === 'confirm') setRestart(id, null)
    }
  }

  async function restart(id: string) {
    setRestart(id, { step: 'starting', from: 'row' })
    try {
      const started = await restartRun(transport, localStorage, id, (...start) =>
        dispatch(openRunTerminal(Math.random().toString(36).slice(2, 8), ...start)),
      )
      setRestart(id, null)
      if (started !== null) dispatch({ type: 'openPage', page: { kind: 'execution', id: started } })
    } catch (error) {
      setRestart(id, { step: 'failed', error: messageOf(error) })
    }
  }

  async function remove(ids: string[], runs: ExecutionSummary[]) {
    setProblem(null)
    try {
      const result = await removeExecutions(transport, ids)
      dispatch({ type: 'executionsRemoved', ids: result.removed })
      setProblem(keptMessage(result.kept, runs))
    } catch (error) {
      setProblem(messageOf(error))
    }
    reload()
  }

  return (
    <>
      <div className="panel-header">
        <h2 className="panel-title">Executions</h2>
        <div className="row panel-header-actions">
          {!selecting && (
            <>
              <button className="subtab" onClick={startSelecting}>
                Select
              </button>
              <button className="subtab" onClick={() => setCleaning(true)}>
                Clean up
              </button>
            </>
          )}
          <RefreshButton label="Refresh the list" onRefresh={reload} busy={reading} />
        </div>
      </div>
      {selected !== null && (
        <div className="head-actions panel-action">
          <span className="muted small">{selected.size} selected</span>
          <button
            className="subtab"
            onClick={() => {
              const finished = load.status === 'ready' ? deletable(load.data) : []
              const all = finished.length > 0 && finished.every((id) => selected.has(id))
              setSelected(all ? new Set() : new Set(finished))
            }}
          >
            Select all
          </button>
          <button
            className="danger"
            disabled={selected.size === 0}
            onClick={() => {
              if (!window.confirm(deleteMany(selected.size))) return
              const runs = load.status === 'ready' ? load.data : []
              setSelected(null)
              void remove([...selected], runs)
            }}
          >
            Delete {selected.size}
          </button>
          <button className="subtab" onClick={() => setSelected(null)}>
            Cancel
          </button>
        </div>
      )}
      {cleaning && (
        <CleanupDialog
          runs={load.status === 'ready' ? load.data : []}
          onClose={() => setCleaning(false)}
          onRemoved={(removed) => {
            dispatch({ type: 'executionsRemoved', ids: removed })
            setCleaning(false)
            reload()
          }}
        />
      )}
      {problem !== null && (
        <p className="panel-empty" role="alert">
          {problem}
        </p>
      )}
      {load.status === 'loading' && <p className="panel-empty">Loading…</p>}
      {load.status === 'failed' && (
        <p className="panel-empty" role="alert">
          {load.error}
        </p>
      )}
      {load.status === 'ready' && load.data.length === 0 && (
        <>
          <p className="panel-empty">No executions found. A run starts from a pipeline's page.</p>
          <div className="panel-action">
            <button
              className="secondary"
              onClick={() => {
                dispatch({ type: 'selectDefinitionKind', kind: 'pipeline' })
                dispatch({ type: 'selectSection', section: 'definitions' })
              }}
            >
              Open the pipelines
            </button>
          </div>
        </>
      )}
      {load.status === 'ready' && (
        <div className="list">
          {load.data.map((run) => {
            const row = runRow(run)
            const asked = state.restarts[run.id]
            const live = state.terminals.some((t) => isLiveRun(t) && t.executionId === run.id)
            // A running run shows its restart button too, which does nothing until the run ends.
            // While runs are being selected, the row and its buttons do nothing: the checkbox is
            // what chooses a run.
            const going = run.status === 'running' || live
            const restartable = canRestart(run.status, live)
            const questioned =
              asked?.step === 'confirm' || (asked?.step === 'starting' && asked.from === 'row')
            return (
              <div key={run.id} className="list-entry">
                <div className="list-row" data-execution={run.id}>
                  {selected !== null && (
                    <input
                      type="checkbox"
                      aria-label={`Select ${row.title}`}
                      disabled={run.status === 'running'}
                      checked={selected.has(run.id)}
                      onChange={() => toggle(run.id)}
                    />
                  )}
                  <button
                    className="list-item"
                    title={run.id}
                    aria-current={state.activeId === `execution:${run.id}` ? 'true' : undefined}
                    disabled={selecting}
                    onClick={() =>
                      dispatch({ type: 'openPage', page: { kind: 'execution', id: run.id } })
                    }
                  >
                    <span className="list-line">
                      <span className="list-name list-name-one-line">{row.title}</span>
                      {waitingFor(run) !== null ? (
                        <span className="badge" data-status="waiting">
                          needs you
                        </span>
                      ) : (
                        <StatusBadge status={run.status} />
                      )}
                    </span>
                    {row.details.length > 0 && (
                      <span className="list-note list-note-one-line">
                        {row.details.join(' · ')}
                      </span>
                    )}
                  </button>
                  {(going || restartable) && (
                    <button
                      className="icon-button list-action list-run"
                      aria-label="Restart this run"
                      title="Restart this run"
                      disabled={selecting || going || asked?.step === 'starting'}
                      onClick={() => setRestart(run.id, { step: 'confirm' })}
                    >
                      <PlayIcon />
                    </button>
                  )}
                  {run.status !== 'running' && (
                    <button
                      className="icon-button list-action"
                      aria-label="Delete this run"
                      title="Delete this run"
                      disabled={selecting}
                      onClick={() => {
                        if (window.confirm(DELETE_ONE_CONFIRM)) void remove([run.id], load.data)
                      }}
                    >
                      <TrashIcon />
                    </button>
                  )}
                </div>
                {!selecting && restartable && questioned && (
                  <div className="confirm" role="alertdialog" aria-label="Are you sure?">
                    <p className="small">
                      You are about to restart {runLabel(run).title}. A new run of{' '}
                      {run.pipeline ?? 'unknown pipeline'} starts with the same input.
                    </p>
                    <div className="row">
                      <button
                        className="secondary"
                        disabled={asked?.step === 'starting'}
                        onClick={() => setRestart(run.id, null)}
                      >
                        Cancel
                      </button>
                      <button
                        className="primary"
                        disabled={asked?.step === 'starting'}
                        onClick={() => void restart(run.id)}
                      >
                        Restart
                      </button>
                    </div>
                  </div>
                )}
                {asked?.step === 'failed' && (
                  <div className="confirm" role="alert">
                    <p className="small">Could not restart the run: {asked.error}</p>
                    <button className="secondary" onClick={() => setRestart(run.id, null)}>
                      Close
                    </button>
                  </div>
                )}
              </div>
            )
          })}
        </div>
      )}
    </>
  )
}
