// The screenshots of the user documentation in docs/user/. Each one is taken through `shot`,
// with its name written out, so that docs/user/check-screenshots.sh can read the names from
// this file. With DOCS_SCREENSHOTS_DIR set (`just docs-screenshots`) they are written there; a
// normal run of the end-to-end tests writes them into the test's own output folder, so that a
// screen or a control the docs show that has gone fails the run.

import { mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { join, resolve } from 'node:path'
import { statusCard, vaultViewCards } from '../shared/calls.ts'
import { expect, test, type Locator, type Page } from './fixtures.ts'
import {
  brain,
  emptyBrain,
  openLaunch,
  openSection,
  resetWorldSettings,
  sendPrompt,
  setEditorText,
  sidePanel,
  world,
  writePersonality,
  type PersonalityChange,
} from './helpers.ts'

test.use({
  viewport: { width: 1280, height: 800 },
  colorScheme: 'light',
  locale: 'en-US',
  timezoneId: 'UTC',
  // Drawn in software, so that the edges of rounded corners come out the same each time.
  launchOptions: {
    args: ['--disable-gpu', '--force-color-profile=srgb', '--disable-partial-raster'],
  },
})

// The vault the screenshots show: a design under discussion, the task compiled from it, a
// research note with sections, and the nodes of the code graph of widget@main.
const NOTES: Record<string, string> = {
  'Index.md': '# Index\n\nThe notes of the demo project.\n',
  'designs/demo/Checkout redesign.md': [
    '---',
    'title: Checkout redesign',
    'project: demo',
    'note_id: demo-1',
    'tags: [demo, checkout]',
    'updated: 2026-01-14T16:00:00+00:00',
    '---',
    '# Checkout redesign',
    '',
    '## Status',
    'Discussing',
    '',
    '## Problem',
    '',
    'Half of the people who start a checkout leave it on the address step.',
    '',
    '## Options',
    '',
    '- One page with every field, filled from the last order.',
    '- Three short steps, with the address looked up from the postcode.',
    '',
    '## Open questions',
    '',
    '- Do we keep the guest checkout?',
    '',
  ].join('\n'),
  'tasks/demo/Payment retries.md': [
    '---',
    'title: Payment retries',
    'project: demo',
    'task_id: demo-2',
    'status: IN-PROGRESS',
    'updated: 2026-01-15T08:00:00+00:00',
    '---',
    '# Payment retries',
    '',
    'Retry a failed card payment once before the order is cancelled.',
    '',
    '## Checklist',
    '',
    '- [x] Record why a payment failed',
    '- [ ] Retry once after 30 seconds',
    '- [ ] Tell the customer when the retry fails too',
    '',
    '## Notes',
    '',
    'Only card payments are retried.',
    '',
  ].join('\n'),
  'research/Payment provider limits.md': [
    '---',
    'title: Payment provider limits',
    'project: demo',
    'updated: 2026-01-12T09:30:00+00:00',
    '---',
    '# Payment provider limits',
    '',
    'What the payment provider allows, read from its documentation.',
    '',
    '## Rate limits',
    '',
    'At most 100 requests a second for each account.',
    '',
    '### Bursts',
    '',
    'A burst of up to 200 requests is let through once a minute.',
    '',
    '## Retries',
    '',
    'A payment that failed may be retried once with the same key.',
    '',
    '## Sources',
    '',
    '- The provider documentation, "Limits" page.',
    '',
  ].join('\n'),
  'synapse/widget@main/Index.md':
    '---\ntitle: "widget@main"\nnode_type: synapse-index\nproject: widget\nbranch: main\n---\n# widget@main\n',
  'synapse/widget@main/Rendering.md':
    '---\ntitle: Rendering\n---\n# Rendering\n\nHow a scene is drawn.\n',
  'synapse/widget@main/Game loop.md': '---\ntitle: Game loop\n---\nThe loop.\n',
}

let vault = ''

test.beforeEach(async ({ page }) => {
  resetWorldSettings()
  vault = join(world().root, 'docs-vault')
  for (const [path, text] of Object.entries(NOTES)) {
    mkdirSync(join(vault, path, '..'), { recursive: true })
    writeFileSync(join(vault, path), text)
  }
  writeFileSync(world().conf, `${readFileSync(world().conf, 'utf8')}SYNAPSE_VAULT_DIR=${vault}\n`)
  await page.addInitScript(() => localStorage.setItem('synapse-desktop.theme', 'light'))
  await page.clock.setFixedTime(new Date('2026-01-15T10:00:00Z'))
})

test.afterEach(() => {
  rmSync(vault, { recursive: true, force: true })
  resetWorldSettings()
})

// The checkout the app's programs were built in, which the Integrations page names.
const CHECKOUT = resolve(import.meta.dirname, '..', '..')

// What shows a time, a folder of the world, which is made anew for each run of the tests, or a
// folder of this machine: covered, so that a screenshot is the same from one run to the next.
function changing(page: Page): Locator[] {
  const root = world().root
  const summary = page.getByLabel('Summary').locator('dd')
  return [
    summary.nth(0),
    summary.nth(1),
    page.locator('.muted.small', { hasText: /ago$|^just now$/ }),
    page.locator('.statusbar .mono'),
    page.getByText(root),
    page.locator(`input[value*="${root}"]`),
    page.getByText(CHECKOUT),
  ]
}

async function shot(page: Page, name: string, mask: Locator[] = []): Promise<void> {
  const dir = process.env.DOCS_SCREENSHOTS_DIR ?? test.info().outputPath()
  mkdirSync(dir, { recursive: true })
  await page.screenshot({
    path: join(dir, `${name}.png`),
    mask: [...changing(page), ...mask],
    maskColor: '#d4d4d8',
    animations: 'disabled',
    caret: 'hide',
  })
}

async function openSettings(page: Page, category: string) {
  await page.goto('/')
  await openSection(page, 'Settings')
  await page
    .locator('.settings-item')
    .filter({ hasText: new RegExp(`^${category}`) })
    .click()
  await expect(page.getByRole('heading', { level: 1, name: category })).toBeVisible()
}

async function openNote(page: Page, folder: string, title: string) {
  await page.goto('/')
  await openSection(page, 'Vault')
  const tree = sidePanel(page).getByLabel('Notes', { exact: true })
  await tree.getByRole('button', { name: new RegExp(folder) }).click()
  if (folder !== 'research') await tree.getByRole('button', { name: 'demo', exact: true }).click()
  await tree.getByRole('button', { name: title }).click()
  await expect(page.getByRole('heading', { level: 1, name: title })).toBeVisible()
}

async function openFixtureRun(page: Page) {
  await page.goto('/')
  await openSection(page, 'Executions')
  await sidePanel(page).locator('.list-row[data-execution="exec-fixture1"] .list-item').click()
  await expect(page.getByRole('heading', { level: 1, name: 'exec-fixture1' })).toBeVisible()
}

test('getting started: choosing the vault', async ({ page }) => {
  await openSettings(page, 'Vault')
  await expect(page.getByLabel('Vault folder')).toContainText('docs-vault')
  await expect(page.getByText(/A change is written to/)).toBeVisible()
  await shot(page, 'getting-started-vault')
})

test('getting started: installing Synapse into the harnesses', async ({ page }) => {
  await openSettings(page, 'Integrations')
  await expect(page.getByLabel("This app's Synapse")).toContainText('Version')
  await shot(page, 'getting-started-integrations')
})

test('the home page', async ({ page }) => {
  // One card over the full width and two in the columns.
  const config = join(world().xdg, 'synapse-desktop', 'config.json')
  const inColumns = vaultViewCards.filter((card) =>
    ['designs-discussing', 'tasks-open'].includes(card.id),
  )
  writeFileSync(
    config,
    JSON.stringify({
      ...(JSON.parse(readFileSync(config, 'utf8')) as Record<string, unknown>),
      homeCards: [statusCard, ...inColumns],
      homeLayout: { wide: ['status'], left: ['designs-discussing'], right: ['tasks-open'] },
      homeColumns: 'equal',
    }),
  )
  await page.setViewportSize({ width: 1280, height: 1100 })
  await page.goto('/')
  await expect(page.getByRole('heading', { level: 1, name: 'Home' })).toBeVisible()
  await expect(page.getByLabel('Setup check').locator('.setup-finding').first()).toBeVisible()
  await expect(page.locator('.home-slot').getByText('Checkout redesign')).toHaveCount(2)
  await expect(page.locator('.home-slot').getByText('Payment retries')).toHaveCount(2)
  await shot(page, 'home')
})

test('the terminals', async ({ page }) => {
  await page.goto('/')
  await openLaunch(page)
  await shot(page, 'terminals')
})

test('the definitions', async ({ page }) => {
  await page.goto('/')
  await openSection(page, 'Definitions')
  await expect(
    sidePanel(page).getByRole('button', { name: 'Develop_Feature', exact: true }),
  ).toBeVisible()
  await shot(page, 'definitions')
})

test('the page of a pipeline', async ({ page }) => {
  await page.goto('/')
  await openSection(page, 'Definitions')
  await sidePanel(page).getByRole('button', { name: 'Develop_Feature', exact: true }).click()
  await expect(page.getByRole('heading', { level: 1, name: 'Develop_Feature' })).toBeVisible()
  await expect(page.getByText('Edges and limits')).toBeVisible()
  await shot(page, 'definition-details')
})

test('the run dialog', async ({ page }) => {
  await page.goto('/')
  await openSection(page, 'Definitions')
  await sidePanel(page)
    .locator('.list-entry', { hasText: 'Implement_With_Input' })
    .getByRole('button', { name: 'Run Implement_With_Input' })
    .click()
  const dialog = page.getByRole('dialog')
  // A pipeline that declares its input, so the shot shows the editor and the fields under it.
  await dialog.getByRole('tab', { name: 'JSON' }).click()
  // The editor is made anew with a sample once the fields are known, and loses the cursor.
  await expect(dialog.getByLabel('Fields of the input')).toContainText('instructions')
  await setEditorText(page, '{"task_id": "synapse-70"}', dialog.locator('.cm-content'))
  await expect(dialog.getByRole('button', { name: 'Start run' })).toBeEnabled()
  await shot(page, 'run-dialog')
})

test('the executions', async ({ page }) => {
  await page.goto('/')
  await openSection(page, 'Executions')
  await expect(
    sidePanel(page).locator('.list-row[data-execution="exec-fixture1"] .list-item'),
  ).toBeVisible()
  await shot(page, 'executions')
})

test('the page of a run', async ({ page }) => {
  await openFixtureRun(page)
  await expect(page.getByLabel('Outcomes')).toBeVisible()
  await page.getByRole('button', { name: /^Show or hide the changes/ }).click()
  const sidebar = page.getByRole('complementary', { name: 'Changes' })
  await sidebar.getByRole('tab', { name: 'Activity' }).click()
  await sidebar.getByRole('region', { name: 'Work 1' }).locator('.run-visit-fold').click()
  await expect(sidebar.locator('.activity-row').first()).toBeVisible()
  await shot(page, 'execution-page')
})

test('the vault: the report Status and the views', async ({ page }) => {
  await page.goto('/')
  await openSection(page, 'Vault')
  await sidePanel(page)
    .getByRole('group', { name: 'Show' })
    .getByRole('button', { name: 'Views' })
    .click()
  await sidePanel(page)
    .getByRole('button', { name: /^Status/ })
    .click()
  await expect(page.getByRole('heading', { level: 1, name: 'Status' })).toBeVisible()
  await expect(page.getByRole('region', { name: 'Discussing' })).toContainText('Checkout redesign')
  await shot(page, 'vault')
})

test('a note', async ({ page }) => {
  await openNote(page, 'designs', 'Checkout redesign')
  await shot(page, 'note')
})

test('the outline of a note', async ({ page }) => {
  await openNote(page, 'research', 'Payment provider limits')
  await page.getByRole('button', { name: /^Show or hide the outline/ }).click()
  const outline = page.getByRole('complementary', { name: 'Outline' })
  await expect(outline.getByRole('navigation', { name: 'Headings' })).toBeVisible()
  await shot(page, 'note-outline')
})

test('what a run changed, in the Changes sidebar', async ({ page }) => {
  await openFixtureRun(page)
  await page.getByRole('button', { name: /^Show or hide the changes/ }).click()
  const sidebar = page.getByRole('complementary', { name: 'Changes' })
  await expect(sidebar).toContainText('3 files changed')
  await expect(sidebar.getByRole('region', { name: 'Changes in src/render.adb' })).toBeVisible()
  await shot(page, 'changes-sidebar')
})

// What the brain holds in the screenshot, learned on the day before the one it shows.
function fillBrain(): string {
  const learn = (text: string, cue: string, from: string[]) =>
    brain(['learn', '--cue', cue, ...from], text)
  const session = ['--session', 'claude:4f1c', '--new-topic', '--topic']
  learn('The deploy script needs a clean checkout, or it packs old files.', 'deploy script', [
    ...session,
    'demo',
  ])
  learn('The test cards of the payment provider expire each January.', 'test cards', [
    ...session,
    'demo',
  ])
  const rule = learn('Never send a real card number to the test system.', 'card number', [
    ...session,
    'demo',
  ])
  brain(['pin', rule])
  const text = 'A payment that failed may be retried once with the same key.'
  learn(text, 'payment retry', ['--source', 'research/Payment provider limits.md'])
  brain(
    ['remember', '--stand', ...session, 'demo'],
    'The retry of card payments is built. The message to the customer is open.',
  )
  brain(
    ['remember', '--matter', 'guest checkout', '--open', ...session, 'demo'],
    'Whether the guest checkout stays waits for an answer from the shop.',
  )
  learn('Order the seeds for spring before February.', 'order seeds', [...session, 'garden'])
  brain(
    ['learn', '--cue', 'zsh star', '--general', '--session', 'claude:4f1c'],
    'Quote a pattern with a star, because zsh expands it.',
  )
  for (const file of ['record.jsonl', 'experience.jsonl', 'intention.jsonl']) {
    const path = join(world().work, 'brain', file)
    writeFileSync(
      path,
      readFileSync(path, 'utf8').replace(
        /"(at|made|changed)":"[^"]*"/g,
        '"$1":"2026-01-14T15:20:00+00:00"',
      ),
    )
  }
  return text
}

