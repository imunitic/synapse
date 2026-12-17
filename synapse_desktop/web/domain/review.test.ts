import { describe, expect, it } from 'vitest'
import {
  composeComment,
  composeReview,
  isOfRepository,
  nameComments,
  placeOf,
  quoteOf,
  QUOTED,
  type NamedComment,
} from './review.ts'
import type { PatchLine } from './unified-diff.ts'

function line(kind: PatchLine['kind'], text: string, n: number): PatchLine {
  return {
    kind,
    text,
    oldNumber: kind === 'add' ? null : n,
    newNumber: kind === 'remove' ? null : n,
  }
}

function comment(over: Partial<NamedComment>): NamedComment {
  return {
    id: 'c1',
    path: 'src/foo.ts',
    commit: null,
    side: 'new',
    start: 42,
    end: 48,
    quote: [],
    more: 0,
    text: 'Fix this.',
    ...over,
  }
}

describe('quoteOf', () => {
  it('keeps each line with its sign', () => {
    expect(
      quoteOf([
        line('remove', 'return null', 4),
        line('add', 'return x', 4),
        line('context', '}', 5),
      ]),
    ).toEqual({ quote: ['-return null', '+return x', ' }'], more: 0 })
  })

  it('quotes at most twenty lines and says how many more there were', () => {
    const lines = Array.from({ length: QUOTED + 5 }, (_, i) => line('add', `l${i}`, i + 1))
    const { quote, more } = quoteOf(lines)
    expect(quote).toHaveLength(QUOTED)
    expect(quote[0]).toBe('+l0')
    expect(more).toBe(5)
  })
})

describe('placeOf', () => {
  it('is the path and the range, one line alone, and says when the lines were removed', () => {
    expect(placeOf(comment({}))).toBe('src/foo.ts:42-48')
    expect(placeOf(comment({ start: 12, end: 12 }))).toBe('src/foo.ts:12')
    expect(placeOf(comment({ side: 'old', start: 3, end: 5 }))).toBe('src/foo.ts:3-5 (removed)')
  })

  it('puts the repository in front of the path when it is named', () => {
    expect(placeOf(comment({ repository: 'api' }))).toBe('api/src/foo.ts:42-48')
    expect(placeOf(comment({}))).toBe('src/foo.ts:42-48')
  })
})

describe('composeReview', () => {
  it('numbers the comments, each with its place, its lines and its text, apart by a blank line', () => {
    const text = composeReview([
      comment({
        quote: ['-    return null', '+    return cached ?? null'],
        text: 'This swallows the error: return it instead.',
      }),
      comment({
        id: 'c2',
        path: 'docs/setup.md',
        commit: 'abc1234def5678',
        start: 12,
        end: 12,
        quote: ['+Run npm install first.'],
        text: 'Say which npm version.\nAnd where.',
      }),
    ])
    expect(text).toBe(
      [
        'Review of your changes. Please address each comment.',
        '',
        '1. src/foo.ts:42-48',
        '   > -    return null',
        '   > +    return cached ?? null',
        '   This swallows the error: return it instead.',
        '',
        '2. In commit abc1234, docs/setup.md:12',
        '   > +Run npm install first.',
        '   Say which npm version.',
        '   And where.',
      ].join('\n'),
    )
  })

  it('names the repository of a comment that has one, and not of one without', () => {
    const text = composeReview([
      comment({ repository: 'api', start: 1, end: 1 }),
      comment({ id: 'c2', repository: 'web', commit: 'abc1234def5678', start: 2, end: 2 }),
      comment({ id: 'c3', start: 3, end: 3 }),
    ])
    expect(text).toContain('1. api/src/foo.ts:1\n')
    expect(text).toContain('2. In commit abc1234, web/src/foo.ts:2\n')
    expect(text).toContain('3. src/foo.ts:3\n')
  })

  it('says how many lines past the quoted ones a comment is on', () => {
    expect(composeReview([comment({ quote: ['+a'], more: 7 })])).toContain(
      '   > +a\n   > ... and 7 more lines',
    )
  })
})

describe('composeComment', () => {
  it('is the place, the lines and the text, and asks for no change', () => {
    const text = composeComment(
      comment({
        quote: ['-    return null', '+    return cached ?? null'],
        text: ' Why this?\nAnd that? ',
      }),
    )
    expect(text).toBe(
      [
        'src/foo.ts:42-48',
        '   > -    return null',
        '   > +    return cached ?? null',
        '',
        'Why this?',
        'And that?',
      ].join('\n'),
    )
  })

  it('names the commit, the repository and the lines left out', () => {
    const text = composeComment(
      comment({
        repository: 'api',
        commit: 'abc1234def5678',
        start: 2,
        end: 2,
        quote: ['+a'],
        more: 7,
        text: 'Why?',
      }),
    )
    expect(text).toBe(
      'In commit abc1234, api/src/foo.ts:2\n   > +a\n   > ... and 7 more lines\n\nWhy?',
    )
  })
})

describe('isOfRepository', () => {
  it("takes a comment with no folder as one of the session's own folder", () => {
    expect(isOfRepository({}, '/a/api', '/a/api')).toBe(true)
    expect(isOfRepository({}, '/b/web', '/a/api')).toBe(false)
  })

  it('takes a comment with a folder as one of that repository, also when it is the own one', () => {
    expect(isOfRepository({ folder: '/b/web' }, '/b/web', '/a/api')).toBe(true)
    expect(isOfRepository({ folder: '/b/web' }, '/a/api', '/a/api')).toBe(false)
    expect(isOfRepository({ folder: '/b/web' }, '/b/web', '/b/web')).toBe(true)
  })
})

describe('nameComments', () => {
  const names = (folders: (string | undefined)[], shown: string[]) =>
    nameComments(
      folders.map((folder) => comment(folder === undefined ? {} : { folder })),
      shown,
    ).map((c) => c.repository)

  it('names none while the one folder shown is its own', () => {
    expect(names(['/a/api', undefined], ['/a/api'])).toEqual([undefined, undefined])
  })

  it('names each repository among those shown, and none for a comment with no folder', () => {
    expect(names(['/a/main', '/b/main', undefined], ['/a/main', '/b/main'])).toEqual([
      'a/main',
      'b/main',
      undefined,
    ])
  })

  it('names a repository that is no longer shown, even next to a single other', () => {
    expect(names(['/a/web'], ['/a/api'])).toEqual(['web'])
    expect(names(['/b/main'], ['/a/main'])).toEqual(['b/main'])
  })

  it('tells the repositories that are gone from each other', () => {
    expect(names(['/b/main', '/c/main'], ['/a/api'])).toEqual(['b/main', 'c/main'])
    // Those that are gone do not lengthen the name of one that is shown.
    expect(names(['/a/main', '/b/main'], ['/a/main', '/a/api'])).toEqual(['main', 'b/main'])
  })
})
