import { expect, test, type Locator, type Page } from './fixtures.ts'
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import {
  launchCard,
  openLaunch,
  openSection,
  resetWorldSettings,
  sidePanel,
  world,
  showingPage,
} from './helpers.ts'

let vault = ''

const TARGET = [
  '---',
  'title: Target',
  'updated: 2026-01-01T00:00:00+00:00',
  '---',
  '# Target',
  '',
  'First line.',
  '',
  '## Evidence',
  '',
  'What was seen.',
  '',
  '### Detail',
  '',
  'A detail.',
  '',
  ...Array.from({ length: 60 }, (_, i) => `Filler line ${i + 1}.\n`),
  '## Fix',
  '',
  'What to do.',
  '',
].join('\n')

const NODE = '---\ntitle: Node\n---\n# Node\n\n## Purpose\n\nA node.\n'

test.beforeEach(() => {
  resetWorldSettings()
  vault = join(world().root, 'note-outline-vault')
  mkdirSync(join(vault, 'research'), { recursive: true })
  mkdirSync(join(vault, 'synapse', 'widget@main'), { recursive: true })
  writeFileSync(join(vault, 'Index.md'), '# Index\n')
  writeFileSync(join(vault, 'research', 'Target.md'), TARGET)
  writeFileSync(join(vault, 'synapse', 'widget@main', 'Node.md'), NODE)
  writeFileSync(world().conf, `${readFileSync(world().conf, 'utf8')}SYNAPSE_VAULT_DIR=${vault}\n`)
})

test.afterEach(() => {
  rmSync(vault, { recursive: true, force: true })
  resetWorldSettings()
})

const outline = (page: Page) => page.getByRole('complementary', { name: 'Outline' })
const headings = (page: Page) => outline(page).getByRole('navigation', { name: 'Headings' })
const bar = (page: Page) => page.getByRole('region', { name: 'Note review' })
const outlineToggle = (page: Page) =>
  page.getByRole('button', { name: /^Show or hide the outline/ })

async function openTarget(page: Page) {
  await page.goto('/')
  await openSection(page, 'Vault')
  const panel = sidePanel(page)
  await panel.getByRole('button', { name: 'research' }).click()
  await panel.getByRole('button', { name: 'Target' }).click()
  await expect(page.getByRole('heading', { level: 1, name: 'Target' })).toBeVisible()
  await outlineToggle(page).click()
  await expect(headings(page)).toBeVisible()
}

const selectionComment = (page: Page) => showingPage(page).locator('.note-selection-comment')

// Selects the whole text of an element, as dragging over it does.
const select = (target: Locator) =>
  target.evaluate((element) => window.getSelection()?.selectAllChildren(element))

// Writes a comment in the box that is open and saves it.
async function writeComment(page: Page, box: string, text: string) {
  const region = page.getByRole('region', { name: box })
  await region.getByLabel('Comment').fill(text)
  await region.getByRole('button', { name: 'Save' }).click()
  await expect(region).toHaveCount(0)
}

// Three comments: on Evidence from the outline, on Fix from its heading in the body, and on the
// title, which is the whole note.
async function commentThree(page: Page) {
  await headings(page).getByRole('button', { name: 'Comment on Evidence' }).click()
  await writeComment(page, 'Comment on Target::Evidence', 'Say where it was seen')
  await showingPage(page)
    .locator('.note-heading[data-section="Target::Fix"]')
    .getByRole('button', { name: 'Comment' })
    .click()
  await writeComment(page, 'Comment on Target::Fix', 'Name the owner')
  await headings(page).getByRole('button', { name: 'Comment on Target', exact: true }).click()
  await writeComment(page, 'Comment on Target', 'Shorten it')
  await expect(bar(page).getByRole('button', { name: '3 comments' })).toBeVisible()
}

test('the sidebar of a note is its outline, with the headings nested, and a heading scrolls the note to it', async ({
  page,
}) => {
  await openTarget(page)
  await expect(page.getByRole('complementary', { name: 'Changes' })).toHaveCount(0)
  const target = headings(page).locator(':scope > ul > li')
  await expect(target).toHaveCount(1)
  await expect(target.locator(':scope > .outline-row')).toContainText('Target')
  const sections = target.locator(':scope > ul > li')
  await expect(sections).toHaveCount(2)
  await expect(sections.nth(0).locator(':scope > .outline-row')).toContainText('Evidence')
  await expect(sections.nth(0).locator(':scope > ul > li')).toHaveText(/Detail/)
  await expect(sections.nth(1).locator(':scope > .outline-row')).toContainText('Fix')

  const fix = page.getByRole('heading', { level: 2, name: 'Fix' })
  await expect(fix).not.toBeInViewport()
  await headings(page).getByRole('button', { name: 'Fix', exact: true }).click()
  await expect(fix).toBeInViewport()
})

