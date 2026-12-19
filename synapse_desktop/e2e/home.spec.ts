import { expect, test, type Page } from './fixtures.ts'
import { mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { openSection, resetWorldSettings, world } from './helpers.ts'

test.beforeEach(() => {
  resetWorldSettings()
})

test.afterEach(() => {
  resetWorldSettings()
})

const card = (page: Page) => page.getByLabel('Needs attention', { exact: true })

test('the app opens on the home page, and the rail leads back to it', async ({ page }) => {
  await page.goto('/')
  await expect(page.getByRole('heading', { level: 1, name: 'Home' })).toBeVisible()
  await expect(page.getByRole('tab', { name: 'Home' })).toHaveAttribute('aria-selected', 'true')

  await page.getByRole('button', { name: 'Settings', exact: true }).click()
  await page.locator('.settings-item').filter({ hasText: 'General' }).click()
  await expect(page.getByRole('heading', { level: 1, name: 'General' })).toBeVisible()

  await page.getByRole('button', { name: 'Home', exact: true }).click()
  await expect(page.getByRole('heading', { level: 1, name: 'Home' })).toBeVisible()
  await expect(page.getByRole('tab', { name: 'Home' })).toHaveAttribute('aria-selected', 'true')
})

test('what is not set up is listed, each finding leading to the page that does it', async ({
  page,
}) => {
  await page.goto('/')
  const found = page.getByLabel('Setup check')
  await expect(found).toContainText('Vault')
  await expect(found).toContainText('Hooks')
  // A work directory has a default, so it is not a finding.
  await expect(found.getByRole('button', { name: 'Choose a vault' }).first()).toBeEnabled()
  await expect(
    found.getByRole('button', { name: 'Install Synapse in a harness' }).first(),
  ).toBeVisible()
  await found.getByRole('button', { name: 'Choose a vault' }).first().click()
  await expect(page.getByRole('heading', { level: 1, name: 'Vault' })).toBeVisible()
  // A missing vault is not a fault, so Needs attention does not list it.
  await page.getByRole('button', { name: 'Home', exact: true }).click()
  await expect(card(page)).not.toContainText('No vault is configured')
})

test('a run that failed lately is listed with why, and opens', async ({ page }) => {
  const id = 'exec-home-1'
  const dir = join(world().work, 'pipelines', id)
  mkdirSync(dir, { recursive: true })
  writeFileSync(
    join(dir, 'execution.json'),
    JSON.stringify({
      format: 'synapse-pipeline-execution/v1',
      id,
      pipeline: 'Ship_Release',
      started: new Date().toISOString(),
      ended: new Date().toISOString(),
      status: 'failed',
      current_step: null,
      state: { steps_run: 1, failure: { step: 'Build', message: 'the build exited with 1' } },
    }),
  )
  try {
    await page.goto('/')
    const item = card(page).getByRole('button', { name: /Ship_Release failed/ })
    await expect(item).toContainText('Build: the build exited with 1')
    await item.click()
    await expect(page.getByRole('tab', { name: id })).toBeVisible()
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('the cards over the shipped views list what the vault wants decided, and a row opens its note', async ({
  page,
}) => {
  const vault = join(world().root, 'attention-vault')
  const notes: Record<string, string> = {
    'designs/p/Ready.md': '---\ntitle: Ready\nnote_id: p-1\n---\n## Status\nReady\n',
    'designs/p/Asks.md':
      '---\ntitle: Asks\nnote_id: p-2\n---\n## Status\nReady\n\nCompiled task: [[Asks task]]\n\n## Open Questions\n- which one?\n',
    'tasks/p/Work.md': '---\ntitle: Work\ntask_id: p-3\nstatus: IN-PROGRESS\n---\n- [ ] one\n',
    'tasks/p/Done.md': '---\ntitle: Done\ntask_id: p-4\nstatus: REVIEW\n---\n- [x] one\n',
  }
  for (const [path, text] of Object.entries(notes)) {
    mkdirSync(join(vault, path, '..'), { recursive: true })
    writeFileSync(join(vault, path), text)
  }
  const before = readFileSync(world().conf, 'utf8')
  writeFileSync(world().conf, `${before}SYNAPSE_VAULT_DIR=${vault}\n`)
  try {
    await page.goto('/')
    const cards = [
      ['Ready, not yet compiled', 'Ready', 'p-1'],
      ['Open questions', 'Asks', 'p-2'],
      ['In progress', 'Work', 'p-3'],
      ['Awaiting review', 'Done', 'p-4'],
    ] as const
    for (const [title, note, id] of cards) {
      const card = page.getByRole('region', { name: title, exact: true })
      // A row is one button: its name is the title, then the badge and the id under it.
      await expect(card.getByRole('button', { name: new RegExp(`^${note} `) })).toBeVisible()
      await expect(card).toContainText(id)
    }
    await expect(page.getByRole('region', { name: 'In progress', exact: true })).toContainText(
      'IN-PROGRESS',
    )
    // The Vault card and the vault's groups of Needs attention are gone.
    await expect(page.getByRole('region', { name: 'Vault', exact: true })).toHaveCount(0)
    await expect(card(page)).not.toContainText('Discussing')

    await page
      .getByRole('region', { name: 'Open questions', exact: true })
      .getByRole('button', { name: /^Asks / })
      .click()
    await expect(page.getByRole('tab', { name: 'Asks' })).toHaveAttribute('aria-selected', 'true')
  } finally {
    rmSync(vault, { recursive: true, force: true })
  }
})

test('a report card added on the settings page lists its rows under their sections, and a row opens its note', async ({
  page,
}) => {
  const vault = join(world().root, 'report-vault')
  const notes: Record<string, string> = {
    'designs/p/Ready.md': '---\ntitle: Ready\nnote_id: p-1\n---\n## Status\nReady\n',
    'tasks/p/Work.md': '---\ntitle: Work\ntask_id: p-3\nstatus: IN-PROGRESS\n---\n- [ ] one\n',
  }
  for (const [path, text] of Object.entries(notes)) {
    mkdirSync(join(vault, path, '..'), { recursive: true })
    writeFileSync(join(vault, path), text)
  }
  const before = readFileSync(world().conf, 'utf8')
  writeFileSync(world().conf, `${before}SYNAPSE_VAULT_DIR=${vault}\n`)
  try {
    await page.goto('/')
    await openSection(page, 'Settings')
    await page.locator('.settings-item').filter({ hasText: /^Home/ }).click()
    await page.getByRole('button', { name: 'Add a card' }).click()
    const form = page.getByRole('form', { name: 'New card' })
    await form.getByLabel('Source').selectOption('report')
    await form.getByLabel('Report').selectOption('Status')
    await form.getByLabel('Title', { exact: true }).fill('Vault status')
    // A report card is always a list of its rows, grouped by their section.
    await expect(form.getByLabel('Show the result as')).toHaveCount(0)
    await expect(form.getByLabel('Group rows by')).toHaveCount(0)
    await form.getByLabel('Title of a row').selectOption('frontmatter.title')
    await form.getByRole('button', { name: 'Save the card' }).click()
    await expect(form).toHaveCount(0)
    await expect(page.getByLabel('Home cards')).toContainText('Status')

    await page.getByRole('button', { name: 'Home', exact: true }).click()
    const report = page.getByRole('region', { name: 'Vault status', exact: true })
    await expect(report.getByRole('heading', { name: 'Ready, not yet compiled' })).toBeVisible()
    await expect(report.getByRole('heading', { name: 'In progress' })).toBeVisible()
    // The sections without rows have no heading.
    await expect(report.getByRole('heading', { name: 'Awaiting review' })).toHaveCount(0)
    await report.getByRole('button', { name: 'Work', exact: true }).click()
    await expect(page.getByRole('tab', { name: 'Work' })).toHaveAttribute('aria-selected', 'true')
  } finally {
    rmSync(vault, { recursive: true, force: true })
  }
})

test('the pipelines card counts the week and lists the latest runs', async ({ page }) => {
  const dir = join(world().work, 'pipelines', 'exec-home-2')
  mkdirSync(dir, { recursive: true })
  writeFileSync(
    join(dir, 'execution.json'),
    JSON.stringify({
      format: 'synapse-pipeline-execution/v1',
      id: 'exec-home-2',
      pipeline: 'Develop_Feature',
      started: new Date().toISOString(),
      ended: new Date().toISOString(),
      status: 'completed',
      current_step: null,
      state: { steps_run: 2 },
    }),
  )
  try {
    await page.goto('/')
    const pipelines = page.getByLabel('Pipelines', { exact: true })
    await expect(pipelines.locator('.tile').filter({ hasText: 'completed' })).toContainText(/[1-9]/)
    await expect(pipelines.getByRole('button', { name: /Develop_Feature/ })).toContainText(
      'completed',
    )
    await expect(pipelines).toContainText('pipelines defined')
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('a quick action starts a terminal, which then shows as running', async ({ page }) => {
  await page.goto('/')
  // A harness needs a folder to work in, which the terminals page asks for, so the
  // quick actions are a shell and a pipeline.
  await expect(page.getByRole('group', { name: 'Quick actions' }).getByRole('button')).toHaveText([
    'New shell',
    'New pipeline',
  ])
  await page
    .getByRole('group', { name: 'Quick actions' })
    .getByRole('button', { name: 'New shell' })
    .click()
  await expect(page.getByRole('tab', { name: 'Terminals' })).toBeVisible()
  await page.getByRole('button', { name: 'Home', exact: true }).click()
  const running = page.getByLabel('Running now')
  await expect(running).toContainText('Shell 1')
  await running.getByRole('button', { name: /Shell 1/ }).click()
  await expect(page.locator('.terminal-host')).toBeVisible()
})
