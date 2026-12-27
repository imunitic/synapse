// How a value of a step's data is shown, which depends only on its kind of JSON value.

// A value as it is to be shown: its kind, and what is shown of it.
export type Shape =
  | { kind: 'text'; text: string }
  | { kind: 'plain'; text: string } // a number, a boolean or null
  | { kind: 'list'; items: unknown[] }
  | { kind: 'object'; rows: [string, unknown][] }

// How a value of an outcome's data is shown.
export function shapeOf(value: unknown): Shape {
  if (typeof value === 'string') return { kind: 'text', text: value }
  if (Array.isArray(value)) return { kind: 'list', items: value }
  if (typeof value === 'object' && value !== null)
    return { kind: 'object', rows: Object.entries(value) }
  return { kind: 'plain', text: String(value) }
}
