import { deflateSync, crc32 } from 'node:zlib'
import { describe, expect, it } from 'vitest'
import { decodePng, encodeIco, encodePng, onBackground, resize, type Rgba } from './web-icons.ts'

function image(width: number, height: number, pixel: (x: number, y: number) => number[]): Rgba {
  const data = new Uint8Array(width * height * 4)
  for (let y = 0; y < height; y++) {
    for (let x = 0; x < width; x++) data.set(pixel(x, y), (y * width + x) * 4)
  }
  return { width, height, data }
}

const gradient = image(7, 5, (x, y) => [x * 30, y * 50, (x * y) % 256, (x + y) * 20])

function chunk(type: string, body: Buffer): Buffer {
  const head = Buffer.alloc(8)
  head.writeUInt32BE(body.length, 0)
  head.write(type, 4, 'latin1')
  const crc = Buffer.alloc(4)
  crc.writeUInt32BE(crc32(Buffer.concat([head.subarray(4), body])), 0)
  return Buffer.concat([head, body, crc])
}

function png(header: number[], raw: Buffer): Buffer {
  const ihdr = Buffer.alloc(13)
  ihdr.writeUInt32BE(2, 0)
  ihdr.writeUInt32BE(2, 4)
  ihdr.set(header, 8)
  return Buffer.concat([
    Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
    chunk('IHDR', ihdr),
    chunk('IDAT', deflateSync(raw)),
    chunk('IEND', Buffer.alloc(0)),
  ])
}

describe('web icons', () => {
  it('decodes what it encodes', () => {
    const decoded = decodePng(encodePng(gradient))
    expect(decoded.width).toBe(7)
    expect(decoded.height).toBe(5)
    expect(Array.from(decoded.data)).toEqual(Array.from(gradient.data))
  })

  it('decodes every filter type', () => {
    // A 2x2 image, one row per filter: Sub (1) then Paeth (4); then Up (2) and Average (3).
    const rows = (a: number, b: number) =>
      Buffer.from([a, 10, 20, 30, 40, 5, 5, 5, 5, b, 1, 2, 3, 4, 1, 1, 1, 1])
    const subPaeth = decodePng(png([8, 6, 0, 0, 0], rows(1, 4)))
    expect(Array.from(subPaeth.data)).toEqual([
      10, 20, 30, 40, 15, 25, 35, 45, 11, 22, 33, 44, 16, 26, 36, 46,
    ])
    const upAverage = decodePng(png([8, 6, 0, 0, 0], rows(2, 3)))
    expect(Array.from(upAverage.data.subarray(0, 8))).toEqual([10, 20, 30, 40, 5, 5, 5, 5])
    expect(Array.from(upAverage.data.subarray(8))).toEqual([6, 12, 18, 24, 6, 9, 12, 15])
  })

  it('resizes to the requested size and averages the area', () => {
    const resized = resize(gradient, 3, 2)
    expect([resized.width, resized.height, resized.data.length]).toEqual([3, 2, 24])
    const halves = image(4, 2, (x) => (x < 2 ? [0, 0, 0, 255] : [200, 100, 50, 255]))
    expect(Array.from(resize(halves, 2, 1).data)).toEqual([0, 0, 0, 255, 200, 100, 50, 255])
    expect(Array.from(resize(halves, 1, 1).data)).toEqual([100, 50, 25, 255])
  })

  it('composites onto an opaque background', () => {
    const composite = onBackground(gradient, 20, 0.8, '#1b1b1f')
    expect([composite.width, composite.height]).toEqual([20, 20])
    for (let i = 3; i < composite.data.length; i += 4) expect(composite.data[i]).toBe(255)
    expect(Array.from(composite.data.subarray(0, 4))).toEqual([0x1b, 0x1b, 0x1f, 255])
  })

  it('writes an ICO whose header lists every PNG with its size and offset', () => {
    const pngs = [16, 32, 48].map((size) => encodePng(resize(gradient, size, size)))
    const ico = encodeIco(pngs)
    expect([ico.readUInt16LE(0), ico.readUInt16LE(2), ico.readUInt16LE(4)]).toEqual([0, 1, 3])
    let offset = 6 + 3 * 16
    pngs.forEach((entry, index) => {
      const e = 6 + index * 16
      const size = [16, 32, 48][index]
      expect([ico[e], ico[e + 1]]).toEqual([size, size])
      expect(ico.readUInt32LE(e + 8)).toBe(entry.length)
      expect(ico.readUInt32LE(e + 12)).toBe(offset)
      expect(ico.subarray(offset, offset + entry.length).equals(entry)).toBe(true)
      offset += entry.length
    })
    expect(ico.length).toBe(offset)
  })

  it('refuses palette and interlaced PNGs', () => {
    expect(() => decodePng(png([8, 3, 0, 0, 0], Buffer.alloc(6)))).toThrow('8-bit RGBA')
    expect(() => decodePng(png([8, 6, 0, 0, 1], Buffer.alloc(18)))).toThrow('interlaced')
  })
})
