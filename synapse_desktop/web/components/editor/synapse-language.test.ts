import { classHighlighter, highlightTree } from '@lezer/highlight'
import { describe, expect, it } from 'vitest'
import { synapseLanguage } from './synapse-language.ts'

// Each piece of the text with the class its colour comes from.
function coloured(text: string): [string, string][] {
  const found: [string, string][] = []
  highlightTree(synapseLanguage.parser.parse(text), classHighlighter, (from, to, classes) =>
    found.push([text.slice(from, to), classes]),
  )
  return found
}

describe('the .synapse colours', () => {
  it('colour the words that open a definition', () => {
    const found = coloured(
      'Schema Vault_Note [Version => 1] { }\nOverride Vault_Note [Version => 1] { }',
    )
    expect(found).toContainEqual(['Schema', 'tok-keyword'])
    expect(found).toContainEqual(['Override', 'tok-keyword'])
    expect(found).toContainEqual(['Version', 'tok-propertyName'])
  })

  it('colour the word that opens a part, first on its line', () => {
    const found = coloured(
      [
        'Schema S [Version => 1] {',
        '   Field   note_id [Type => Id];',
        '   Section Problem;',
        '   Section Status  [Type => Status];',
        '   Check   Filename_Is_Title [Rule => {}];',
        '   Lint    No_Hard_Wrap [Severity => Warn];',
        '}',
      ].join('\n'),
    )
    for (const word of ['Field', 'Section', 'Check', 'Lint']) {
      expect(found).toContainEqual([word, 'tok-keyword'])
    }
  })

  it('leave a part word plain where it names something', () => {
    const found = coloured('   Section Check;\n   Field f [Type => Status];')
    expect(found).toContainEqual(['Section', 'tok-keyword'])
    expect(found).not.toContainEqual(['Check', 'tok-keyword'])
    expect(found).not.toContainEqual(['Status', 'tok-keyword'])
  })

  it('colour the variables, operators and names of patterns', () => {
    const found = coloured(
      [
        '   Check Links_Listed [Fails_When => [ -- every link',
        '      [:note, blocks, :block],',
        '      [:block, -- a comment',
        '         section, :section],',
        '      [ne, :section, ["", "References"]],',
        '      [not, ["References", links, :link], [gt, :lines, 12]]],',
        '   Message => ":link is missing"];',
      ].join('\n'),
    )
    for (const variable of [':note', ':block', ':section', ':link', ':lines']) {
      expect(found).toContainEqual([variable, 'tok-variableName2'])
    }
    for (const name of ['blocks', 'section', 'links', 'Message']) {
      expect(found).toContainEqual([name, 'tok-propertyName'])
    }
    for (const operator of ['ne', 'not', 'gt']) {
      expect(found).toContainEqual([operator, 'tok-operator'])
    }
    expect(found).toContainEqual(['"References"', 'tok-string'])
    expect(found).toContainEqual(['12', 'tok-number'])
    expect(found).toContainEqual(['":link is missing"', 'tok-string'])
  })

  it('colour patterns after Where and When, and an operator only first in its list', () => {
    expect(coloured('Where => [[:note, folder, "tasks"]]')).toContainEqual([
      'folder',
      'tok-propertyName',
    ])
    const found = coloured('A -> B [When =>\n[[:result, matches, True], [eq, :x, [1, True, 2]]]];')
    expect(found).toContainEqual(['matches', 'tok-propertyName'])
    expect(found).toContainEqual(['eq', 'tok-operator'])
    expect(found).not.toContainEqual(['True', 'tok-propertyName'])
  })

  it('find no variable in JSON, nor after patterns that end', () => {
    const json = coloured('Rule => {"a":true, "b":[1,null,2]}, Where => {"a":true}, Fields => [:x]')
    expect(json.map(([, colour]) => colour)).not.toContain('tok-variableName2')
    expect(json).not.toContainEqual(['null', 'tok-propertyName'])
    for (const text of ['When => [[:result, outcome, "A"]], X => {"a":true}', 'When => [[;\n:x']) {
      expect(coloured(text)).not.toContainEqual([':true', 'tok-variableName2'])
      expect(coloured(text)).not.toContainEqual([':x', 'tok-variableName2'])
    }
  })
})