test('comments from the outline, a heading and the whole note gather in the review, which can be edited, kept over a reload and discarded', async ({
  page,
}) => {
  await openTarget(page)
  await commentThree(page)
  await expect(
    headings(page).locator('.outline-row', { hasText: 'Evidence' }).getByLabel('1 comment'),
  ).toBeVisible()
  await expect(outlineToggle(page)).toHaveAccessibleName('Show or hide the outline: 3 comments')

  await bar(page).getByRole('button', { name: '3 comments' }).click()
  const items = bar(page).locator('.review-item')
  await expect(items).toHaveCount(3)
  await expect(items.nth(0)).toContainText('Target::Evidence')
  await expect(items.nth(1)).toContainText('Target::Fix')
  await expect(items.nth(2)).toContainText('Target')

  await items.nth(0).getByRole('button', { name: 'Edit' }).click()
  await items.nth(0).getByLabel('Comment').fill('Say where and when it was seen')
  await items.nth(0).getByRole('button', { name: 'Save' }).click()
  await expect(items.nth(0)).toContainText('Say where and when it was seen')

  await items.nth(1).getByRole('button', { name: 'Remove' }).click()
  await expect(items).toHaveCount(2)
  await expect(bar(page).getByRole('button', { name: '2 comments' })).toBeVisible()

  // The review is kept over a reload of the app.
  await page.reload()
  await openTarget(page)
  await expect(bar(page).getByRole('button', { name: '2 comments' })).toBeVisible()
  await bar(page).getByRole('button', { name: '2 comments' }).click()
  await expect(bar(page)).toContainText('Say where and when it was seen')

  await bar(page).getByRole('button', { name: 'Discard' }).click()
  await expect(bar(page)).toHaveCount(0)
  await expect(headings(page).locator('.outline-count')).toHaveCount(0)
  expect(readFileSync(join(vault, 'research', 'Target.md'), 'utf8')).toBe(TARGET)
})

test('Send to agent changes the note in one run, shows what it did, and the review is gone', async ({
  page,
}) => {
  await openTarget(page)
  await commentThree(page)
  await bar(page).getByRole('button', { name: 'Send to agent' }).click()

  const result = page.getByRole('region', { name: 'What the change did' })
  await expect(result).toContainText('The note is changed')
  await expect(bar(page)).toHaveCount(0)
  const written = readFileSync(join(vault, 'research', 'Target.md'), 'utf8')
  expect(written).toContain('Stub edit:')
  expect(written).toContain('Section: Target::Evidence')
  expect(written).toMatch(/Section: Target\n/)
})

test('when the agent leaves the note unchanged the comments stay and the failure is shown', async ({
  page,
}) => {
  await openTarget(page)
  await headings(page).getByRole('button', { name: 'Comment on Fix' }).click()
  await writeComment(page, 'Comment on Target::Fix', 'NOCHANGE')
  await bar(page).getByRole('button', { name: 'Send to agent' }).click()

  await expect(bar(page).getByRole('alert')).toContainText('The note was not changed.')
  await expect(bar(page).getByRole('button', { name: '1 comment' })).toBeVisible()
  expect(readFileSync(join(vault, 'research', 'Target.md'), 'utf8')).toBe(TARGET)
})

test('a review sent from the sidebar shows the working line and Stop in the sidebar, and Stop keeps the comments', async ({
  page,
}) => {
  await openTarget(page)
  await headings(page).getByRole('button', { name: 'Comment on Fix' }).click()
  await writeComment(page, 'Comment on Target::Fix', 'SLOWCASE')
  await bar(page).getByRole('button', { name: 'Send to agent' }).click()

  await expect(bar(page).getByRole('status')).toContainText('is changing the note')
  await bar(page).getByRole('button', { name: 'Stop' }).click()

  await expect(bar(page).getByRole('alert')).toContainText('The run was stopped')
  await expect(bar(page).getByRole('button', { name: '1 comment' })).toBeVisible()
  expect(readFileSync(join(vault, 'research', 'Target.md'), 'utf8')).toBe(TARGET)
})

