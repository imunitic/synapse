import { useEffect, useRef, useState } from 'react'
import type { FormEvent, KeyboardEvent } from 'react'
import { PathInput } from '../components/PathInput.tsx'
import { BackIcon, CheckIcon, CloseIcon, PlusIcon } from '../components/icons.tsx'

// What the folder bar shows and does. Each of the callbacks that take a typed path answers what is
// wrong with it, or null when it was done.
export interface FolderBarProps {
  // The folder the changes are of.
  folder: string
  // The folder the session or the run works in, whatever folder is shown, and which of the two it is.
  works: string
  worker: 'session' | 'run'
  // Where HEAD is in the folder shown, when that is known.
  head: string | null
  // Where HEAD is in each added repository, by its folder, when that is known.
  heads: Record<string, string>
  // Folders looked at before, offered while typing.
  known: string[]
  // The other repositories shown next to the folder, in the order they were added.
  added: string[]
  // The repository the Git and Code tabs show: the folder or one of those added.
  chosen: string
  // Moves to another folder.
  onChange: (typed: string) => Promise<string | null>
  onAdd: (typed: string) => Promise<string | null>
  // Changes an added repository to another one.
  onChangeAdded: (folder: string, typed: string) => Promise<string | null>
  onRemove: (folder: string) => void
  onChoose: (folder: string) => void
}

// What the tab below the bar shows of the repository chosen.
type Selecting = 'commits' | 'code'

// The box is right-to-left so that a long path loses its start, not its end; the path inside keeps
// its own left-to-right order, or the leading slash would be drawn at the end.
function FolderPath({ path }: { path: string }) {
  return (
    <span className="folder-path">
      <bdi dir="ltr">{path}</bdi>
    </span>
  )
}

// The row a path is being typed in: the folder's, an added repository's, or a new one below the
// last.
type Typing = { row: 'folder' } | { row: 'added'; folder: string } | { row: 'new' }

// The box a path is typed in, which takes the place of a row.
function FolderForm({
  adding,
  start,
  offered,
  onSubmit,
  onClose,
}: {
  adding: boolean
  start: string
  offered: string[]
  onSubmit: (typed: string) => Promise<string | null>
  onClose: () => void
}) {
  const [text, setText] = useState(start)
  const [error, setError] = useState<string | null>(null)
  // An answer that comes after the box is gone does not shut the one opened since.
  const here = useRef(false)
  useEffect(() => {
    here.current = true
    return () => {
      here.current = false
    }
  }, [])
  const confirm = adding ? 'Add this repository' : 'Look at this folder'

  const submit = (event: FormEvent) => {
    event.preventDefault()
    void onSubmit(text).then((problem) => {
      if (!here.current) return
      if (problem === null) onClose()
      else setError(problem)
    })
  }
  const keys = (event: KeyboardEvent) => {
    if (event.key === 'Escape') onClose()
  }

  return (
    <form className="folder-form" onSubmit={submit} onKeyDown={keys}>
      <PathInput
        className="folder-input"
        aria-label={adding ? 'Repository to add' : 'Folder to look at'}
        placeholder="Absolute path of a folder in a git repository"
        list="folder-bar-known"
        value={text}
        autoFocus
        onChange={setText}
        onFocus={(event) => event.target.select()}
      />
      {/* A click confirms what a key press may spend on shutting the list of folders. */}
      <button
        type="submit"
        className="secondary folder-confirm"
        aria-label={confirm}
        title={confirm}
      >
        <CheckIcon />
      </button>
      <datalist id="folder-bar-known">
        {offered.map((one) => (
          <option key={one} value={one} />
        ))}
      </datalist>
      {error !== null && (
        <p className="folder-error" role="alert">
          {error}
        </p>
      )}
    </form>
  )
}

// Chooses the repository of a row for the Git and Code tabs. The chosen one is told by aria-pressed and its
// highlight: the check mark is also what confirms a typed folder.
function SelectButton({
  folder,
  chosen,
  selecting,
  onChoose,
}: {
  folder: string
  chosen: string
  selecting: Selecting
  onChoose: (folder: string) => void
}) {
  return (
    <button
      className="icon-button folder-select"
      aria-pressed={folder === chosen}
      aria-label={`Show the ${selecting} of ${folder}`}
      title={`Show the ${selecting} of ${folder}`}
      onClick={() => onChoose(folder)}
    >
      <CheckIcon />
    </button>
  )
}

