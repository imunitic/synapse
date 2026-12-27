// A picture shown over the whole window: fitted to it and never enlarged, or at its full size with
// scrolling. Given several pictures, such as the two versions of a changed image, it switches
// between them in the same place.

import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useRef,
  useState,
  type ImgHTMLAttributes,
  type ReactNode,
  type SyntheticEvent,
} from 'react'
import { WindowDialog } from './WindowDialog.tsx'

// A picture the viewer can show.
export interface ViewedPicture {
  // What tells it from the others, on its switch button.
  label: string
  src: string
  alt: string
}

// What makes an image open a viewer, by a click or the Enter key. An image that is a link is left
// to the link.
export function viewable(open: () => void): ImgHTMLAttributes<HTMLImageElement> & {
  ref: (image: HTMLImageElement | null) => void
} {
  const act = (event: SyntheticEvent<HTMLImageElement>) => {
    if (event.currentTarget.closest('a') !== null) return
    event.preventDefault()
    open()
  }
  return {
    ref: (image) => {
      if (image !== null && image.closest('a') === null) image.tabIndex = 0
    },
    className: 'viewable',
    onClick: act,
    onKeyDown: (event) => {
      if (event.key === 'Enter') act(event)
    },
  }
}

// One picture at a time over the whole window, out of those given.
export function ImageViewer({
  pictures,
  shown,
  onShow,
  onClose,
}: {
  pictures: readonly ViewedPicture[]
  // Which of them is shown.
  shown: number
  onShow: (index: number) => void
  onClose: () => void
}) {
  const image = useRef<HTMLImageElement>(null)
  const [full, setFull] = useState(false)
  // Whether the fitted picture is smaller than it really is.
  const [scaled, setScaled] = useState(false)
  const picture = pictures[shown]

  const measure = useCallback(() => {
    const element = image.current
    if (element === null || full) return
    setScaled(
      element.naturalWidth > element.clientWidth || element.naturalHeight > element.clientHeight,
    )
  }, [full])

  useEffect(() => {
    measure()
    window.addEventListener('resize', measure)
    return () => window.removeEventListener('resize', measure)
  }, [measure, picture?.src])

  if (picture === undefined) return null
  const resizable = full || scaled
  const several = pictures.length > 1
  return (
    <WindowDialog
      label={picture.alt === '' ? 'Image' : picture.alt}
      name={<span className="mono small">{picture.alt}</span>}
      actions={
        <>
          {several &&
            pictures.map((one, index) => (
              <button
                key={one.label}
                className="secondary small"
                aria-pressed={index === shown}
                onClick={() => onShow(index)}
              >
                {one.label}
              </button>
            ))}
          {resizable && (
            <button className="secondary small" onClick={() => setFull(!full)}>
              {full ? 'Fit' : 'Full size'}
            </button>
          )}
        </>
      }
      onKeyDown={(event) => {
        if (!several || (event.key !== 'ArrowLeft' && event.key !== 'ArrowRight')) return
        event.preventDefault()
        const step = event.key === 'ArrowLeft' ? -1 : 1
        onShow((shown + step + pictures.length) % pictures.length)
      }}
      onClose={onClose}
    >
      {(close) => (
        <div
          className="image-viewer-stage"
          data-full={full}
          onClick={(event) => {
            if (event.target === event.currentTarget) close()
          }}
        >
          <img
            ref={image}
            src={picture.src}
            alt={picture.alt}
            data-resizable={resizable}
            onLoad={measure}
            onClick={() => {
              if (resizable) setFull(!full)
            }}
          />
        </div>
      )}
    </WindowDialog>
  )
}

const ShowPicture = createContext<(picture: ViewedPicture) => void>(() => undefined)

// Opens a picture in the viewer of the nearest `PictureViewing`; does nothing without one.
export const useShowPicture = () => useContext(ShowPicture)

// Gives what is inside it a viewer for one picture at a time. The viewer's state is here, so that
// opening it renders nothing inside again.
export function PictureViewing({ children }: { children: ReactNode }) {
  const [picture, setPicture] = useState<ViewedPicture | null>(null)
  return (
    <ShowPicture value={setPicture}>
      {children}
      {picture !== null && (
        <ImageViewer
          pictures={[picture]}
          shown={0}
          onShow={() => undefined}
          onClose={() => setPicture(null)}
        />
      )}
    </ShowPicture>
  )
}
