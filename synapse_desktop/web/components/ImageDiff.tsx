// The pictures of a changed image: the versions of it side by side, each with its dimensions and
// file size. A picture is only ever shown through an `img` element with a `data:` address, so that
// nothing in an SVG runs. A version too large to show may be opened outside the app.

import { useCallback, useEffect, useState } from 'react'
import type { ChangedFileBytes } from '../../shared/changes.ts'
import {
  fileSizeText,
  offersOpen,
  type ChangeImageMime,
  type ImageFiles,
  type ImageVersion,
} from '../domain/change-image.ts'
import { ImageViewer, viewable, type ViewedPicture } from './ImageViewer.tsx'

const SIDE_NAMES = { old: 'Old', new: 'New' } as const

type Read =
  | { status: 'reading' }
  | { status: 'read'; bytes: ChangedFileBytes }
  | { status: 'failed'; error: string }

function Picture({
  source,
  alt,
  mime,
  onView,
}: {
  source: string
  alt: string
  mime: ChangeImageMime
  onView: () => void
}) {
  // What the element said of the address it was last given.
  const [loaded, setLoaded] = useState<{ source: string; size: string | null } | null>(null)
  const src = `data:${mime};base64,${source}`
  const mine = loaded?.source === src ? loaded : null
  return (
    <>
      <img
        {...viewable(onView)}
        className="image-diff-picture viewable"
        src={src}
        alt={alt}
        onLoad={(event) => {
          const { naturalWidth: width, naturalHeight: height } = event.currentTarget
          // An SVG need not have a size of its own.
          setLoaded({ source: src, size: width > 0 && height > 0 ? `${width} × ${height}` : '' })
        }}
        onError={() => setLoaded({ source: src, size: null })}
      />
      {mine?.size === null && <p className="muted small">This picture cannot be shown.</p>}
      {mine !== null && mine.size !== null && mine.size !== '' && (
        <p className="image-diff-dimensions muted small">{mine.size}</p>
      )}
    </>
  )
}

function OpenButton({ open }: { open: () => Promise<void> }) {
  const [error, setError] = useState<string | null>(null)
  return (
    <>
      <button
        className="secondary small image-diff-open"
        onClick={() => {
          setError(null)
          open().catch((failure: unknown) =>
            setError(failure instanceof Error ? failure.message : String(failure)),
          )
        }}
      >
        Open
      </button>
      {error !== null && (
        <span className="muted" role="alert">
          {' '}
          {error}
        </span>
      )}
    </>
  )
}

function Version({
  file,
  version,
  files,
  readOn,
  onPicture,
  onView,
}: {
  file: string
  version: ImageVersion
  files: ImageFiles
  readOn: unknown
  // The address of the picture this version shows, or null when it shows none.
  onPicture: (side: ImageVersion['side'], src: string | null) => void
  onView: (side: ImageVersion['side']) => void
}) {
  const { side, path, mime } = version
  const { read } = files
  const [shown, setShown] = useState<Read>({ status: 'reading' })

  // Read again whenever `readOn` changes; what is shown stays until the answer is there.
  useEffect(() => {
    let live = true
    read(side, path).then(
      (bytes) => {
        if (live) setShown({ status: 'read', bytes })
      },
      (error: unknown) => {
        if (live)
          setShown({
            status: 'failed',
            error: error instanceof Error ? error.message : String(error),
          })
      },
    )
    return () => {
      live = false
    }
  }, [read, readOn, side, path])

  const base64 = shown.status === 'read' ? shown.bytes.base64 : null
  useEffect(() => {
    onPicture(side, base64 === null ? null : `data:${mime};base64,${base64}`)
  }, [onPicture, side, mime, base64])

  const name = `${SIDE_NAMES[side]} version`
  return (
    <figure className="image-diff-version" aria-label={name}>
      <figcaption className="small">
        <strong>{SIDE_NAMES[side]}</strong>
        {shown.status === 'read' && (
          <span className="muted"> · {fileSizeText(shown.bytes.size)}</span>
        )}
        {shown.status === 'read' && offersOpen(version, shown.bytes) && (
          <OpenButton open={() => files.open(side, path)} />
        )}
      </figcaption>
      {shown.status === 'reading' && (
        <p className="muted small" role="status">
          Reading the picture…
        </p>
      )}
      {shown.status === 'failed' && (
        <p className="muted small" role="alert">
          The picture could not be read: {shown.error}
        </p>
      )}
      {shown.status === 'read' &&
        (shown.bytes.base64 === null ? (
          <p className="muted small">Too large to show.</p>
        ) : (
          <Picture
            source={shown.bytes.base64}
            alt={`${name} of ${file}`}
            mime={mime}
            onView={() => onView(side)}
          />
        ))}
    </figure>
  )
}

// The versions of a changed picture, each shown and able to be opened large.
export function ImageDiff({
  file,
  versions,
  files,
  readOn,
}: {
  // The changed file's path, which names the pictures.
  file: string
  versions: readonly ImageVersion[]
  files: ImageFiles
  // The versions are read again when this changes.
  readOn: unknown
}) {
  const [sources, setSources] = useState<Partial<Record<ImageVersion['side'], string>>>({})
  const [viewed, setViewed] = useState<ImageVersion['side'] | null>(null)
  const onPicture = useCallback((side: ImageVersion['side'], src: string | null) => {
    setSources((held) => ({ ...held, [side]: src ?? undefined }))
  }, [])
  const viewing = versions.flatMap(
    ({ side }): (ViewedPicture & { side: ImageVersion['side'] })[] => {
      const src = sources[side]
      if (src === undefined) return []
      return [{ side, label: SIDE_NAMES[side], src, alt: `${SIDE_NAMES[side]} version of ${file}` }]
    },
  )
  const at = viewing.findIndex((picture) => picture.side === viewed)

  return (
    <div className="image-diff">
      {versions.map((version) => (
        <Version
          key={`${version.side}\n${version.path}`}
          file={file}
          version={version}
          files={files}
          readOn={readOn}
          onPicture={onPicture}
          onView={setViewed}
        />
      ))}
      {at >= 0 && (
        <ImageViewer
          pictures={viewing}
          shown={at}
          onShow={(index) => setViewed(viewing[index]?.side ?? null)}
          onClose={() => setViewed(null)}
        />
      )}
    </div>
  )
}