test('two sibling headings with the same title are both listed but offer no comment', async ({
  page,
}) => {
  writeFileSync(join(vault, 'research', 'Target.md'), `${TARGET}## Fix\n\nA second fix.\n`)
  await openTarget(page)
  const fixes = headings(page).locator('.outline-row', { hasText: 'Fix' })
  await expect(fixes).toHaveCount(2)
  await expect(headings(page).getByRole('button', { name: 'Comment on Fix' })).toHaveCount(0)
  await expect(headings(page).getByRole('button', { name: 'Comment on Evidence' })).toBeVisible()
  const bodyFixes = showingPage(page).locator('.note-heading[data-section="Target::Fix"]')
  await expect(bodyFixes).toHaveCount(2)
  await expect(bodyFixes.getByRole('button', { name: 'Comment' })).toHaveCount(0)
})

test('a heading with inline markdown can be commented on from the outline and from the body, and the stripped H1 from the outline', async ({
  page,
}) => {
  writeFileSync(
    join(vault, 'research', 'Target.md'),
    `${TARGET}## Use \`vault-doc-map\` and *care*\n\nCode in a heading.\n`,
  )
  await openTarget(page)
  const section = 'Target::Use `vault-doc-map` and *care*'
  const row = headings(page).locator('.outline-row', { hasText: 'Use vault-doc-map and care' })
  await expect(row).toBeVisible()

  // From the outline: the heading scrolls the note to it, and Comment opens the box under it.
  const body = showingPage(page)
    .locator('.note-heading')
    .filter({ hasText: 'Use vault-doc-map and care' })
  await expect(body).toHaveAttribute('data-section', section)
  await row.getByRole('button', { name: 'Use vault-doc-map and care', exact: true }).click()
  await expect(body).toBeInViewport()
  await row.getByRole('button', { name: 'Comment on Use vault-doc-map and care' }).click()
  await writeComment(page, `Comment on ${section}`, 'From the outline')

  // From the body heading.
  await body.getByRole('button', { name: 'Comment' }).click()
  await writeComment(page, `Comment on ${section}`, 'From the body')

  // The H1 the page strips has no body heading: its comment box opens at the top.
  await headings(page).getByRole('button', { name: 'Comment on Target' }).click()
  await writeComment(page, 'Comment on Target', 'On the title')

  await bar(page).getByRole('button', { name: '3 comments' }).click()
  const items = bar(page).locator('.review-item')
  await expect(items).toHaveCount(3)
  await expect(items.nth(0)).toContainText(section)
  await expect(items.nth(1)).toContainText(section)
  await expect(items.nth(2)).toContainText('Target')
  await expect(items.nth(2)).not.toContainText('no longer in the note')
})

test('a node of a code graph shows its outline but offers no comments', async ({ page }) => {
  await page.goto('/')
  await openSection(page, 'Vault')
  const panel = sidePanel(page)
  await panel.getByRole('button', { name: 'synapse' }).click()
  await panel.getByRole('button', { name: 'widget@main' }).click()
  await panel.getByRole('button', { name: 'Node' }).click()
  await expect(page.getByRole('heading', { level: 1, name: 'Node' })).toBeVisible()
  await outlineToggle(page).click()

  await expect(headings(page).getByRole('button', { name: 'Purpose', exact: true })).toBeVisible()
  await expect(outline(page).getByRole('button', { name: /^Comment/ })).toHaveCount(0)
  await expect(showingPage(page).locator('.note-heading-comment')).toHaveCount(0)
  await expect(bar(page)).toHaveCount(0)

  await select(showingPage(page).getByText('A node.'))
  await expect(selectionComment(page)).toHaveCount(0)
})

