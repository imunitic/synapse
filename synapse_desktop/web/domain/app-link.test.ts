import { describe, expect, it } from 'vitest'
import { readAppLink } from './app-link.ts'

function problemOf(link: string): string {
  const read = readAppLink(link)
  if (read.ok) throw new Error(`${link} was read`)
  return read.problem
}

describe('readAppLink', () => {
  it('reads a link to a note by its id', () => {
    expect(readAppLink('synapse://note/synapse-151')).toEqual({
      ok: true,
      target: { kind: 'note', note: 'synapse-151' },
    })
  })

  it('reads the path of a note with raw and with encoded slashes and spaces', () => {
    const read = { ok: true, target: { kind: 'note', note: 'designs/a b/100% + c.md' } }
    expect(readAppLink('synapse://note/designs/a b/100%25 + c.md')).toEqual(read)
    expect(readAppLink('synapse://note/designs%2Fa%20b%2F100%25%20%2B%20c.md')).toEqual(read)
  })

  it('reads a link to an execution', () => {
    expect(readAppLink('synapse://execution/exec-ace62f72')).toEqual({
      ok: true,
      target: { kind: 'execution', id: 'exec-ace62f72' },
    })
  })

  it('reads a link to a pipeline', () => {
    expect(readAppLink('synapse://pipeline/Develop_Feature')).toEqual({
      ok: true,
      target: { kind: 'pipeline', name: 'Develop_Feature' },
    })
  })

  it('takes the scheme in any case and drops one trailing slash', () => {
    const read = { ok: true, target: { kind: 'pipeline', name: 'Develop_Feature' } }
    expect(readAppLink('SYNAPSE://pipeline/Develop_Feature/')).toEqual(read)
    expect(readAppLink('synapse://pipeline/Develop_Feature//').ok).toBe(false)
    // Only a slash of the link itself, not one that belongs to the value.
    expect(readAppLink('synapse://note/a%2F')).toEqual({
      ok: true,
      target: { kind: 'note', note: 'a/' },
    })
  })

  it('refuses text that is not such a link', () => {
    for (const text of ['', 'note/a', 'https://note/a', 'synapse:note/a', ' synapse://note/a']) {
      expect(problemOf(text)).toBe('it does not start with synapse://.')
    }
  })

  it('refuses a link that is too long', () => {
    const start = 'synapse://note/'
    expect(readAppLink(start + 'a'.repeat(100_000 - start.length)).ok).toBe(true)
    expect(problemOf(start + 'a'.repeat(100_001 - start.length))).toBe(
      'it is longer than 100 000 characters.',
    )
  })

  it('refuses a kind it does not know', () => {
    for (const kind of ['later', 'Run', 'Note', '']) {
      expect(problemOf(`synapse://${kind}/x`)).toBe(
        `it asks for "${kind}", which the app does not know.`,
      )
    }
  })

  it('refuses a value that is empty', () => {
    for (const link of ['synapse://note', 'synapse://note/', 'synapse://note//']) {
      expect(problemOf(link)).toBe('it does not say which note to show.')
    }
  })

  it('refuses a value that does not decode', () => {
    for (const value of ['100%', '%zz', '%ff']) {
      expect(problemOf(`synapse://note/${value}`)).toBe('the note in it is not encoded correctly.')
    }
  })

  it('refuses a control character', () => {
    for (const value of ['a%00b', 'a%0Ab', 'a\nb', 'a%C2%85b']) {
      expect(problemOf(`synapse://note/${value}`)).toBe('the note in it has a control character.')
    }
  })

  it('refuses a parameter and a fragment, except the heading of a note', () => {
    for (const path of ['execution/exec-1', 'pipeline/A', 'view/V', 'report/R', 'schema/a/v1']) {
      for (const extra of ['?x=1', '#x', '?x=1\n#y']) {
        expect(problemOf(`synapse://${path}${extra}`)).toBe(
          'a link to this kind of page has nothing after a ? or a #.',
        )
      }
    }
    for (const extra of ['?x=1', '?x=1\n#y']) {
      expect(problemOf(`synapse://note/a${extra}`)).toBe(
        'a link to this kind of page has nothing after a ? or a #.',
      )
    }
  })

  it('refuses an id that no run can have', () => {
    for (const id of ['../x', 'a.b', 'a b', 'a'.repeat(65)]) {
      expect(problemOf(`synapse://execution/${encodeURIComponent(id)}`)).toBe(
        `"${id}" is not the id of a run.`,
      )
    }
    expect(readAppLink(`synapse://execution/${'a'.repeat(64)}`).ok).toBe(true)
  })

  it('refuses a name that no pipeline can have', () => {
    for (const name of ['1A', '_A', 'A-B', 'A/B', 'Á']) {
      expect(problemOf(`synapse://pipeline/${encodeURIComponent(name)}`)).toBe(
        `"${name}" is not the name of a pipeline.`,
      )
    }
  })
})