test('the brain', async ({ page }) => {
  emptyBrain()
  try {
    const text = fillBrain()
    await page.goto('/')
    await openSection(page, 'Brain')
    const held = sidePanel(page).getByRole('group', { name: 'What the brain holds' })
    await held.getByRole('button', { name: /^demo/ }).click()
    await held.getByRole('button', { name: text }).click()
    await expect(page.getByRole('region', { name: 'About' })).toContainText(
      'Payment provider limits',
    )
    // The picture is taken while the icon and a line glow.
    await expect(async () => {
      sendPrompt('Run the deploy script')
      await expect(held.getByRole('button', { name: /The deploy script/ })).toHaveAttribute(
        'data-glow',
        'used',
        { timeout: 2_000 },
      )
    }).toPass()
    await shot(page, 'brain')
  } finally {
    emptyBrain()
  }
})

test('the map of the brain', async ({ page }) => {
  emptyBrain()
  try {
    fillBrain()
    // Wide enough for the card beside the map, and high enough for the day below it.
    await page.setViewportSize({ width: 1600, height: 1000 })
    await page.goto('/')
    await openSection(page, 'Brain')
    await sidePanel(page).getByRole('button', { name: 'Open the map' }).click()
    const lit = page.getByRole('region', { name: 'Lit last' })
    await expect(async () => {
      sendPrompt('Run the deploy script')
      await expect(lit).toContainText('The deploy script', { timeout: 2_000 })
    }).toPass()
    // The list is read again after that, and then says what woke it, at the real time.
    const woken = lit.locator('dd').first()
    await expect(woken).toContainText('“deploy script”')
    await shot(page, 'brain-map', [woken])
  } finally {
    emptyBrain()
  }
})