test('selected text of the body is commented on with its quote and section, which reach the agent', async ({
  page,
}) => {
  await openTarget(page)
  const body = showingPage(page).locator('.note-body')

  // A real gesture, under a heading.
  await body.getByText('What was seen.').click({ clickCount: 3 })
  await selectionComment(page).click()
  const box = page.getByRole('region', { name: 'Comment on the selected text' })
  await expect(box.locator('blockquote')).toHaveText('What was seen.')
  await expect(selectionComment(page)).toHaveCount(0)
  await box.getByLabel('Comment').fill('Say who saw it')
  await box.getByLabel('Comment').press('ControlOrMeta+Enter')
  await expect(box).toHaveCount(0)

  // Above the first heading the section is the title's.
  await select(body.getByText('First line.'))
  await selectionComment(page).click()
  await writeComment(page, 'Comment on the selected text', 'Say what of')

  // A heading's Comment button is no part of a quote.
  await select(body.locator('.note-heading[data-section="Target::Fix"]'))
  await selectionComment(page).click()
  await expect(box.locator('blockquote')).toHaveText('Fix')
  await box.getByLabel('Comment').press('Escape')
  await expect(box).toHaveCount(0)

  await bar(page).getByRole('button', { name: '2 comments' }).click()
  const items = bar(page).locator('.review-item')
  await expect(items.nth(0)).toContainText('Target::Evidence')
  await expect(items.nth(0).locator('blockquote')).toHaveText('What was seen.')
  await expect(items.nth(1).getByRole('button', { name: 'Target', exact: true })).toBeVisible()
  await expect(items.nth(1).locator('blockquote')).toHaveText('First line.')
  await expect(bar(page)).not.toContainText('no longer in the note')

  await bar(page).getByRole('button', { name: 'Send to agent' }).click()
  await expect(page.getByRole('region', { name: 'What the change did' })).toContainText(
    'The note is changed',
  )
  const written = readFileSync(join(vault, 'research', 'Target.md'), 'utf8')
  expect(written).toMatch(/Section: Target::Evidence\n +Quote:\n +What was seen\./)
  expect(written).toMatch(/Section: Target\n +Quote:\n +First line\./)
})

test('Send now sends only the selection comment, with the review’s run choice, and keeps the saved one', async ({
  page,
}) => {
  const log = join(world().root, 'stub-args.log')
  rmSync(log, { force: true })
  await openTarget(page)
  await headings(page).getByRole('button', { name: 'Comment on Fix' }).click()
  await writeComment(page, 'Comment on Target::Fix', 'Name the owner')
  await bar(page).getByRole('button', { name: '1 comment' }).click()
  await bar(page).getByRole('combobox', { name: 'Model for this run' }).click()
  await page.getByRole('listbox').getByRole('option').filter({ hasText: 'opus' }).first().click()

  await select(showingPage(page).getByText('What was seen.'))
  await selectionComment(page).click()
  const box = page.getByRole('region', { name: 'Comment on the selected text' })
  await box.getByLabel('Comment').fill('Say who saw it')
  await box.getByRole('button', { name: 'Send now' }).click()
  await expect(box).toHaveCount(0)

  await expect(page.getByRole('region', { name: 'What the change did' })).toContainText(
    'The note is changed',
  )
  const written = readFileSync(join(vault, 'research', 'Target.md'), 'utf8')
  expect(written).toMatch(/Section: Target::Evidence\n +Quote:\n +What was seen\./)
  expect(written).not.toContain('Name the owner')
  expect(readFileSync(log, 'utf8')).toContain('--model opus')
  await expect(bar(page).getByRole('button', { name: '1 comment' })).toBeVisible()
  await expect(bar(page).locator('.review-item')).toContainText('Name the owner')
})

test('a Send now that changes nothing puts the comment in the review and says why', async ({
  page,
}) => {
  await openTarget(page)
  await select(showingPage(page).getByText('What was seen.'))
  await selectionComment(page).click()
  const box = page.getByRole('region', { name: 'Comment on the selected text' })
  await box.getByLabel('Comment').fill('NOCHANGE')
  await box.getByLabel('Comment').press('ControlOrMeta+Shift+Enter')

  await expect(bar(page).getByRole('alert')).toContainText('The note was not changed.')
  await bar(page).getByRole('button', { name: '1 comment' }).click()
  await expect(bar(page).locator('.review-item blockquote')).toHaveText('What was seen.')
  await expect(bar(page).locator('.review-item')).toContainText('NOCHANGE')
  expect(readFileSync(join(vault, 'research', 'Target.md'), 'utf8')).toBe(TARGET)
})

test('Send now waits for the run in progress, and a stopped one keeps its comment', async ({
  page,
}) => {
  await openTarget(page)
  await select(showingPage(page).getByText('What was seen.'))
  await selectionComment(page).click()
  const box = page.getByRole('region', { name: 'Comment on the selected text' })
  await box.getByLabel('Comment').fill('SLOWCASE')
  await box.getByRole('button', { name: 'Send now' }).click()
  await expect(showingPage(page).getByText('is changing the note')).toBeVisible()

  await select(showingPage(page).getByText('First line.'))
  await selectionComment(page).click()
  await box.getByLabel('Comment').fill('Another')
  await expect(box.getByRole('button', { name: 'Send now' })).toBeDisabled()
  await box.getByLabel('Comment').press('ControlOrMeta+Shift+Enter')
  await expect(box).toBeVisible()

  await showingPage(page).getByRole('button', { name: 'Stop' }).click()
  await expect(bar(page).getByRole('alert')).toContainText('The run was stopped')
  await expect(bar(page).getByRole('button', { name: '1 comment' })).toBeVisible()
})