describe('readAppLink, a link for a run', () => {
  const START = 'synapse://run/Develop_Feature'

  function prefillOf(query: string): unknown {
    const read = readAppLink(START + query)
    if (!read.ok) throw new Error(read.problem)
    if (read.target.kind !== 'run') throw new Error(`a link to a ${read.target.kind}`)
    return read.target.prefill
  }

  it('reads a link with no parameters', () => {
    const read = { ok: true, target: { kind: 'run', pipeline: 'Develop_Feature', prefill: {} } }
    for (const end of ['', '/', '?']) expect(readAppLink(START + end)).toEqual(read)
  })

  it('reads all the parameters, in any order', () => {
    const input = { task_id: 'synapse-1', steps: [1, 2] }
    const given = [
      `folder=${encodeURIComponent('/Users/a b/repo')}`,
      `input=${encodeURIComponent(JSON.stringify(input))}`,
      'name=Fix%20login',
      'terminal=no',
    ]
    expect(readAppLink(`${START}?${given.join('&')}`)).toEqual({
      ok: true,
      target: {
        kind: 'run',
        pipeline: 'Develop_Feature',
        prefill: { input, name: 'Fix login', folder: '/Users/a b/repo', terminal: false },
      },
    })
  })

  it('reads a sentence with +, &, = and a line break', () => {
    const input = 'a + b & c = d\nthe next line'
    expect(prefillOf(`?input=${encodeURIComponent(JSON.stringify(input))}`)).toEqual({ input })
  })

  it('keeps a + and a second = that are not encoded', () => {
    expect(prefillOf('?input="a+b=c"&name=a+b=c')).toEqual({ input: 'a+b=c', name: 'a+b=c' })
  })

  it('takes an input of null as no input, and keeps other empty ones', () => {
    expect(prefillOf('?input=null')).not.toHaveProperty('input')
    for (const input of [false, 0, '', {}]) {
      expect(prefillOf(`?input=${encodeURIComponent(JSON.stringify(input))}`)).toEqual({ input })
    }
  })

  it('reads a folder of each system', () => {
    for (const folder of ['/', '/srv/a', '~/a', 'C:\\a', 'C:/a']) {
      expect(prefillOf(`?folder=${encodeURIComponent(folder)}`)).toEqual({ folder })
    }
  })

  it('reads whether the run is in a terminal, as yes or no only', () => {
    expect(prefillOf('?terminal=yes')).toEqual({ terminal: true })
    expect(prefillOf('?terminal=no')).toEqual({ terminal: false })
    for (const query of ['terminal', 'terminal=', 'terminal=No', 'terminal=false']) {
      expect(problemOf(`${START}?${query}`)).toBe('the terminal in it is neither yes nor no.')
    }
  })

  it('refuses a missing pipeline and a name that no pipeline can have', () => {
    expect(problemOf('synapse://run/?name=a')).toBe('it does not say which pipeline to run.')
    expect(problemOf('synapse://run/A-B')).toBe('"A-B" is not the name of a pipeline.')
    expect(problemOf('synapse://run/%zz')).toBe('the pipeline in it is not encoded correctly.')
  })

  it('refuses a parameter it does not know', () => {
    for (const key of ['harness', 'model', 'effort', 'Name', '']) {
      expect(problemOf(`${START}?name=a&${key}=x`)).toBe(
        `it gives "${key}", which a link to a run cannot set.`,
      )
    }
  })

  it('refuses a parameter given twice', () => {
    expect(problemOf(`${START}?name=a&name=a`)).toBe('it gives the name twice.')
    expect(problemOf(`${START}?input=null&input=1`)).toBe('it gives the input twice.')
  })

  it('refuses a parameter that does not decode', () => {
    for (const key of ['input', 'name', 'folder', 'terminal']) {
      expect(problemOf(`${START}?${key}=%zz`)).toBe(`the ${key} in it is not encoded correctly.`)
    }
  })

  it('refuses an input that is not JSON', () => {
    for (const query of ['input', 'input=', 'input=a%20sentence', 'input=%7B']) {
      expect(problemOf(`${START}?${query}`)).toBe('the input in it is not JSON.')
    }
  })

  it('refuses a name that is blank, too long or has a control character', () => {
    for (const query of ['name', 'name=', 'name=%20%20']) {
      expect(problemOf(`${START}?${query}`)).toBe('the name in it is blank.')
    }
    expect(prefillOf(`?name=${'a'.repeat(120)}`)).toEqual({ name: 'a'.repeat(120) })
    expect(problemOf(`${START}?name=${'a'.repeat(121)}`)).toBe(
      'the name in it is longer than 120 characters.',
    )
    expect(problemOf(`${START}?name=a%0Ab`)).toBe('the name in it has a control character.')
  })

  it('refuses a folder that is not a full path or has a control character', () => {
    for (const folder of ['', '.', 'a/b', '../a', 'C:a']) {
      expect(problemOf(`${START}?folder=${encodeURIComponent(folder)}`)).toBe(
        'the folder in it is not a full path.',
      )
    }
    expect(problemOf(`${START}?folder=/a%00b`)).toBe('the folder in it has a control character.')
  })

  it('refuses a folder on the network', () => {
    const network = ['//host/a', '\\\\host\\a', '/\\host/a', '\\/host/a']
    const behindHome = network.flatMap((folder) => [`~/${folder}`, `~\\${folder}`])
    for (const folder of [...network, ...behindHome]) {
      expect(problemOf(`${START}?folder=${encodeURIComponent(folder)}`)).toBe(
        'the folder in it is on the network.',
      )
    }
  })

  it('refuses a fragment', () => {
    for (const extra of ['#x', '?name=a#x']) {
      expect(problemOf(START + extra)).toBe('a link to a run has nothing after a #.')
    }
  })

  it('reads a link to a view, a report and a schema', () => {
    expect(readAppLink('synapse://view/Ready_Without_Task')).toEqual({
      ok: true,
      target: { kind: 'view', id: 'Ready_Without_Task' },
    })
    expect(readAppLink('synapse://report/Vault_Health')).toEqual({
      ok: true,
      target: { kind: 'report', id: 'Vault_Health' },
    })
    expect(readAppLink('synapse://schema/vault-task-note/v1')).toEqual({
      ok: true,
      target: { kind: 'schema', id: 'vault-task-note/v1' },
    })
    expect(problemOf('synapse://view/no such')).toBe('"no such" is not the name of a view.')
    expect(problemOf('synapse://schema/vault-task-note')).toBe(
      '"vault-task-note" is not the id of a schema.',
    )
  })

  it('reads the heading of a note after a #, and refuses one that is empty', () => {
    expect(readAppLink('synapse://note/synapse-176#Approach::Alternatives%20considered')).toEqual({
      ok: true,
      target: { kind: 'note', note: 'synapse-176', heading: 'Approach::Alternatives considered' },
    })
    expect(problemOf('synapse://note/synapse-176#')).toBe(
      'the heading in it is empty or has a control character.',
    )
    expect(problemOf('synapse://view/Vault_Health#Top')).toBe(
      'a link to this kind of page has nothing after a ? or a #.',
    )
  })
})
