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
})
