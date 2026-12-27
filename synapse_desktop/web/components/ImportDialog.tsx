// The dialog that imports a pipeline.

import { useCallback, useEffect, useRef, useState } from 'react'
import {
  importPipeline,
  previewImport,
  unresolved,
  type ImportAnswer,
  type ImportDefinition,
} from '../domain/pipeline-files.ts'
import { transport } from '../transport/index.ts'
import { CodeEditor } from './CodeEditor.tsx'
import { SideBySide } from './SideBySide.tsx'

// Where the text of an export came from, which is also where a refusal of it is shown.
type Source = 'file' | 'paste'

// An export the engine has read: its text, and what an import of it would do.
interface Previewed {
  text: string
  answer: ImportAnswer
}

function messageOf(error: unknown): string {
  return error instanceof Error ? error.message : String(error)
}

// A definition of the export with its whole text, so that every prompt can be read. One that is
// different here is replaced only when the person chooses it.
function DefinitionEntry({
  definition,
  replaced,
  onReplace,
  onCompare,
}: {
  definition: ImportDefinition
  replaced: boolean
  onReplace: (replace: boolean) => void
  onCompare: () => void
}) {
  const { kind, name, state, file, text } = definition
  const [open, setOpen] = useState(state !== 'same')
  return (
    <li aria-label={`${kind} ${name}`}>
      <details open={open} onToggle={(event) => setOpen(event.currentTarget.open)}>
        <summary>
          {kind} <span className="mono">{name}</span> <span className="badge">{state}</span>
        </summary>
        <p className="muted small mono import-file">{file}</p>
        {/* An editor made while it is folded cannot measure itself. */}
        {open && <CodeEditor initial={text} label={`Text of ${name}`} readOnly />}
      </details>
      {state === 'different' && (
        <div className="row">
          <label className="check-row">
            <input
              type="checkbox"
              checked={replaced}
              onChange={(event) => onReplace(event.target.checked)}
            />
            <span>Replace mine</span>
          </label>
          <button type="button" className="secondary small" onClick={onCompare}>
            Compare
          </button>
        </div>
      )}
    </li>
  )
}

