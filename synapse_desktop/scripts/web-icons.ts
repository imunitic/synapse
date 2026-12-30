// Pure image helpers that turn the desktop app's artwork into the web icons, with no image library:
// a PNG decoder for 8-bit RGBA non-interlaced images (the format of `src-tauri/icons/icon.png`), a
// PNG encoder, an area-averaging resize, compositing onto a solid background, and an ICO writer
// that embeds PNG entries. `make-web-icons.ts` runs them and writes the files to `public/`.
import { crc32, deflateSync, inflateSync } from 'node:zlib'

export interface Rgba {
  readonly width: number
  readonly height: number
  readonly data: Uint8Array
}

const SIGNATURE = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
const CHANNELS = 4

function paeth(a: number, b: number, c: number): number {
  const p = a + b - c
  const pa = Math.abs(p - a)
  const pb = Math.abs(p - b)
  const pc = Math.abs(p - c)
  if (pa <= pb && pa <= pc) return a
  return pb <= pc ? b : c
}

export function decodePng(bytes: Buffer): Rgba {
  if (bytes.length < SIGNATURE.length || !bytes.subarray(0, 8).equals(SIGNATURE)) {
    throw new Error('not a PNG file')
  }
  let offset = 8
  let header: Buffer | undefined
  const idat: Buffer[] = []
  while (offset + 12 <= bytes.length) {
    const length = bytes.readUInt32BE(offset)
    const type = bytes.toString('latin1', offset + 4, offset + 8)
    const body = bytes.subarray(offset + 8, offset + 8 + length)
    if (body.length !== length) throw new Error(`PNG chunk ${type} is truncated`)
    if (type === 'IHDR') header = body
    else if (type === 'IDAT') idat.push(body)
    offset += 12 + length
    if (type === 'IEND') break
  }
  if (header === undefined || header.length !== 13) throw new Error('PNG has no valid IHDR')
  const width = header.readUInt32BE(0)
  const height = header.readUInt32BE(4)
  const [bitDepth, colourType, compression, filter, interlace] = header.subarray(8, 13)
  if (bitDepth !== 8 || colourType !== 6) {
    throw new Error(`PNG must be 8-bit RGBA (got bit depth ${bitDepth}, colour type ${colourType})`)
  }
  if (compression !== 0 || filter !== 0)
    throw new Error('PNG uses an unknown compression or filter')
  if (interlace !== 0) throw new Error('interlaced PNGs are not supported')
  if (width === 0 || height === 0) throw new Error('PNG has no pixels')

  const raw = inflateSync(Buffer.concat(idat))
  const stride = width * CHANNELS
  if (raw.length !== height * (stride + 1)) throw new Error('PNG image data has the wrong length')
  const data = new Uint8Array(height * stride)
  for (let y = 0; y < height; y++) {
    const type = raw[y * (stride + 1)]
    const line = raw.subarray(y * (stride + 1) + 1, (y + 1) * (stride + 1))
    const row = y * stride
    const prior = row - stride
    for (let i = 0; i < stride; i++) {
      const left = i >= CHANNELS ? data[row + i - CHANNELS]! : 0
      const up = y > 0 ? data[prior + i]! : 0
      const upLeft = y > 0 && i >= CHANNELS ? data[prior + i - CHANNELS]! : 0
      let predictor: number
      switch (type) {
        case 0:
          predictor = 0
          break
        case 1:
          predictor = left
          break
        case 2:
          predictor = up
          break
        case 3:
          predictor = (left + up) >> 1
          break
        case 4:
          predictor = paeth(left, up, upLeft)
          break
        default:
          throw new Error(`PNG row ${y} has unknown filter type ${type}`)
      }
      data[row + i] = (line[i]! + predictor) & 0xff
    }
  }
  return { width, height, data }
}

function chunk(type: string, body: Buffer): Buffer {
  const head = Buffer.alloc(8)
  head.writeUInt32BE(body.length, 0)
  head.write(type, 4, 'latin1')
  const crc = Buffer.alloc(4)
  crc.writeUInt32BE(crc32(Buffer.concat([head.subarray(4), body])), 0)
  return Buffer.concat([head, body, crc])
}

export function encodePng(image: Rgba): Buffer {
  const { width, height, data } = image
  if (data.length !== width * height * CHANNELS) throw new Error('image data has the wrong length')
  const header = Buffer.alloc(13)
  header.writeUInt32BE(width, 0)
  header.writeUInt32BE(height, 4)
  header.set([8, 6, 0, 0, 0], 8)
  const stride = width * CHANNELS
  const raw = Buffer.alloc(height * (stride + 1))
  for (let y = 0; y < height; y++) {
    // Filter type 0 (none) on every row: simple and deterministic.
    raw.set(data.subarray(y * stride, (y + 1) * stride), y * (stride + 1) + 1)
  }
  return Buffer.concat([
    SIGNATURE,
    chunk('IHDR', header),
    chunk('IDAT', deflateSync(raw, { level: 9 })),
    chunk('IEND', Buffer.alloc(0)),
  ])
}

