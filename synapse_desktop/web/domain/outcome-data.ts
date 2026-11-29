// How a value of a step's data is shown, which depends only on its kind of JSON value.

export type Shape =
  | { kind: 'text'; text: string }
  | { kind: 'plain'; text: string } // a number, a boolean or null
  | { kind: 'list'; items: unknown[] }
  | { kind: 'object'; rows: [string, unknown][] }

export function shapeOf(value: unknown): Shape {
  if (typeof value === 'string') return { kind: 'text', text: value }
  if (Array.isArray(value)) return { kind: 'list', items: value }
  if (typeof value === 'object' && value !== null)
    return { kind: 'object', rows: Object.entries(value) }
  return { kind: 'plain', text: String(value) }
}