// The folder a terminal session's or a run's changes are of, and the other repositories shown next
// to it, a row each. Clicking a row's path changes it: work done in a worktree of its own is looked
// at by typing that folder's path, and a button goes back to the folder worked in. The + adds a
// repository, typed the same way. When selecting, each of several rows can be chosen as the one the
// tab below shows.
export function FolderBar({
  folder,
  works,
  worker,
  head,
  heads,
  known,
  added,
  chosen,
  selecting,
  onChange,
  onAdd,
  onChangeAdded,
  onRemove,
  onChoose,
}: FolderBarProps & { selecting: Selecting | null }) {
  const [typing, setTyping] = useState<Typing | null>(null)
  // Why the way back to the folder worked in did not go, and from which folder.
  const [backError, setBackError] = useState<{ from: string; text: string } | null>(null)
  const close = () => setTyping(null)
  const backLabel = `Back to the folder of the ${worker}`
  const goBack = () => {
    setBackError(null)
    void onChange(works).then((problem) => {
      if (problem !== null) setBackError({ from: folder, text: problem })
    })
  }
  const offered = known.filter((one) => one !== folder && !added.includes(one))
  const choosing = added.length > 0 ? selecting : null

  return (
    <div className="folder-bar">
      {typing?.row === 'folder' ? (
        <FolderForm
          adding={false}
          start={folder}
          offered={offered}
          onSubmit={onChange}
          onClose={close}
        />
      ) : (
        <>
          <button
            className="folder-current"
            title={`${folder}: click to look at another folder`}
            aria-label={`Folder: ${folder}. Change it`}
            onClick={() => setTyping({ row: 'folder' })}
          >
            <FolderPath path={folder} />
            {head !== null && (
              <span className="folder-head" title={head}>
                {head}
              </span>
            )}
          </button>
          {works !== folder && (
            <button
              className="icon-button"
              aria-label={backLabel}
              title={`${backLabel}: ${works}`}
              onClick={goBack}
            >
              <BackIcon />
            </button>
          )}
          {choosing !== null && (
            <SelectButton
              folder={folder}
              chosen={chosen}
              selecting={choosing}
              onChoose={onChoose}
            />
          )}
          <button
            className="icon-button"
            aria-label="Add a repository"
            title="Add a repository"
            onClick={() => setTyping({ row: 'new' })}
          >
            <PlusIcon />
          </button>
          {backError?.from === folder && works !== folder && (
            <p className="folder-error" role="alert">
              {backError.text}
            </p>
          )}
        </>
      )}
      {(added.length > 0 || typing?.row === 'new') && (
        <ul className="folder-added" aria-label="Repositories added">
          {added.map((one) => (
            <li key={one} className="folder-row">
              {typing?.row === 'added' && typing.folder === one ? (
                <FolderForm
                  adding={false}
                  start={one}
                  offered={offered}
                  onSubmit={(typed) => onChangeAdded(one, typed)}
                  onClose={close}
                />
              ) : (
                <>
                  <button
                    className="folder-current"
                    title={`${one}: click to look at another folder`}
                    aria-label={`Added folder: ${one}. Change it`}
                    onClick={() => setTyping({ row: 'added', folder: one })}
                  >
                    <FolderPath path={one} />
                    {heads[one] !== undefined && (
                      <span className="folder-head" title={heads[one]}>
                        {heads[one]}
                      </span>
                    )}
                  </button>
                  {choosing !== null && (
                    <SelectButton
                      folder={one}
                      chosen={chosen}
                      selecting={choosing}
                      onChoose={onChoose}
                    />
                  )}
                  <button
                    className="icon-button"
                    aria-label={`Remove ${one}`}
                    title={`Remove ${one}`}
                    onClick={() => onRemove(one)}
                  >
                    <CloseIcon />
                  </button>
                </>
              )}
            </li>
          ))}
          {typing?.row === 'new' && (
            <li className="folder-row">
              <FolderForm adding start="" offered={offered} onSubmit={onAdd} onClose={close} />
            </li>
          )}
        </ul>
      )}
    </div>
  )
}
