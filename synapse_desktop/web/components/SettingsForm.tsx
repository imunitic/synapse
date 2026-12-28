// The inputs of the settings.

import { useState } from 'react'
import {
  clearSetting,
  defaultChoice,
  isWholeNumber,
  saveSetting,
  type SynapseSetting,
  type SynapseSettings,
  wordsOf,
} from '../domain/settings.ts'
import { transport } from '../transport/index.ts'
import { PathInput } from './PathInput.tsx'

// Where a setting's value in force comes from, in words.
function sourceText(setting: SynapseSetting): string {
  switch (setting.source) {
    case 'environment':
      return setting.shadowed
        ? `${setting.value ?? ''} from the environment, which wins over the file's ${setting.file_value ?? ''}`
        : `${setting.value ?? ''} from the environment`
    case 'file':
      return `${setting.value ?? ''} from the file`
    case 'default':
      return `${setting.value ?? ''}, the default`
    case 'unset':
      return setting.required ? 'not set, and nothing works until it is' : 'not set'
  }
}

// One setting: what the file says, as an input of the kind it has. A change is
// written when the input is left or Enter is pressed; the program says if the
// value does not fit.
function SettingRow({ setting, onChanged }: { setting: SynapseSetting; onChanged: () => void }) {
  const inFile = setting.file_value ?? ''
  const [draft, setDraft] = useState(inFile)
  const [failure, setFailure] = useState<string | null>(null)
  const [saving, setSaving] = useState(false)

  async function commit(next: string) {
    if (next === inFile) {
      setFailure(null)
      return
    }
    if (setting.kind === 'number' && next !== '' && !isWholeNumber(next)) {
      setFailure(`${setting.key} takes a whole number of at most 9 digits`)
      return
    }
    setSaving(true)
    try {
      if (next === '') await clearSetting(transport, setting.key)
      else await saveSetting(transport, setting.key, next)
      setFailure(null)
      onChanged()
    } catch (error) {
      setFailure(String(error).replace(/^Error: (synapse-config: )?/, ''))
    } finally {
      setSaving(false)
    }
  }

  function onKeyDown(event: React.KeyboardEvent<HTMLInputElement>) {
    if (event.key === 'Enter') event.currentTarget.blur()
    if (event.key === 'Escape') {
      // Back to what the file says, with the refusal gone.
      setDraft(inFile)
      setFailure(null)
    }
  }

  const id = `setting-${setting.key}`
  const words = wordsOf(setting)
  return (
    <div className="setting">
      <div className="setting-head">
        <label htmlFor={id} className="mono setting-key">
          {setting.key}
        </label>
        {setting.required && <span className="muted small">required</span>}
      </div>
      <p className="muted small">{setting.description}</p>
      {setting.kind === 'toggle' ? (
        <label className="row">
          <input
            id={id}
            type="checkbox"
            checked={inFile !== ''}
            disabled={saving}
            onChange={(event) => void commit(event.target.checked ? '1' : '')}
          />
          <span>On</span>
        </label>
      ) : words !== null ? (
        <select
          id={id}
          value={inFile}
          disabled={saving}
          onChange={(event) => void commit(event.target.value)}
        >
          <option value="">{defaultChoice(setting)}</option>
          {/* A word the file has that does not fit is shown as it is, not as the default. */}
          {inFile !== '' && !words.includes(inFile) && <option value={inFile}>{inFile}</option>}
          {words.map((word) => (
            <option key={word} value={word}>
              {word}
            </option>
          ))}
        </select>
      ) : setting.kind === 'path' ? (
        <PathInput
          id={id}
          className="mono"
          value={draft}
          disabled={saving}
          placeholder={setting.default ?? 'not set'}
          onChange={setDraft}
          onPick={(chosen) => void commit(chosen)}
          onBlur={() => void commit(draft.trim())}
          onKeyDown={onKeyDown}
        />
      ) : (
        <input
          id={id}
          className="mono"
          value={draft}
          disabled={saving}
          inputMode={setting.kind === 'number' ? 'numeric' : undefined}
          placeholder={setting.default ?? 'not set'}
          onChange={(event) => setDraft(event.target.value)}
          onBlur={() => void commit(draft.trim())}
          onKeyDown={onKeyDown}
        />
      )}
      <p className="muted small" aria-live="polite">
        {sourceText(setting)}
        {inFile !== '' && (
          <>
            {' · '}
            <button
              className="link"
              disabled={saving}
              onClick={() => {
                setDraft('')
                void commit('')
              }}
            >
              Reset
            </button>
          </>
        )}
      </p>
      {failure !== null && (
        <p className="error" role="alert">
          {failure}
        </p>
      )}
    </div>
  )
}

// Some of the settings of `synapse.conf`, one input to a setting.
export function SettingsForm({
  title,
  settings,
  write,
  onChanged,
}: {
  title: string
  // The settings of this page, and the file a change is written to.
  settings: SynapseSetting[]
  write: SynapseSettings['write']
  onChanged: () => void
}) {
  return (
    <section className="card" aria-label={title}>
      <h2 className="card-title">{title}</h2>
      <p className="muted small">
        These are the settings of <span className="mono">synapse.conf</span>.{' '}
        {write === null
          ? 'There is no home directory to keep them in.'
          : `A change is written to ${write}, and no other line of it changes.`}
      </p>
      <div className="settings">
        {settings.map((setting) => (
          // The file's text is part of the key, so that a row starts again from what
          // the file says after it changes.
          <SettingRow
            key={`${setting.key}:${setting.file_value ?? ''}`}
            setting={setting}
            onChanged={onChanged}
          />
        ))}
      </div>
    </section>
  )
}