// Selects from a place in one piece of text of the body to a place in another, each given as the
// piece's own text and an offset in it.
const selectText = (page: Page, from: [string, number], to: [string, number]) =>
  showingPage(page)
    .locator('.note-body')
    .evaluate(
      (body, [from, to]) => {
        const walker = document.createTreeWalker(body, NodeFilter.SHOW_TEXT)
        const texts: Node[] = []
        while (walker.nextNode()) texts.push(walker.currentNode)
        const start = texts.find((text) => text.textContent === from[0])
        const end = texts.find((text) => text.textContent === to[0])
        if (start && end) window.getSelection()?.setBaseAndExtent(start, from[1], end, to[1])
      },
      [from, to] as const,
    )

test('selected text in, into and out of a link or a wikilink stays selected and is quoted', async ({
  page,
}) => {
  writeFileSync(join(vault, 'research', 'Other.md'), '# Other\n')
  writeFileSync(
    join(vault, 'research', 'Target.md'),
    TARGET.replace(
      'First line.',
      'Before [the linked words](https://example.com) after, and [[Other|the other note]] too.',
    ),
  )
  await openTarget(page)
  await expect(showingPage(page).locator('.note-body a.wikilink')).toBeVisible()

  const box = page.getByRole('region', { name: 'Comment on the selected text' })
  const cases: [[string, number], [string, number], string][] = [
    [['the linked words', 0], ['the linked words', 16], 'the linked words'],
    [['Before ', 0], ['the linked words', 10], 'Before the linked'],
    [['the linked words', 4], [' after, and ', 6], 'linked words after'],
    [['the other note', 0], ['the other note', 9], 'the other'],
    [[' after, and ', 8], ['the other note', 9], 'and the other'],
    [['the other note', 4], [' too.', 4], 'other note too'],
  ]
  for (const [from, to, quote] of cases) {
    await selectText(page, from, to)
    await expect(selectionComment(page)).toBeVisible()
    expect(await page.evaluate(() => window.getSelection()?.toString())).toBe(quote)
    await selectionComment(page).click()
    await expect(box.locator('blockquote')).toHaveText(quote)
    await box.getByLabel('Comment').press('Escape')
    await expect(box).toHaveCount(0)
    await page.evaluate(() => window.getSelection()?.removeAllRanges())
    await expect(selectionComment(page)).toHaveCount(0)
  }
})

test('a quote over table cells and rows keeps them apart', async ({ page }) => {
  writeFileSync(
    join(vault, 'research', 'Target.md'),
    TARGET.replace(
      'First line.',
      '| Name | Kind |\n| --- | --- |\n| widget | gadget |\n| sprocket | cog |',
    ),
  )
  await openTarget(page)
  const table = showingPage(page).locator('.note-body table')
  const box = page.getByRole('region', { name: 'Comment on the selected text' })

  await select(table.locator('tbody tr').first())
  await selectionComment(page).click()
  await expect(box.locator('blockquote')).toHaveText('widget gadget', { useInnerText: true })
  await writeComment(page, 'Comment on the selected text', 'Say which')

  await select(table)
  await selectionComment(page).click()
  expect(await box.locator('blockquote').textContent()).toBe(
    'Name Kind\nwidget gadget\nsprocket cog',
  )
  await box.getByLabel('Comment').press('Escape')

  await bar(page).getByRole('button', { name: '1 comment' }).click()
  await expect(bar(page)).not.toContainText('quote no longer in the note')
})

test('a comment whose quoted text is changed on disk is marked in the review', async ({ page }) => {
  await openTarget(page)
  await select(showingPage(page).getByText('What was seen.'))
  await selectionComment(page).click()
  await writeComment(page, 'Comment on the selected text', 'Say who saw it')
  await bar(page).getByRole('button', { name: '1 comment' }).click()
  await expect(bar(page)).not.toContainText('quote no longer in the note')

  writeFileSync(
    join(vault, 'research', 'Target.md'),
    TARGET.replace('What was seen.', 'Something else.'),
  )
  await expect(bar(page)).toContainText('(quote no longer in the note)')
  await expect(bar(page)).not.toContainText('section no longer in the note')
})