// Area averaging: each target pixel is the coverage-weighted mean of the source pixels under it.
// Colours are averaged premultiplied by alpha, so transparent pixels do not darken the edges.
export function resize(image: Rgba, width: number, height: number): Rgba {
  if (!Number.isInteger(width) || !Number.isInteger(height) || width < 1 || height < 1) {
    throw new Error(`invalid size ${width}x${height}`)
  }
  const { width: sw, height: sh, data: src } = image
  const out = new Uint8Array(width * height * CHANNELS)
  const sx = sw / width
  const sy = sh / height
  for (let ty = 0; ty < height; ty++) {
    const y0 = ty * sy
    const y1 = y0 + sy
    for (let tx = 0; tx < width; tx++) {
      const x0 = tx * sx
      const x1 = x0 + sx
      let r = 0
      let g = 0
      let b = 0
      let a = 0
      let area = 0
      for (let y = Math.floor(y0); y < Math.min(Math.ceil(y1), sh); y++) {
        const wy = Math.min(y + 1, y1) - Math.max(y, y0)
        for (let x = Math.floor(x0); x < Math.min(Math.ceil(x1), sw); x++) {
          const w = wy * (Math.min(x + 1, x1) - Math.max(x, x0))
          const i = (y * sw + x) * CHANNELS
          const alpha = src[i + 3]! * w
          r += src[i]! * alpha
          g += src[i + 1]! * alpha
          b += src[i + 2]! * alpha
          a += alpha
          area += w
        }
      }
      const o = (ty * width + tx) * CHANNELS
      if (a > 0) {
        out[o] = Math.round(r / a)
        out[o + 1] = Math.round(g / a)
        out[o + 2] = Math.round(b / a)
      }
      out[o + 3] = Math.round(a / area)
    }
  }
  return { width, height, data: out }
}

function parseHex(colour: string): [number, number, number] {
  const match = /^#([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})$/i.exec(colour)
  if (match === null) throw new Error(`background must be #rrggbb, got ${colour}`)
  return [parseInt(match[1]!, 16), parseInt(match[2]!, 16), parseInt(match[3]!, 16)]
}

// A size×size opaque image: the artwork scaled to fit `scale` of the canvas, centred, over a solid
// background. No pixel of the result is transparent.
export function onBackground(image: Rgba, size: number, scale: number, background: string): Rgba {
  if (!(scale > 0 && scale <= 1)) throw new Error(`scale must be in (0, 1], got ${scale}`)
  const [br, bg, bb] = parseHex(background)
  const fit = (size * scale) / Math.max(image.width, image.height)
  const art = resize(
    image,
    Math.max(1, Math.round(image.width * fit)),
    Math.max(1, Math.round(image.height * fit)),
  )
  const left = Math.floor((size - art.width) / 2)
  const top = Math.floor((size - art.height) / 2)
  const out = new Uint8Array(size * size * CHANNELS)
  for (let y = 0; y < size; y++) {
    for (let x = 0; x < size; x++) {
      const o = (y * size + x) * CHANNELS
      let r = br
      let g = bg
      let b = bb
      const ax = x - left
      const ay = y - top
      if (ax >= 0 && ay >= 0 && ax < art.width && ay < art.height) {
        const i = (ay * art.width + ax) * CHANNELS
        const alpha = art.data[i + 3]! / 255
        r = Math.round(art.data[i]! * alpha + br * (1 - alpha))
        g = Math.round(art.data[i + 1]! * alpha + bg * (1 - alpha))
        b = Math.round(art.data[i + 2]! * alpha + bb * (1 - alpha))
      }
      out[o] = r
      out[o + 1] = g
      out[o + 2] = b
      out[o + 3] = 255
    }
  }
  return { width: size, height: size, data: out }
}

// An ICO file whose entries are whole PNG files, in the order given.
export function encodeIco(pngs: readonly Buffer[]): Buffer {
  if (pngs.length === 0 || pngs.length > 0xffff) throw new Error('an ICO needs 1 to 65535 images')
  const header = Buffer.alloc(6)
  header.writeUInt16LE(0, 0)
  header.writeUInt16LE(1, 2)
  header.writeUInt16LE(pngs.length, 4)
  const entries = Buffer.alloc(16 * pngs.length)
  let offset = header.length + entries.length
  pngs.forEach((png, index) => {
    const { width, height } = decodePng(png)
    if (width > 256 || height > 256) throw new Error('ICO entries are at most 256 px')
    const e = index * 16
    entries.writeUInt8(width === 256 ? 0 : width, e)
    entries.writeUInt8(height === 256 ? 0 : height, e + 1)
    entries.writeUInt8(0, e + 2)
    entries.writeUInt8(0, e + 3)
    entries.writeUInt16LE(1, e + 4)
    entries.writeUInt16LE(32, e + 6)
    entries.writeUInt32LE(png.length, e + 8)
    entries.writeUInt32LE(offset, e + 12)
    offset += png.length
  })
  return Buffer.concat([header, entries, ...pngs])
}
