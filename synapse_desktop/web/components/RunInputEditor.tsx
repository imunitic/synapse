import { Fragment, useEffect, useMemo, useRef, useState } from 'react'
import { fieldReference, sampleInput, takesText } from '../domain/input-declaration.ts'
import type { InputDeclaration } from '../domain/pipelines.ts'
import { runInput, type InputMode, type RunInput } from '../domain/run-input.ts'
import { CodeEditor } from './CodeEditor.tsx'
import { DescribeRun } from './DescribeRun.tsx'
import { PencilIcon } from './icons.tsx'

// What a pipeline is to work on, as a sentence or as JSON. A sentence is offered only when the
// pipeline takes one. A pipeline that declares its input gets a sample to fill in and a reference of
// its fields, and its JSON editor has a pencil: a sentence that describes the run, from which an
// agent writes the JSON. That goes into the editor as one change that undo takes back. The editor
// tells what the input is now, on every change and once when it is shown.

// No edits to mark in the editor.
const noMarks: [] = []

// The editor of a run's input; `onChange` is told what it holds.
export function RunInputEditor({
  pipeline,
  declaration: declared,
  value,
  onChange,
}: {
  pipeline: string
  // What the pipeline declares as its input: null when it declares none, undefined while the
  // pipeline is still being read.
  declaration?: InputDeclaration | null
  // The input the editor starts with; none starts empty.
  value: unknown
  onChange: (input: RunInput) => void
}) {
  // A sentence is offered only when the pipeline takes one; until that is known it is offered.
  const showText = declared === undefined || takesText(declared)
  const startsAsText = value === undefined || value === null || typeof value === 'string'
  const [mode, setMode] = useState<InputMode>(startsAsText && showText ? 'text' : 'json')
  const [text, setText] = useState(typeof value === 'string' ? value : '')
  // The text the JSON editor starts with: a sample of the declared fields, or an empty object.
  const startJson = useMemo(() => (declared ? sampleInput(declared) : '{}'), [declared])
  const initialJson =
    value === undefined || value === null || (typeof value === 'string' && showText)
      ? startJson
      : JSON.stringify(value, null, 2)
  const [json, setJson] = useState(initialJson)
  // The text the JSON editor is given when it is shown: the editor is not there while the Text tab
  // is, so coming back to it must bring back what was typed, not the sample.
  const [editorStart, setEditorStart] = useState(initialJson)
  const [startedWith, setStartedWith] = useState(initialJson)
  // The sample can come after the editor is shown, once the pipeline has been read. It takes the
  // place of what the editor started with only while that is unchanged: what a person has already
  // typed is never replaced.
  if (startedWith !== initialJson) {
    setStartedWith(initialJson)
    if (json === startedWith) {
      setJson(initialJson)
      setEditorStart(initialJson)
    }
  }
  // The describe box is open, and the text an agent wrote, given to the editor as one change.
  const [describing, setDescribing] = useState(false)
  const [filled, setFilled] = useState<{ id: number; text: string } | null>(null)

  const inputMode: InputMode = showText ? mode : 'json'
  const typed = runInput(inputMode, text, json)
  const told = useRef(onChange)
  told.current = onChange
  const key = JSON.stringify(typed)
  useEffect(() => {
    told.current(typed)
    // The input is told again only when it changes.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [key])

  return (
    <>
      {showText && (
        <div className="subtabs" role="tablist" aria-label="Kind of input">
          <button
            type="button"
            role="tab"
            className="subtab"
            aria-selected={mode === 'text'}
            aria-pressed={mode === 'text'}
            onClick={() => {
              // The editor is mounted again on return, and would take the old fill again.
              setFilled(null)
              setMode('text')
            }}
          >
            Text
          </button>
          <button
            type="button"
            role="tab"
            className="subtab"
            aria-selected={mode === 'json'}
            aria-pressed={mode === 'json'}
            onClick={() => {
              if (mode !== 'json') setEditorStart(json)
              setMode('json')
            }}
          >
            JSON
          </button>
        </div>
      )}
      {inputMode === 'text' ? (
        <>
          <label htmlFor="run-input" className="muted">
            What should this pipeline work on?
          </label>
          <textarea
            id="run-input"
            rows={5}
            value={text}
            placeholder="For example: Add a --verbose flag to the command line"
            onChange={(event) => setText(event.target.value)}
          />
        </>
      ) : (
        <>
          <div className="row">
            <p className="muted">Input as JSON</p>
            {declared && (
              <button
                type="button"
                className="icon-button"
                aria-label="Fill in with an agent"
                title="Fill in with an agent"
                aria-expanded={describing}
                onClick={() => setDescribing(!describing)}
              >
                <PencilIcon />
              </button>
            )}
          </div>
          {declared && describing && (
            <DescribeRun
              pipeline={pipeline}
              current={json}
              onFilled={(filledText) => {
                setJson(filledText)
                setFilled((last) => ({ id: (last?.id ?? 0) + 1, text: filledText }))
              }}
              onClose={() => setDescribing(false)}
            />
          )}
          <CodeEditor
            initial={editorStart}
            onChange={setJson}
            marks={noMarks}
            label="Input as JSON"
            language="json"
            replacement={filled}
          />
          {declared && (
            <dl className="facts small" aria-label="Fields of the input">
              {fieldReference(declared).map((field) => (
                <Fragment key={field.name}>
                  <dt className="mono">{field.name}</dt>
                  <dd>
                    {field.type} · {field.required ? 'required' : 'optional'}{' '}
                    <span className="muted">{field.description}</span>
                  </dd>
                </Fragment>
              ))}
            </dl>
          )}
        </>
      )}
    </>
  )
}
