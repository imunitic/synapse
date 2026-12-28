import {
  PATTERN_EXAMPLES,
  PATTERN_NAMES,
  PATTERN_OPERATORS,
  PATTERN_RULES,
  type PatternKind,
} from '../domain/pattern-reference.ts'
import { RuleList, withCode } from './LanguageReference.tsx'

// How a rule is written as patterns: what `use` says of where they stand, each form with an example,
// the operators, and the names a rule of this kind can read.
export function PatternReference({ kind, use }: { kind: PatternKind; use: string }) {
  const names = PATTERN_NAMES.filter((row) => (row.of === 'result') === (kind === 'result'))
  return (
    <section aria-label="Patterns">
      <h3 className="card-title">Patterns</h3>
      <p className="small">{withCode(use)}</p>
      <RuleList rules={PATTERN_RULES[kind]} />
      {PATTERN_EXAMPLES[kind].map(({ says, rule }) => (
        <div key={says}>
          <p className="small">{withCode(says)}</p>
          <pre className="mono small dsl-shape">{rule}</pre>
        </div>
      ))}
      <table className="dsl-table" aria-label="Operators">
        <thead>
          <tr>
            <th scope="col">Operator</th>
            <th scope="col">Holds when</th>
          </tr>
        </thead>
        <tbody>
          {PATTERN_OPERATORS.map(({ name, meaning }) => (
            <tr key={name}>
              <th scope="row" className="mono">
                {name}
              </th>
              <td>{meaning}</td>
            </tr>
          ))}
        </tbody>
      </table>
      <table className="dsl-table" aria-label="Names">
        <thead>
          <tr>
            <th scope="col">Of</th>
            <th scope="col">Name</th>
            <th scope="col">Gives</th>
          </tr>
        </thead>
        <tbody>
          {names.map(({ of, name, gives }) => (
            <tr key={`${of} ${name}`}>
              <td>{of}</td>
              <th scope="row" className="mono">
                {name}
              </th>
              <td>{withCode(gives)}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </section>
  )
}