// Imports a pipeline from the text of an export: a file picked here or dropped on the panel, or
// pasted text. What it would do is shown first, and nothing is written until the person confirms.
export function ImportDialog({
  dropped,
  onClose,
  onImported,
  onOpenPipeline,
}: {
  // A file dropped on the panel, previewed at once; null to start with the picker.
  dropped: File | null
  onClose: () => void
  // The definitions were written; the lists are read again.
  onImported: () => void
  onOpenPipeline: (name: string, path: string) => void
}) {
  const dialog = useRef<HTMLDialogElement>(null)
  const [pasted, setPasted] = useState('')
  const [pasteOpen, setPasteOpen] = useState(false)
  const [refusal, setRefusal] = useState<{ source: Source; reason: string } | null>(null)
  const [busy, setBusy] = useState(false)
  const [previewed, setPreviewed] = useState<Previewed | null>(null)
  const [replace, setReplace] = useState<ReadonlySet<string>>(new Set())
  const [comparing, setComparing] = useState<ImportDefinition | null>(null)
  // Something here changed after the preview, so the import stopped.
  const [changed, setChanged] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [result, setResult] = useState<ImportAnswer | null>(null)
  // The number of the last preview asked for; the answer to an older one is dropped.
  const asked = useRef(0)

  useEffect(() => {
    dialog.current?.showModal()
  }, [])

  const show = useCallback((next: Previewed | null) => {
    setPreviewed(next)
    setReplace(new Set())
    setChanged(false)
    setError(null)
  }, [])

  const preview = useCallback(
    async (source: Source, read: () => Promise<string>) => {
      asked.current += 1
      const mine = asked.current
      setBusy(true)
      setRefusal(null)
      try {
        const text = await read()
        const answer = await previewImport(transport, text)
        if (mine === asked.current) show({ text, answer })
      } catch (failure) {
        if (mine === asked.current) setRefusal({ source, reason: messageOf(failure) })
      } finally {
        if (mine === asked.current) setBusy(false)
      }
    },
    [show],
  )

  useEffect(() => {
    if (dropped !== null) void preview('file', () => dropped.text())
  }, [dropped, preview])

  async function runImport({ text }: Previewed) {
    setBusy(true)
    setChanged(false)
    setError(null)
    try {
      const answer = await importPipeline(transport, text, [...replace])
      if (answer.imported) {
        setResult(answer)
        onImported()
      } else {
        show({ text, answer })
        setChanged(true)
      }
    } catch (failure) {
      setError(messageOf(failure))
    } finally {
      setBusy(false)
    }
  }

  function chooseReplace(name: string, chosen: boolean) {
    const next = new Set(replace)
    if (chosen) next.add(name)
    else next.delete(name)
    setReplace(next)
  }

  const refusalOf = (source: Source) =>
    refusal?.source === source && (
      <p className="error" role="alert">
        {refusal.reason}
      </p>
    )

  const cancel = (
    <button
      type="button"
      className="secondary"
      disabled={busy && previewed !== null}
      onClick={() => dialog.current?.close()}
    >
      Cancel
    </button>
  )

  function chooseView() {
    return (
      <form
        onSubmit={(event) => {
          event.preventDefault()
          if (pasted.trim() !== '') void preview('paste', () => Promise.resolve(pasted))
        }}
      >
        <label htmlFor="import-file" className="muted">
          Export file
        </label>
        <input
          id="import-file"
          type="file"
          accept=".json"
          // So that the same file can be picked again after it was corrected.
          onClick={(event) => {
            event.currentTarget.value = ''
          }}
          onChange={(event) => {
            const file = event.target.files?.[0]
            if (file !== undefined) void preview('file', () => file.text())
          }}
        />
        {refusalOf('file')}
        <details open={pasteOpen} onToggle={(event) => setPasteOpen(event.currentTarget.open)}>
          <summary>Paste the export instead</summary>
          <div className="import-paste">
            <label htmlFor="import-text" className="muted">
              Content of the export file
            </label>
            <textarea
              id="import-text"
              className="mono"
              rows={10}
              spellCheck={false}
              value={pasted}
              onChange={(event) => setPasted(event.target.value)}
            />
            {refusalOf('paste')}
            <div className="row end">
              <button type="submit" className="primary" disabled={busy || pasted.trim() === ''}>
                Preview
              </button>
            </div>
          </div>
        </details>
        {busy && <p className="muted">Reading the export…</p>}
        <div className="row end dialog-actions">{cancel}</div>
      </form>
    )
  }

  function previewView(shown: Previewed) {
    const { answer } = shown
    return (
      <form
        onSubmit={(event) => {
          event.preventDefault()
          void runImport(shown)
        }}
      >
        <p>
          <strong className="mono">{answer.pipeline}</strong>
          {answer.exportedBy !== '' && (
            <span className="muted"> exported by {answer.exportedBy}</span>
          )}
        </p>
        {changed && (
          <p className="alert" role="alert">
            Nothing was imported: a definition here has changed since the preview. This is the new
            preview.
          </p>
        )}
        {answer.warnings.length > 0 && (
          <section aria-label="Warnings">
            <ul className="problems">
              {answer.warnings.map((warning) => (
                <li key={warning}>{warning}</li>
              ))}
            </ul>
          </section>
        )}
        <p>
          This pipeline runs agents that may change files in your repositories. Read its prompts
          before you import it.
        </p>
        <ul className="import-definitions" aria-label="Definitions">
          {answer.definitions.map((definition) => (
            <DefinitionEntry
              key={`${definition.kind}:${definition.name}:${definition.state}`}
              definition={definition}
              replaced={replace.has(definition.name)}
              onReplace={(chosen) => chooseReplace(definition.name, chosen)}
              onCompare={() => setComparing(definition)}
            />
          ))}
        </ul>
        {error !== null && (
          <p className="error" role="alert">
            {error}
          </p>
        )}
        <div className="row end dialog-actions">
          <button type="button" className="secondary" disabled={busy} onClick={() => show(null)}>
            Back
          </button>
          {cancel}
          <button
            type="submit"
            className="primary"
            disabled={busy || unresolved(answer, replace).length > 0}
          >
            {busy ? 'Importing…' : 'Import'}
          </button>
        </div>
      </form>
    )
  }

  function resultView(answer: ImportAnswer) {
    const { pipeline, definitions, problems } = answer
    const file = definitions.find((d) => d.kind === 'pipeline' && d.name === pipeline)?.file
    // A warning may be about any file here, so it is no reason why this pipeline cannot run.
    const reasons = problems.filter((p) => p.severity === 'error')
    return (
      <div className="import-result">
        {answer.checkPassed === true ? (
          <p role="status">Imported. It can run.</p>
        ) : (
          <section className="alert" role="alert" aria-label="Problems">
            <p>Imported, but it cannot run yet:</p>
            <ul className="problems mono">
              {reasons.map((p, i) => (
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
        )}
        <div className="row end dialog-actions">
          <button type="button" className="secondary" onClick={() => dialog.current?.close()}>
            Close
          </button>
          {file !== undefined && (
            <button
              type="button"
              className="primary"
              onClick={() => onOpenPipeline(pipeline, file)}
            >
              Open {pipeline}
            </button>
          )}
        </div>
      </div>
    )
  }

  return (
    <dialog
      ref={dialog}
      className="dialog import-dialog"
      aria-labelledby="import-title"
      onClose={onClose}
    >
      <h2 id="import-title" className="card-title">
        Import a pipeline
      </h2>
      {result !== null
        ? resultView(result)
        : previewed !== null
          ? previewView(previewed)
          : chooseView()}
      {comparing !== null && comparing.here !== null && (
        <SideBySide
          old={{ path: `${comparing.name}.synapse`, text: comparing.here }}
          new={{ path: `${comparing.name}.synapse`, text: comparing.text }}
          // Beside the path, where a change of a repository names the repository.
          repository={{ name: 'Old is yours, new is the import', folder: comparing.file }}
          line={null}
          onClose={() => setComparing(null)}
        />
      )}
    </dialog>
  )
}
