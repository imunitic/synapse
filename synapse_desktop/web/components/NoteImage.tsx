// An image a note links with a relative address into the vault, read through the transport and
// shown as a `data:` URL. A relative image address that climbs out of the vault is not fetched:
// only its alt text shows. Any other address is shown as before.

import { useEffect, useState, type ReactNode } from 'react'
import type { VaultImage } from '../../shared/transport.ts'
import { isImageAddress, resolveImagePath } from '../domain/vault-image.ts'
import { transport } from '../transport/index.ts'
import { useShowPicture, viewable } from './ImageViewer.tsx'

type Shown =
  | { status: 'loading' }
  | { status: 'ready'; image: VaultImage }
  | { status: 'failed'; reason: string }

// What each read came to once it settled, so an image shown again (the page renders its body
// afresh) is shown at once instead of loading again.
const settled = new WeakMap<Promise<VaultImage>, Shown>()

function failureReason(error: unknown): string {
  return (error as { code?: unknown }).code === 'too_large' ? 'image too large' : 'image not found'
}

export function NoteImage({
  notePath,
  address,
  alt,
  cache,
}: {
  notePath: string
  address: string
  alt: string
  cache: Map<string, Promise<VaultImage>>
}): ReactNode {
  const path = resolveImagePath(notePath, address)
  const [shown, setShown] = useState<Shown>(() => {
    const pending = path === null ? undefined : cache.get(path)
    return (pending && settled.get(pending)) ?? { status: 'loading' }
  })

  const show = useShowPicture()
  const picture = (src: string | undefined) => (
    <img
      {...(src === undefined ? {} : viewable(() => show({ label: alt, src, alt })))}
      src={src}
      alt={alt}
    />
  )

  useEffect(() => {
    if (path === null) return
    let current = true
    let pending = cache.get(path)
    if (pending === undefined) {
      pending = transport.readVaultImage(path)
      cache.set(path, pending)
    }
    const known = settled.get(pending)
    if (known !== undefined) {
      setShown(known)
    } else {
      const read = pending
      setShown({ status: 'loading' })
      read.then(
        (image) => {
          const next: Shown = { status: 'ready', image }
          settled.set(read, next)
          if (current) setShown(next)
        },
        (error: unknown) => {
          const next: Shown = { status: 'failed', reason: failureReason(error) }
          settled.set(read, next)
          if (current) setShown(next)
        },
      )
    }
    return () => {
      current = false
    }
  }, [path, cache])

  if (path === null) {
    const src = address === '' || isImageAddress(address) ? undefined : address
    return picture(src)
  }
  if (shown.status === 'loading') {
    return (
      <span className="note-image-loading muted small" role="status">
        Loading {alt === '' ? 'image' : alt}…
      </span>
    )
  }
  if (shown.status === 'failed') {
    return (
      <span>
        {alt} <span className="note-image-missing muted small">{shown.reason}</span>
      </span>
    )
  }
  return picture(`data:${shown.image.mime};base64,${shown.image.base64}`)
}
