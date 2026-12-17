// Going on with a run that is over without having completed, from its page: the run keeps its id and
// its record, and the steps it has finished are not run again.

import { mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import type { Page } from '@playwright/test'
import { expect, test } from './fixtures.ts'
import { openSection, showingPage, sidePanel, startRunWithoutTerminal, world } from './helpers.ts'

const recordDir = (id: string) => join(world().work, 'pipelines', id)

const continueButton = (page: Page) =>
  showingPage(page).getByRole('button', { name: 'Continue', exact: true })

const badge = (page: Page, status: string) =>
  showingPage(page).locator(`.badge[data-status="${status}"]`).first()

// A run that did not complete needs attention on the Home page, which other tests expect to be empty.
function removeRecord(id: string): void {
  if (id !== '') rmSync(recordDir(id), { recursive: true, force: true })
}

// The steps the run has started, in order, as its record has them.
function startedSteps(id: string): string[] {
  return readFileSync(join(recordDir(id), 'events.jsonl'), 'utf8')
    .split('\n')
    .filter((line) => line.trim() !== '')
    .map((line) => JSON.parse(line) as { kind: string; step: string })
    .filter((event) => event.kind === 'step.started')
    .map((event) => event.step)
}

test('a run whose program was killed is listed on the Home page and continued from its page', async ({
  page,
}) => {
  test.setTimeout(120_000)
  const definition = join(world().definitions, 'Continued_Run.synapse')
  writeFileSync(
    definition,
    `Pipeline Continued_Run {
   Work [Harness => Claude, Prompt => "Do the work."];
   Hold [Harness => Claude, Prompt => "Take your time."];
}
`,
  )
  const script = readFileSync(world().script, 'utf8')
  let id = ''
  try {
    id = await startRunWithoutTerminal(page, 'Continued_Run')
    await expect.poll(() => startedSteps(id), { timeout: 30_000 }).toEqual(['Work', 'Hold'])
    await expect(badge(page, 'running')).toBeVisible({ timeout: 30_000 })
    await expect(continueButton(page)).toHaveCount(0)

    // As a restart of the machine ends it.
    const record = readFileSync(join(recordDir(id), 'execution.json'), 'utf8')
    process.kill((JSON.parse(record) as { pid: number }).pid, 'SIGKILL')
    // The first step fails when it is run again; the second one now ends, after the time it takes
    // to look at the run.
    writeFileSync(
      world().script,
      JSON.stringify({
        Work: [{ fail: 'execution_error', message: 'the first step was repeated' }],
        Hold: [{ outcome: 'Done', summary: 'held', data: {}, delay_seconds: 6 }],
      }),
    )

    await page.getByRole('button', { name: 'Home', exact: true }).click()
    const attention = page.getByLabel('Needs attention', { exact: true })
    const interrupted = attention.locator('[data-group="interrupted"]')
    const item = interrupted.getByRole('button', { name: /Continued_Run was interrupted/ })
    await expect(async () => {
      await attention.getByRole('button', { name: 'Refresh' }).click()
      await expect(item).toBeVisible({ timeout: 2_000 })
    }).toPass({ timeout: 30_000 })
    await expect(interrupted).toContainText('Interrupted runs')
    await expect(item).toContainText('In the step Hold')
    await item.click()

    await expect(page.getByRole('heading', { level: 1, name: id })).toBeVisible()
    await expect(badge(page, 'interrupted')).toBeVisible({ timeout: 30_000 })
    // The Activity tab, which is open while the run is over, follows it when it goes on.
    await page.getByRole('button', { name: /^Show or hide the changes/ }).click()
    const sidebar = page.getByRole('complementary', { name: 'Changes' })
    await sidebar.getByRole('tab', { name: 'Activity' }).click()
    const held = sidebar.getByRole('region', { name: 'Hold 2' })
    await expect(held).toContainText('interrupted')
    const fold = held.locator('.run-visit-fold')
    await expect(fold).toHaveAttribute('aria-expanded', 'false')

    await continueButton(page).click()
    await expect(badge(page, 'running')).toBeVisible({ timeout: 30_000 })
    await expect(continueButton(page)).toHaveCount(0)
    // The app started it, so it can stop it.
    await expect(showingPage(page).getByRole('button', { name: 'Stop run' })).toBeVisible()
    await expect(held).toContainText('running')
    await expect(fold).toHaveAttribute('aria-expanded', 'true')

    await expect(badge(page, 'completed')).toBeVisible({ timeout: 30_000 })
    await expect(continueButton(page)).toHaveCount(0)
    expect(startedSteps(id)).toEqual(['Work', 'Hold', 'Hold'])
    // The step it was continued in is one visit.
    const outcomes = showingPage(page).getByRole('region', { name: 'Outcomes' })
    await expect(outcomes.locator('.trace-row')).toHaveCount(2)
    await expect(held).toContainText('Done')
    await expect(fold).toHaveAttribute('aria-expanded', 'true')
    await expect(sidebar.getByRole('region', { name: /^Hold/ })).toHaveCount(1)
  } finally {
    writeFileSync(world().script, script)
    rmSync(definition, { force: true })
    removeRecord(id)
  }
})

test('an interactive run whose terminal died goes on without one, and can be stopped', async ({
  page,
}) => {
  test.setTimeout(120_000)
  let id = ''
  try {
    await page.goto('/')
    await openSection(page, 'Definitions')
    await sidePanel(page).getByRole('button', { name: 'Run Held_Run' }).click()
    const dialog = page.getByRole('dialog')
    await dialog.getByLabel(/Folder its agents work in/).fill(world().root)
    await dialog.getByRole('button', { name: 'Start run' }).click()
    const terminal = page.getByRole('region', { name: 'Terminal', exact: true })
    await expect(terminal.locator('.terminal-host')).toContainText('cwd: ', { timeout: 30_000 })
    id = (await page.getByRole('heading', { level: 1 }).innerText()).trim()
    await expect(continueButton(page)).toHaveCount(0)

    const record = readFileSync(join(recordDir(id), 'execution.json'), 'utf8')
    process.kill((JSON.parse(record) as { pid: number }).pid, 'SIGKILL')
    await expect(continueButton(page)).toBeVisible({ timeout: 30_000 })
    await continueButton(page).click()
    await expect(badge(page, 'running')).toBeVisible({ timeout: 30_000 })
    await expect(terminal).toHaveCount(0)
    await showingPage(page).getByRole('button', { name: 'Stop run' }).click()
    await expect(continueButton(page)).toBeVisible({ timeout: 30_000 })
  } finally {
    removeRecord(id)
  }
})

test('a run that cannot be continued says why on its page', async ({ page }) => {
  const id = 'exec-continue-refused'
  mkdirSync(recordDir(id), { recursive: true })
  // Its record does not say which folder it worked in.
  writeFileSync(
    join(recordDir(id), 'execution.json'),
    JSON.stringify({
      format: 'synapse-pipeline-execution/v1',
      id,
      pipeline: 'Held_Run',
      started: '2026-11-07T08:00:00+01:00',
      ended: '2026-11-07T08:01:00+01:00',
      status: 'failed',
      current_step: null,
      state: { steps_run: 0, initial_input: null },
    }),
  )
  try {
    await page.goto('/')
    await openSection(page, 'Executions')
    await sidePanel(page).locator(`.list-row[data-execution="${id}"] .list-item`).click()
    await expect(showingPage(page).locator('.head-actions button')).toHaveText([
      'Continue',
      'Restart',
      'Delete',
    ])
    await continueButton(page).click()
    const error = showingPage(page).locator('p.error')
    await expect(error).toContainText('Could not continue the run: ')
    await expect(error).toContainText('its record has no folder')
    await expect(continueButton(page)).toBeEnabled()
  } finally {
    removeRecord(id)
  }
})