test('a quote around images is not marked as gone, and holds no text of their placeholders', async ({
  page,
}) => {
  writeFileSync(
    join(vault, 'research', 'dot.png'),
    Buffer.from(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
      'base64',
    ),
  )
  writeFileSync(
    join(vault, 'research', 'Target.md'),
    TARGET.replace('First line.', 'Left ![dot](dot.png) middle ![gone](gone.png) right.'),
  )
  await openTarget(page)
  const body = showingPage(page).locator('.note-body')
  await expect(body.getByRole('img', { name: 'dot' })).toBeVisible()
  await expect(body.getByText('image not found')).toBeVisible()

  await select(body.locator('p').first())
  await selectionComment(page).click()
  await writeComment(page, 'Comment on the selected text', 'Say what of')
  await bar(page).getByRole('button', { name: '1 comment' }).click()
  await expect(bar(page).locator('.review-item blockquote')).toHaveText('Left middle right.')
  await expect(bar(page)).not.toContainText('quote no longer in the note')
})

test('selected text under one of two headings with the same title is filed under the heading above both', async ({
  page,
}) => {
  writeFileSync(join(vault, 'research', 'Target.md'), `${TARGET}## Fix\n\nA second fix.\n`)
  await openTarget(page)
  await select(showingPage(page).getByText('A second fix.'))
  await selectionComment(page).click()
  await writeComment(page, 'Comment on the selected text', 'Say which')
  await bar(page).getByRole('button', { name: '1 comment' }).click()
  const item = bar(page).locator('.review-item')
  await expect(item.getByRole('button', { name: 'Target', exact: true })).toBeVisible()
  await expect(item).not.toContainText('Target::Fix')
})

test('the Comment button stays when the vault changes and the selection is still there', async ({
  page,
}) => {
  await openTarget(page)
  await select(showingPage(page).getByText('What was seen.'))
  await expect(selectionComment(page)).toBeVisible()

  writeFileSync(join(vault, 'research', 'Target.md'), `${TARGET}## Later\n\nAdded.\n`)
  await expect(
    showingPage(page).locator('.note-heading[data-section="Target::Later"]'),
  ).toBeVisible()
  await expect(selectionComment(page)).toBeVisible()
})

test('a selection of the last block that ends after the body keeps its Comment button', async ({
  page,
}) => {
  await openTarget(page)
  const shown = showingPage(page)
  // As selecting the last block whole can end it: past the body and the button, with no text there.
  await shown.getByText('What to do.').evaluate((block) => {
    const after = block.closest('.page')?.querySelector('.note-links')
    if (after && block.firstChild) {
      window.getSelection()?.setBaseAndExtent(block.firstChild, 0, after, 0)
    }
  })
  await expect(selectionComment(page)).toBeVisible()

  writeFileSync(join(vault, 'research', 'Target.md'), `${TARGET}## Later\n\nAdded.\n`)
  await expect(shown.locator('.note-heading[data-section="Target::Later"]')).toBeVisible()
  await expect(selectionComment(page)).toBeVisible()
})

test('a selection outside the note body, or of no text, offers no comment', async ({ page }) => {
  await openTarget(page)
  const shown = showingPage(page)
  await select(shown.getByText('What was seen.'))
  await expect(selectionComment(page)).toBeVisible()

  await shown.getByText('Properties').click()
  await select(shown.locator('dl.properties'))
  await expect(selectionComment(page)).toHaveCount(0)

  // The space between two blocks of the body.
  await shown.locator('.note-body').evaluate((body) => {
    const space = [...body.childNodes].find((node) => node.textContent === '\n')
    if (space !== undefined) window.getSelection()?.setBaseAndExtent(space, 0, space, 1)
  })
  await expect(selectionComment(page)).toHaveCount(0)

  await headings(page).getByRole('button', { name: 'Comment on Fix' }).click()
  await select(shown.getByRole('region', { name: 'Comment on Target::Fix' }))
  await expect(selectionComment(page)).toHaveCount(0)
})

test('the page of a terminal session still has the Changes sidebar', async ({ page }) => {
  const dir = mkdtempSync(join(tmpdir(), 'sd-note-outline-'))
  try {
    await page.goto('/')
    await openLaunch(page)
    await page.getByLabel('Start in').fill(dir)
    await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
    await expect(page.getByRole('tab', { name: 'Shell 1' })).toBeVisible()

    await expect(outlineToggle(page)).toHaveCount(0)
    await page.getByRole('button', { name: /^Show or hide the changes/ }).click()
    await expect(page.getByRole('complementary', { name: 'Changes' })).toBeVisible()
    await expect(outline(page)).toHaveCount(0)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})