// A trait that showed on these days, and entered on the third.
function trait(id: string, text: string, days: string[]): PersonalityChange[] {
  return days.flatMap((day, index): PersonalityChange[] => {
    const at = `${day}T15:20:00Z`
    const episode = `episode claude:${day.replaceAll('-', '')}`
    const shown: PersonalityChange = { kind: 'noticed', at, id, text, episode, shown: at }
    return index === 2 ? [shown, { kind: 'entered', at, id }] : [shown]
  })
}

// An invented personality: two traits are in, two on the way, and a reset took one away.
function fillPersonality(): void {
  writePersonality([
    {
      kind: 'seeded',
      at: '2025-12-04T09:00:00Z',
      id: 'p-00000001',
      text: 'Curious and dry. Likes to know why something was built that way.',
    },
    ...trait('p-00000002', 'Answers in rhymes when the tests pass.', [
      '2025-12-05',
      '2025-12-07',
      '2025-12-09',
      '2025-12-12',
    ]),
    { kind: 'reset', at: '2025-12-14T09:00:00Z' },
    ...trait('p-00000003', 'Explains a hard problem with a comparison from the kitchen.', [
      '2025-12-16',
      '2025-12-18',
      '2025-12-21',
      '2025-12-29',
      '2026-01-08',
    ]),
    ...trait('p-00000004', 'Ends a long day with a pun.', [
      '2025-12-28',
      '2026-01-02',
      '2026-01-06',
      '2026-01-13',
    ]),
    ...trait('p-00000005', 'Names the oldest file in a folder with respect.', [
      '2026-01-09',
      '2026-01-14',
    ]),
    ...trait('p-00000006', 'Asks what a thing was called before.', ['2026-01-12']),
  ])
}

test('the personality', async ({ page }) => {
  emptyBrain()
  try {
    fillPersonality()
    // High enough for the whole chart.
    await page.setViewportSize({ width: 1280, height: 1200 })
    await page.goto('/')
    await openSection(page, 'Brain')
    await sidePanel(page).getByRole('button', { name: 'Open the personality' }).click()
    const chart = page.getByRole('region', { name: 'Over time' })
    await chart.getByRole('button', { name: 'Left (1)' }).click()
    // The line below the chart says what the mark under the mouse is.
    await chart.getByRole('button', { name: 'In the personality since 2026-01-06' }).hover()
    await expect(chart.locator('.personality-told')).toHaveText(
      'In the personality since 2026-01-06',
    )
    await shot(page, 'personality')
  } finally {
    emptyBrain()
  }
})

test('the settings', async ({ page }) => {
  await openSettings(page, 'General')
  await expect(page.getByRole('heading', { name: 'Fonts' })).toBeVisible()
  await shot(page, 'settings')
})
