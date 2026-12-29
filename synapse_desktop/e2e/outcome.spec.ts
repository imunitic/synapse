// What an open outcome on the execution page shows of a step's report. A test rewrites the output
// a finished run recorded with the report it needs.

import { readFileSync, rmSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import type { Locator, Page } from '@playwright/test'
import { expect, test } from './fixtures.ts'
import { openSection, sidePanel, startRunWithoutTerminal, world, showingPage } from './helpers.ts'

// Runs Data_Run to its end, puts the report in place of the output of its one visit and opens the
// run's page again, after `change` has had the folder of the run's record. Answers the row of that
// visit, whose outcome is open.
async function openReport(
  page: Page,
  report: { summary: string; data?: Record<string, unknown> },
  change: (record: string) => void = () => {},
): Promise<Locator> {
  const id = await startRunWithoutTerminal(page, 'Data_Run')
  await expect(showingPage(page).getByText('completed', { exact: true }).first()).toBeVisible({
    timeout: 30_000,
  })
  const record = join(world().work, 'pipelines', id)
  writeFileSync(
    join(record, 'outputs', '1-Note-1.json'),
    JSON.stringify({ outcome: 'Done', data: {}, ...report }),
  )
  change(record)
  await page.goto('/')
  await openSection(page, 'Executions')
  await sidePanel(page).locator(`.list-row[data-execution="${id}"] .list-item`).click()
  await expect(page.getByRole('heading', { level: 1, name: id })).toBeVisible()
  // The graph and the definitions above the outcomes take their place before anything in them is
  // measured. The definitions show nothing while they load.
  await expect(page.getByText('Loading the graph…')).toHaveCount(0)
  await expect(page.getByRole('region', { name: 'Definitions it ran' })).toBeVisible()
  return page.getByLabel('Outcomes').locator('.trace > div').first()
}

test('the summary is shown as Markdown', async ({ page }) => {
  const row = await openReport(page, {
    summary: [
      '## What was done',
      '',
      'The first paragraph.',
      '',
      'The second names `a.txt`.',
      '',
      '- one item',
      '- another item',
      '',
      '| File | Lines |',
      '| ---- | ----- |',
      '| a.txt | 2 |',
    ].join('\n'),
  })
  await expect(row.getByRole('heading', { level: 2, name: 'What was done' })).toBeVisible()
  await expect(row.getByRole('paragraph')).toHaveText([
    'The first paragraph.',
    'The second names a.txt.',
  ])
  await expect(row.locator('code')).toHaveText('a.txt')
  await expect(row.getByRole('listitem')).toHaveText(['one item', 'another item'])
  const table = row.getByRole('table')
  await expect(table.getByRole('cell')).toHaveText(['a.txt', '2'])
  // The styles of a note's body apply, and the page has no note on it.
  await expect(table).toHaveCSS('border-collapse', 'collapse')
  await expect(table.getByRole('cell').first()).toHaveCSS('border-top-width', '1px')
  await expect(showingPage(page).locator('.note-body')).toHaveCount(0)
})

test('raw HTML in the summary creates no element', async ({ page }) => {
  const row = await openReport(page, {
    summary: 'Before <b>bold</b> after.\n\n<button>Press</button>\n\n<img src="x" alt="a picture">',
  })
  await expect(row).toContainText('Before')
  await expect(row.locator('b, img')).toHaveCount(0)
  await expect(row.getByRole('button', { name: 'Press' })).toHaveCount(0)
})

test('a web link of the summary opens a new page and leaves the app where it was', async ({
  page,
}) => {
  await page
    .context()
    .route('https://example.com/**', (route) =>
      route.fulfill({ contentType: 'text/html', body: '<title>Answered</title>' }),
    )
  const row = await openReport(page, { summary: 'Read [the page](https://example.com/page).' })
  const link = row.getByRole('link', { name: 'the page' })
  await expect(link).toHaveAttribute('rel', 'noreferrer noopener')
  const before = page.url()
  const opened = page.waitForEvent('popup')
  await link.click()
  const popup = await opened
  await expect(popup).toHaveURL('https://example.com/page')
  await expect(popup).toHaveTitle('Answered')
  expect(page.context().pages()).toEqual([page, popup])
  expect(page.url()).toBe(before)
  await expect(link).toBeVisible()
  await popup.close()
})

test('a link of the summary that leads nowhere outside the app is plain text', async ({ page }) => {
  const row = await openReport(page, {
    summary:
      'See [a file](docs/page.md), [a place](#top), [a note](wikilink:Talk), ' +
      '[an address](mailto:a@example.com), [a script](javascript:alert(1)) and [[Talk]].',
  })
  await expect(row.getByRole('paragraph')).toHaveText(
    'See a file, a place, a note, an address, a script and [[Talk]].',
  )
  await expect(row.locator('a')).toHaveCount(0)
})

// The data block of an open outcome.
function dataOf(row: Locator): Locator {
  return row.getByRole('group', { name: 'Data', exact: true })
}

// The first name of the data written so, and the value that goes with it.
function named(data: Locator, name: string): { term: Locator; value: Locator } {
  const term = data
    .getByRole('term')
    .filter({ hasText: new RegExp(`^${name}$`) })
    .first()
  return { term, value: term.locator('xpath=following-sibling::dd') }
}

async function boxOf(locator: Locator) {
  const box = await locator.boundingBox()
  if (box === null) throw new Error('the element is not shown')
  return box
}

test('a text of the data is shown as Markdown, and other single values as written', async ({
  page,
}) => {
  const row = await openReport(page, {
    summary: 'done',
    data: {
      notes: 'First line.\n\n- one item\n- another item with `a.txt`',
      count: 42,
      passed: true,
      skipped: false,
      owner: null,
    },
  })
  const data = dataOf(row)
  await expect(data.getByRole('paragraph')).toHaveText(['First line.'])
  await expect(data.getByRole('listitem')).toHaveText(['one item', 'another item with a.txt'])
  await expect(data.locator('code')).toHaveText('a.txt')
  await expect(data.getByRole('definition')).toHaveText([
    /First line\./,
    '42',
    'true',
    'false',
    'null',
  ])
})

test('lists are numbered with space between their items, and nest by the same rules', async ({
  page,
}) => {
  const row = await openReport(page, {
    summary: 'done',
    data: {
      files: ['a.txt', 'b.txt'],
      findings: [
        { file: 'c.txt', lines: [3, 7], by: { name: 'A', remark: 'See **this**.' } },
        { file: 'd.txt', lines: [], by: {} },
      ],
      grid: [
        ['x', 'y'],
        ['z', false],
      ],
      text: 'Steps:\n\n1. first step\n2. second step',
    },
  })
  const data = dataOf(row)
  await expect(data.getByRole('term')).toHaveText([
    'files',
    'findings',
    'file',
    'lines',
    'by',
    'name',
    'remark',
    'file',
    'lines',
    'by',
    'grid',
    'text',
  ])
  await expect(named(data, 'remark').value.locator('strong')).toHaveText('this')
  await expect(named(data, 'findings').value.locator('> ol > li')).toHaveCount(2)
  const grid = named(data, 'grid').value
  await expect(grid.locator('> ol > li')).toHaveCount(2)
  await expect(grid.locator('> ol > li > ol > li')).toHaveText(['x', 'y', 'z', 'false'])

  for (const name of ['files', 'findings', 'lines', 'grid']) {
    const list = named(data, name).value.locator('> ol')
    await expect(list).toHaveCSS('list-style-type', 'decimal')
    // The Markdown styles of a text do not reach the lists of the data.
    await expect(list).toHaveCSS('margin-top', '0px')
    const first = await boxOf(list.locator('> li').nth(0))
    const second = await boxOf(list.locator('> li').nth(1))
    expect(second.y - (first.y + first.height)).toBeGreaterThanOrEqual(6)
  }
  // A list inside a text is a list of Markdown.
  await expect(named(data, 'text').value.locator('.markdown > ol')).not.toHaveCSS(
    'margin-top',
    '0px',
  )
})

test('a single value stands beside its name, and a list or an object below it', async ({
  page,
}) => {
  const row = await openReport(page, {
    summary: 'done',
    data: {
      title: 'A text.',
      count: 3,
      files: ['a.txt'],
      owner: { name: 'A' },
      none: [],
      blank: {},
    },
  })
  const data = dataOf(row)
  for (const name of ['title', 'count', 'name']) {
    const { term, value } = named(data, name)
    const left = await boxOf(term)
    const right = await boxOf(value)
    expect(right.x).toBeGreaterThanOrEqual(left.x + left.width)
    expect(right.y).toBeLessThan(left.y + left.height)
    expect(right.y + right.height).toBeGreaterThan(left.y)
  }
  for (const name of ['files', 'owner']) {
    const { term, value } = named(data, name)
    const above = await boxOf(term)
    const below = await boxOf(value.locator('> *'))
    expect(below.y).toBeGreaterThanOrEqual(above.y + above.height)
    expect(below.x).toBeGreaterThan(above.x)
  }
  for (const name of ['none', 'blank']) {
    await expect(named(data, name).value).toBeEmpty()
  }
})

test('a field named problems is shown like any other field', async ({ page }) => {
  const row = await openReport(page, {
    summary: 'done',
    data: { problems: ['a text item', { severity: 'high', note: 'other keys' }] },
  })
  const data = dataOf(row)
  await expect(data.getByRole('term')).toHaveText(['problems', 'severity', 'note'])
  const items = named(data, 'problems').value.locator('> ol > li')
  await expect(items).toHaveCount(2)
  await expect(items.nth(0)).toHaveText('a text item')
  await expect(named(data, 'severity').value).toHaveText('high')
  await expect(named(data, 'note').value).toHaveText('other keys')
  await expect(row.getByLabel('Problems')).toHaveCount(0)
})

test('the rows of the data are in the order of the record', async ({ page }) => {
  const row = await openReport(page, {
    summary: 'done',
    data: { zeta: 1, alpha: { yak: 2, bee: 3 }, mid: 'x' },
  })
  await expect(dataOf(row).getByRole('term')).toHaveText(['zeta', 'alpha', 'yak', 'bee', 'mid'])
})

test('empty data shows no data block', async ({ page }) => {
  const row = await openReport(page, { summary: 'nothing to add', data: {} })
  await expect(row.getByRole('button', { name: 'Copy JSON' })).toBeVisible()
  await expect(row.getByRole('paragraph')).toHaveText('nothing to add')
  await expect(dataOf(row)).toHaveCount(0)
})

test('the summary, the data and the folded JSON follow each other from the top', async ({
  page,
}) => {
  const row = await openReport(page, { summary: 'A report.', data: { count: 1 } })
  const toggle = row.getByRole('button', { name: 'JSON', exact: true })
  await expect(toggle).toHaveAttribute('aria-expanded', 'false')
  await expect(row.locator('.json-row')).toHaveCount(0)
  const summary = await boxOf(row.getByText('A report.'))
  const data = await boxOf(dataOf(row))
  const json = await boxOf(toggle)
  expect(data.y).toBeGreaterThanOrEqual(summary.y + summary.height)
  expect(json.y).toBeGreaterThanOrEqual(data.y + data.height)
})

test('the JSON toggle opens and folds the tree, and the whole data is copied either way', async ({
  page,
  context,
}) => {
  await context.grantPermissions(['clipboard-read', 'clipboard-write'])
  const data = { files: ['a.txt'], owner: { by: { name: 'A' } } }
  const row = await openReport(page, { summary: 'done', data })
  const toggle = row.getByRole('button', { name: 'JSON', exact: true })
  const tree = row.locator('.json-tree')
  const copied = async () => {
    await page.evaluate(() => navigator.clipboard.writeText(''))
    await row.getByRole('button', { name: 'Copy JSON' }).click()
    await expect
      .poll(() => page.evaluate(() => navigator.clipboard.readText()))
      .toBe(JSON.stringify(data, null, 2))
  }
  await expect(toggle).toHaveAttribute('aria-expanded', 'false')
  await copied()
  await expect(tree.locator('.json-row')).toHaveCount(0)

  await toggle.click()
  await expect(toggle).toHaveAttribute('aria-expanded', 'true')
  await expect(tree).toContainText('"a.txt"')
  // The root and its children are open, deeper nodes folded.
  await expect(tree.getByRole('button', { name: 'by: { 1 }' })).toHaveAttribute(
    'aria-expanded',
    'false',
  )
  await expect(tree).not.toContainText('name:')
  await copied()

  await toggle.click()
  await expect(toggle).toHaveAttribute('aria-expanded', 'false')
  await expect(tree.locator('.json-row')).toHaveCount(0)
})

// Adds a field to those the one step of the recorded description declares for its data.
function declare(record: string, field: Record<string, unknown>): void {
  const path = join(record, 'description.json')
  const description = JSON.parse(readFileSync(path, 'utf8')) as {
    steps: { data: { fields: unknown[] } }[]
  }
  description.steps[0]!.data.fields.push(field)
  writeFileSync(path, JSON.stringify(description))
}

// A field as a description declares it.
function declared(name: string, description: string, itemFields?: unknown[]) {
  const shape =
    itemFields === undefined ? { type: 'string' } : { type: 'list', items: { fields: itemFields } }
  return { name, required: false, description, ...shape }
}

test('a declared name has its description as its tooltip, and no other name has one', async ({
  page,
}) => {
  const findings = declared('findings', 'What was found.', [
    declared('file', 'Where it is.'),
    declared('remark', ''),
    declared('lines', 'The lines.', [declared('from', 'The first line.')]),
  ])
  const row = await openReport(
    page,
    {
      summary: 'done',
      data: {
        task_note: 'tasks/a.md',
        extra: { task_note: 'not declared here' },
        findings: [
          { file: 'c.txt', remark: 'old', lines: [{ from: 1 }], by: { file: 'x' } },
          { file: 'd.txt', task_note: 'not a field of an item' },
        ],
      },
    },
    (record) => declare(record, findings),
  )
  const terms = dataOf(row).getByRole('term')
  await expect
    .poll(() =>
      terms.evaluateAll((all) => all.map((t) => [t.textContent, t.getAttribute('title')])),
    )
    .toEqual([
      ['task_note', 'The path of the task note to work on.'],
      ['extra', null],
      ['task_note', null],
      ['findings', 'What was found.'],
      ['file', 'Where it is.'],
      ['remark', null],
      ['lines', 'The lines.'],
      ['from', 'The first line.'],
      ['by', null],
      ['file', null],
      ['file', 'Where it is.'],
      ['task_note', null],
    ])
})

test('a run with no recorded description shows summary and data the same way', async ({ page }) => {
  const row = await openReport(
    page,
    { summary: 'A **short** report.', data: { files: ['a.txt'], count: 1 } },
    (record) => rmSync(join(record, 'description.json')),
  )
  await expect(page.getByText('Drawn on the pipeline as it is now')).toBeVisible()
  await expect(row.locator('strong')).toHaveText('short')
  const data = dataOf(row)
  await expect(data.getByRole('term')).toHaveText(['files', 'count'])
  await expect(named(data, 'files').value.locator('> ol > li')).toHaveText(['a.txt'])
  await expect(named(data, 'count').value).toHaveText('1')
})
