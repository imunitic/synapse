// Starting a run again, from its page or its row in the Executions sidebar: a new run with the
// pipeline, input, folder and name of an earlier run's record, while that record stays as it is.

import { mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import type { Locator, Page } from '@playwright/test'
import { overrideBus } from './bus.ts'
import { expect, test } from './fixtures.ts'
import {
  executions,
  openSection,
  setEditorText,
  sidePanel,
  startRunWithoutTerminal,
  world,
  showingPage,
} from './helpers.ts'

const recordDir = (id: string) => join(world().work, 'pipelines', id)

const recordText = (id: string) => readFileSync(join(recordDir(id), 'execution.json'), 'utf8')

// What the record of a run says it was started with; null while it cannot be read.
function startedWith(id: string) {
  try {
    const record = JSON.parse(recordText(id)) as {
      pipeline: string
      directory: string
      state: { initial_input: unknown }
    }
    return {
      pipeline: record.pipeline,
      directory: record.directory,
      input: record.state.initial_input,
      name: readFileSync(join(recordDir(id), 'name'), 'utf8').trim(),
    }
  } catch {
    return null
  }
}

const restartButton = (page: Page) =>
  page.locator('.head-actions').getByRole('button', { name: 'Restart', exact: true })

// The id of a named run, which its page shows under the name.
const shownId = (page: Page) => showingPage(page).locator('.page-head p.mono')

// Stops the interactive run whose page shows.
async function stopRun(page: Page) {
  page.once('dialog', (d) => void d.accept())
  await page.getByRole('button', { name: 'Stop run' }).click()
  await expect(page.getByRole('region', { name: 'Terminal', exact: true })).toHaveCount(0)
}

test('a stopped run is restarted from its page with the same input, folder and name', async ({
  page,
}) => {
  // The page reads the record of a stopped run again only now and then.
  test.setTimeout(120_000)
  const folder = mkdtempSync(join(tmpdir(), 'sd-restart-'))
  try {
    const input = { task_id: 'abc-7', instructions: 'keep it small' }
    await page.goto('/')
    await openSection(page, 'Definitions')
    await sidePanel(page).getByRole('button', { name: 'Run Implement_With_Input' }).click()
    const dialog = page.getByRole('dialog')
    await dialog.getByRole('tab', { name: 'JSON' }).click()
    // The editor is made anew with a sample once the fields are known, and loses the cursor.
    await expect(dialog.getByLabel('Fields of the input')).toContainText('instructions')
    await setEditorText(page, JSON.stringify(input), dialog.locator('.cm-content'))
    await dialog.getByLabel('Name (optional)').fill('Fix the login')
    await dialog.getByLabel(/Folder its agents work in/).fill(folder)
    await dialog.getByRole('button', { name: 'Start run' }).click()
    await expect(shownId(page)).toHaveText(/^exec-/, { timeout: 30_000 })
    const old = (await shownId(page).innerText()).trim()
    await expect.poll(() => startedWith(old)).toMatchObject({ input, name: 'Fix the login' })

    // A run that is going on is not offered a restart.
    await expect(page.getByRole('button', { name: 'Stop run' })).toBeVisible()
    await expect(restartButton(page)).toHaveCount(0)
    await stopRun(page)
    await expect(restartButton(page)).toBeVisible({ timeout: 30_000 })
    const kept = recordText(old)
    const earlier = executions()
    const added = () => executions().filter((id) => !earlier.includes(id))

    // Clicked twice, it starts one run, and asks nothing.
    await restartButton(page).dblclick()
    await expect(page.getByRole('dialog')).toHaveCount(0)
    await expect.poll(() => added().length, { timeout: 30_000 }).toBeGreaterThan(0)
    const id = added()[0]!
    await expect(shownId(page)).toHaveText(id, { timeout: 30_000 })
    await expect(page.getByRole('heading', { level: 1 })).toHaveText('Fix the login')
    await expect.poll(() => startedWith(id)).toEqual(startedWith(old))
    expect(realpathSync(startedWith(id)!.directory)).toBe(realpathSync(folder))
    expect(recordText(old)).toBe(kept)

    await stopRun(page)
    expect(added()).toEqual([id])
  } finally {
    rmSync(folder, { recursive: true, force: true })
  }
})

test('a completed run offers Restart before Delete', async ({ page }) => {
  test.setTimeout(120_000)
  await startRunWithoutTerminal(page, 'Develop_Feature')
  await expect(restartButton(page)).toBeVisible({ timeout: 30_000 })
  await expect(showingPage(page).getByText('completed', { exact: true }).first()).toBeVisible()
  await expect(page.locator('.head-actions button')).toHaveText(['Restart', 'Delete'])
})

// A record of a failed run, written by hand, so that it can name what is not there.
function writeFailedRun(
  id: string,
  pipeline: string,
  directory: string,
  input: unknown,
  name?: string,
): void {
  mkdirSync(recordDir(id), { recursive: true })
  if (name !== undefined) writeFileSync(join(recordDir(id), 'name'), `${name}\n`)
  writeFileSync(
    join(recordDir(id), 'execution.json'),
    JSON.stringify({
      format: 'synapse-pipeline-execution/v1',
      id,
      pipeline,
      directory,
      started: '2026-11-07T08:00:00+01:00',
      ended: '2026-11-07T08:01:00+01:00',
      status: 'failed',
      current_step: null,
      state: { steps_run: 1, initial_input: input },
    }),
  )
}

// Writes the record, opens its page and presses Restart there, for the time of `check`, which is
// given the executions there were before.
async function restartFailedRun(
  page: Page,
  run: { id: string; pipeline: string; directory: string; input: unknown },
  check: (before: string[]) => Promise<void>,
): Promise<void> {
  writeFailedRun(run.id, run.pipeline, run.directory, run.input)
  try {
    const before = executions()
    await page.goto('/')
    await openSection(page, 'Executions')
    await sidePanel(page).locator(`.list-row[data-execution="${run.id}"] .list-item`).click()
    await restartButton(page).click()
    await check(before)
  } finally {
    rmSync(recordDir(run.id), { recursive: true, force: true })
  }
}

const REFUSED = [
  {
    what: 'whose pipeline is gone',
    id: 'exec-restart-gone',
    pipeline: 'No_Such_Pipeline',
    input: {},
    why: "there is no pipeline named 'No_Such_Pipeline'",
  },
  {
    what: 'whose input no longer fits its pipeline',
    id: 'exec-restart-input',
    pipeline: 'Implement_With_Input',
    input: { task_id: 'nope' },
    why: 'input.task_id: does not match required pattern',
  },
]

for (const { what, why, ...run } of REFUSED) {
  test(`a run ${what} says why it cannot be restarted`, async ({ page }) => {
    await restartFailedRun(page, { ...run, directory: world().root }, async (before) => {
      const error = showingPage(page).locator('p.error')
      await expect(error).toContainText('Could not restart the run: ')
      await expect(error).toContainText(why)
      // Still on the page of the run, which can be asked again.
      await expect(page.getByRole('heading', { level: 1, name: run.id })).toBeVisible()
      await expect(restartButton(page)).toBeEnabled()
      expect(executions()).toEqual(before)
    })
  })
}

test('a run whose folder is gone says why the new run did not start', async ({ page }) => {
  const missing = join(world().root, 'gone-folder')
  const run = { id: 'exec-restart-folder', pipeline: 'Held_Run', directory: missing, input: {} }
  await restartFailedRun(page, run, async (before) => {
    const content = showingPage(page)
    await expect(content.getByRole('alert')).toHaveText('The run did not start.')
    await expect(content.locator('p.error')).toHaveText(`${missing} is not a folder`)
    expect(executions()).toEqual(before)
    await content.getByRole('button', { name: 'Close' }).click()
    await expect(content.getByText('The run did not start.')).toHaveCount(0)
  })
})

// Makes the engine say that the pipeline cannot be run interactively, so that a restart starts the
// run without a terminal.
async function refuseTerminals(page: Page): Promise<void> {
  await overrideBus(page, {
    cli: (real, params) =>
      (params as { args: string[] }).args.includes('--interactive')
        ? { result: { ...(real as object), code: 1, stderr: 'error: no terminal\n' } }
        : { result: real },
  })
}

for (const from of ['page', 'row'] as const) {
  test(`a run restarted without a terminal from its ${from} shows the new run`, async ({
    page,
  }) => {
    test.setTimeout(120_000)
    await refuseTerminals(page)
    const old = `exec-restart-headless-${from}`
    // The engine records the folder with its links resolved.
    writeFailedRun(old, 'Develop_Feature', realpathSync(world().root), {}, 'Fix the login')
    try {
      const earlier = executions()
      const added = () => executions().filter((id) => !earlier.includes(id))
      await page.goto('/')
      await openSection(page, 'Executions')
      if (from === 'page') {
        await sidePanel(page).locator(`.list-row[data-execution="${old}"] .list-item`).click()
        await restartButton(page).click()
      } else {
        await rowRestart(page, old).click()
        await question(page, old).getByRole('button', { name: 'Restart' }).click()
      }
      await expect.poll(() => added().length, { timeout: 30_000 }).toBe(1)
      const id = added()[0]!
      await expect(shownId(page)).toHaveText(id, { timeout: 30_000 })
      await expect(page.getByRole('region', { name: 'Terminal', exact: true })).toHaveCount(0)
      await expect.poll(() => startedWith(id)).toEqual(startedWith(old))
      // The run ends by itself, so that nothing of it goes on after the test.
      await expect(showingPage(page).getByText('completed', { exact: true }).first()).toBeVisible({
        timeout: 60_000,
      })
    } finally {
      rmSync(recordDir(old), { recursive: true, force: true })
    }
  })
}

// A run's entry in the Executions sidebar: its row, and what shows under it.
const entry = (page: Page, id: string) =>
  sidePanel(page).locator('.list-entry', { has: page.locator(`[data-execution="${id}"]`) })

const rowRestart = (page: Page, id: string) =>
  entry(page, id).getByRole('button', { name: 'Restart this run' })

const question = (page: Page, id: string) =>
  entry(page, id).getByRole('alertdialog', { name: 'Are you sure?' })

// Writes this status into the record of a run.
function setStatus(id: string, status: string): void {
  const record = JSON.parse(recordText(id)) as object
  writeFileSync(join(recordDir(id), 'execution.json'), JSON.stringify({ ...record, status }))
}

test('a finished row offers Restart before the bin, and a running one shows it disabled', async ({
  page,
}) => {
  test.setTimeout(120_000)
  const finished = 'exec-restart-row'
  writeFailedRun(finished, 'Held_Run', world().root, {})
  try {
    await page.goto('/')
    await openSection(page, 'Definitions')
    await sidePanel(page).getByRole('button', { name: 'Run Held_Run' }).click()
    const dialog = page.getByRole('dialog')
    await dialog.getByLabel(/Folder its agents work in/).fill(world().root)
    await dialog.getByRole('button', { name: 'Start run' }).click()
    await expect(page.getByText('Execution', { exact: true })).toBeVisible({ timeout: 30_000 })
    const running = (await page.getByRole('heading', { level: 1 }).innerText()).trim()
    await openSection(page, 'Executions')
    const row = entry(page, running)
    await expect(row.getByText('running', { exact: true })).toBeVisible({ timeout: 30_000 })
    await expect(rowRestart(page, running)).toBeDisabled()
    await rowRestart(page, running).hover()
    await expect(rowRestart(page, running)).toHaveCSS('cursor', 'not-allowed')
    await expect(rowRestart(page, running)).toHaveCSS('opacity', '0.25')

    await expect(rowRestart(page, finished)).toBeEnabled()
    const actions = entry(page, finished).locator('.list-row button.list-action')
    await expect(actions).toHaveCount(2)
    await expect(actions.nth(0)).toHaveAccessibleName('Restart this run')
    await expect(actions.nth(0)).toHaveClass('icon-button list-action list-run')
    await expect(actions.nth(1)).toHaveAccessibleName('Delete this run')

    // A run that a terminal of the app still runs is going on, whatever its record says.
    const record = recordText(running)
    setStatus(running, 'failed')
    await sidePanel(page).getByRole('button', { name: 'Refresh the list' }).click()
    await expect(row.getByText('failed', { exact: true })).toBeVisible()
    await expect(rowRestart(page, running)).toBeDisabled()
    writeFileSync(join(recordDir(running), 'execution.json'), record)

    await stopRun(page)
  } finally {
    rmSync(recordDir(finished), { recursive: true, force: true })
  }
})

// Writes the record of a run that goes on outside the app.
async function writeOutsideRun(page: Page, id: string): Promise<void> {
  writeFailedRun(id, 'Held_Run', world().root, {})
  setStatus(id, 'running')
  // The run answers on its socket, which is what tells it from one that died.
  await overrideBus(page, { 'run.ask': () => ({ result: { ok: true, result: {} } }) })
}

test('the row of a run that goes on outside the app shows Restart disabled', async ({ page }) => {
  const id = 'exec-restart-outside'
  try {
    await writeOutsideRun(page, id)
    await page.goto('/')
    await openSection(page, 'Executions')
    await expect(entry(page, id).getByText('running', { exact: true })).toBeVisible()
    await expect(rowRestart(page, id)).toBeDisabled()
  } finally {
    rmSync(recordDir(id), { recursive: true, force: true })
  }
})

test('an incomplete run offers no Restart on its page or its row', async ({ page }) => {
  const id = 'exec-restart-incomplete'
  mkdirSync(recordDir(id), { recursive: true })
  // A record that cannot be read.
  writeFileSync(join(recordDir(id), 'execution.json'), '{')
  try {
    await page.goto('/')
    await openSection(page, 'Executions')
    const row = entry(page, id)
    await expect(row.getByText('incomplete', { exact: true })).toBeVisible()
    await expect(row.getByRole('button', { name: 'Delete this run' })).toHaveCount(1)
    await expect(rowRestart(page, id)).toHaveCount(0)
    await row.locator('.list-item').click()
    await expect(page.locator('.head-actions button')).toHaveText(['Delete'])
  } finally {
    rmSync(recordDir(id), { recursive: true, force: true })
  }
})

test('a row asks before restarting, and Cancel starts nothing', async ({ page }) => {
  const named = 'exec-restart-named'
  const unnamed = 'exec-restart-unnamed'
  writeFailedRun(named, 'Held_Run', world().root, {}, 'Fix the login')
  writeFailedRun(unnamed, 'Held_Run', world().root, {})
  try {
    const before = executions()
    await page.goto('/')
    await openSection(page, 'Executions')
    for (const [id, title] of [
      [named, 'Fix the login'],
      // A run without a name is called by its pipeline and the time it started.
      [unnamed, 'Held_Run · .*\\d.*'],
    ] as const) {
      await rowRestart(page, id).click()
      await expect(question(page, id).locator('p')).toHaveText(
        new RegExp(
          `^You are about to restart ${title}\\. A new run of Held_Run starts with the same input\\.$`,
        ),
      )
      await expect(question(page, id).getByRole('button')).toHaveText(['Cancel', 'Restart'])
      await question(page, id).getByRole('button', { name: 'Cancel' }).click()
      await expect(page.getByRole('alertdialog')).toHaveCount(0)
    }
    expect(executions()).toEqual(before)
  } finally {
    rmSync(recordDir(named), { recursive: true, force: true })
    rmSync(recordDir(unnamed), { recursive: true, force: true })
  }
})

test('a run is restarted from its row, and the new run is shown', async ({ page }) => {
  test.setTimeout(120_000)
  const folder = realpathSync(mkdtempSync(join(tmpdir(), 'sd-restart-')))
  const old = 'exec-restart-from-row'
  const input = { task_id: 'abc-7', instructions: 'keep it small' }
  writeFailedRun(old, 'Implement_With_Input', folder, input, 'Fix the login')
  try {
    const kept = recordText(old)
    const earlier = executions()
    const added = () => executions().filter((id) => !earlier.includes(id))
    await page.goto('/')
    await openSection(page, 'Executions')
    await rowRestart(page, old).click()
    expect(added()).toEqual([])

    // Clicked twice, it starts one run.
    await question(page, old).getByRole('button', { name: 'Restart' }).dblclick()
    await expect.poll(() => added().length, { timeout: 30_000 }).toBeGreaterThan(0)
    const id = added()[0]!
    await expect(shownId(page)).toHaveText(id, { timeout: 30_000 })
    await expect(page.getByRole('heading', { level: 1 })).toHaveText('Fix the login')
    await expect(page.getByRole('alertdialog')).toHaveCount(0)
    await expect.poll(() => startedWith(id)).toEqual(startedWith(old))
    expect(recordText(old)).toBe(kept)

    await stopRun(page)
    expect(added()).toEqual([id])
  } finally {
    rmSync(recordDir(old), { recursive: true, force: true })
    rmSync(folder, { recursive: true, force: true })
  }
})

test('a row says why its run cannot be restarted', async ({ page }) => {
  const { id, pipeline, input, why } = REFUSED[0]!
  writeFailedRun(id, pipeline, world().root, input)
  try {
    const before = executions()
    await page.goto('/')
    await openSection(page, 'Executions')
    await rowRestart(page, id).click()
    await question(page, id).getByRole('button', { name: 'Restart' }).click()
    const failure = entry(page, id).getByRole('alert')
    await expect(failure).toContainText('Could not restart the run: ')
    await expect(failure).toContainText(why)
    await expect(question(page, id)).toHaveCount(0)
    expect(executions()).toEqual(before)
    await failure.getByRole('button', { name: 'Close' }).click()
    await expect(entry(page, id).getByRole('alert')).toHaveCount(0)
  } finally {
    rmSync(recordDir(id), { recursive: true, force: true })
  }
})

test('long names wrap inside the boxes under a row', async ({ page }) => {
  const id = 'exec-restart-long'
  const pipeline = `No_Such_${'Pipeline'.repeat(12)}`
  writeFailedRun(id, pipeline, world().root, {}, 'login'.repeat(20))
  try {
    await page.goto('/')
    await openSection(page, 'Executions')
    // How far what an element holds runs out of it to the side.
    const overflow = (of: Locator) => of.evaluate((one) => one.scrollWidth - one.clientWidth)
    const panel = sidePanel(page).locator('.panel-body')
    await rowRestart(page, id).click()
    await expect(question(page, id)).toBeVisible()
    expect(await overflow(question(page, id))).toBe(0)
    expect(await overflow(panel)).toBe(0)

    await question(page, id).getByRole('button', { name: 'Restart' }).click()
    const failure = entry(page, id).getByRole('alert')
    await expect(failure).toContainText(pipeline)
    expect(await overflow(failure)).toBe(0)
    expect(await overflow(panel)).toBe(0)
  } finally {
    rmSync(recordDir(id), { recursive: true, force: true })
  }
})

test('selecting runs disables every row and its buttons, and closes an open question', async ({
  page,
}) => {
  const id = 'exec-restart-select'
  const running = 'exec-restart-select-running'
  writeFailedRun(id, 'Held_Run', world().root, {})
  try {
    await writeOutsideRun(page, running)
    await page.goto('/')
    await openSection(page, 'Executions')
    await expect(rowRestart(page, running)).toBeDisabled()
    await rowRestart(page, id).click()
    await expect(question(page, id)).toBeVisible()
    const panel = sidePanel(page)
    const item = entry(page, id).locator('.list-item')
    const bin = entry(page, id).getByRole('button', { name: 'Delete this run' })
    await panel.getByRole('button', { name: 'Select', exact: true }).click()
    await expect(panel.getByRole('alertdialog')).toHaveCount(0)
    await expect(item).toBeDisabled()
    await expect(item).toHaveCSS('cursor', 'default')
    await expect(rowRestart(page, id)).toBeDisabled()
    await expect(rowRestart(page, running)).toBeDisabled()
    await expect(bin).toBeDisabled()
    // Pointed at, a disabled bin does not turn the colour of one that deletes.
    const colour = () => bin.evaluate((one) => getComputedStyle(one).color)
    const atRest = await colour()
    await bin.hover({ force: true })
    await expect(bin).toHaveCSS('cursor', 'not-allowed')
    expect(await colour()).toBe(atRest)

    // The checkbox is what chooses the run.
    await item.click({ force: true })
    await expect(entry(page, id).getByRole('checkbox')).not.toBeChecked()
    await entry(page, id).getByRole('checkbox').check()
    await expect(panel.getByText('1 selected')).toBeVisible()

    await panel.getByRole('button', { name: 'Cancel' }).click()
    await expect(item).toBeEnabled()
    await expect(rowRestart(page, id)).toBeEnabled()
    await expect(bin).toBeEnabled()
    await expect(rowRestart(page, running)).toBeDisabled()
    await expect(panel.getByRole('alertdialog')).toHaveCount(0)
  } finally {
    rmSync(recordDir(id), { recursive: true, force: true })
    rmSync(recordDir(running), { recursive: true, force: true })
  }
})

// Holds back the engine's check of a restart's input, which keeps the restart under way until the
// function this resolves to is called.
async function holdRestarts(page: Page): Promise<() => void> {
  let release = () => {}
  const released = new Promise<void>((resolve) => {
    release = resolve
  })
  await overrideBus(page, {
    cli: async (real, params) => {
      if ((params as { args: string[] }).args.includes('--input')) await released
      return { result: real }
    },
  })
  return release
}

test('leaving the page of a run keeps its restart under way, and why it failed', async ({
  page,
}) => {
  const { id, pipeline, input, why } = REFUSED[0]!
  const release = await holdRestarts(page)
  writeFailedRun(id, pipeline, world().root, input)
  try {
    const before = executions()
    await page.goto('/')
    await openSection(page, 'Executions')
    await sidePanel(page).locator(`.list-row[data-execution="${id}"] .list-item`).click()
    // A question open under the row goes when the page starts the run.
    await rowRestart(page, id).click()
    await expect(question(page, id)).toBeVisible()
    await restartButton(page).click()
    await expect(restartButton(page)).toBeDisabled()
    await expect(rowRestart(page, id)).toBeDisabled()
    await expect(page.getByRole('alertdialog')).toHaveCount(0)

    const home = page.getByRole('tab', { name: 'Home', exact: true })
    const run = page.getByRole('tab', { name: id, exact: true })
    await home.click()
    await expect(restartButton(page)).toHaveCount(0)
    await run.click()
    await expect(restartButton(page)).toBeDisabled()
    // The row of the run cannot ask for it either.
    await expect(rowRestart(page, id)).toBeDisabled()
    await expect(page.getByRole('alertdialog')).toHaveCount(0)

    // It fails while another page shows.
    await home.click()
    release()
    await expect(entry(page, id).getByRole('alert')).toContainText(why)
    await run.click()
    const error = showingPage(page).locator('p.error')
    await expect(error).toContainText('Could not restart the run: ')
    await expect(error).toContainText(why)
    await expect(restartButton(page)).toBeEnabled()
    expect(executions()).toEqual(before)
  } finally {
    rmSync(recordDir(id), { recursive: true, force: true })
  }
})

test('leaving the Executions sidebar keeps a restart under way, and why it failed', async ({
  page,
}) => {
  const { id, pipeline, input, why } = REFUSED[0]!
  const release = await holdRestarts(page)
  writeFailedRun(id, pipeline, world().root, input)
  try {
    const before = executions()
    await page.goto('/')
    await openSection(page, 'Executions')
    await sidePanel(page).locator(`.list-row[data-execution="${id}"] .list-item`).click()
    await rowRestart(page, id).click()
    await question(page, id).getByRole('button', { name: 'Restart' }).click()

    await openSection(page, 'Definitions')
    await openSection(page, 'Executions')
    await expect(rowRestart(page, id)).toBeDisabled()
    await expect(question(page, id).getByRole('button', { name: 'Cancel' })).toBeDisabled()
    await expect(question(page, id).getByRole('button', { name: 'Restart' })).toBeDisabled()
    await expect(restartButton(page)).toBeDisabled()

    // It fails while the sidebar shows something else.
    await openSection(page, 'Definitions')
    release()
    await expect(showingPage(page).locator('p.error')).toContainText(why)
    await openSection(page, 'Executions')
    const failure = entry(page, id).getByRole('alert')
    await expect(failure).toContainText('Could not restart the run: ')
    await expect(failure).toContainText(why)
    await expect(rowRestart(page, id)).toBeEnabled()
    expect(executions()).toEqual(before)

    // Closed under the row, it is gone from the page too.
    await failure.getByRole('button', { name: 'Close' }).click()
    await expect(showingPage(page).locator('p.error')).toHaveCount(0)
  } finally {
    rmSync(recordDir(id), { recursive: true, force: true })
  }
})

test('selecting runs keeps a restart that is under way', async ({ page }) => {
  const { id, pipeline, input, why } = REFUSED[0]!
  const release = await holdRestarts(page)
  writeFailedRun(id, pipeline, world().root, input)
  try {
    await page.goto('/')
    await openSection(page, 'Executions')
    await rowRestart(page, id).click()
    await question(page, id).getByRole('button', { name: 'Restart' }).click()

    const panel = sidePanel(page)
    await panel.getByRole('button', { name: 'Select', exact: true }).click()
    await expect(panel.getByRole('alertdialog')).toHaveCount(0)
    await panel.getByRole('button', { name: 'Cancel' }).click()
    await expect(rowRestart(page, id)).toBeDisabled()
    await expect(question(page, id).getByRole('button', { name: 'Cancel' })).toBeDisabled()
    await expect(question(page, id).getByRole('button', { name: 'Restart' })).toBeDisabled()

    release()
    await expect(entry(page, id).getByRole('alert')).toContainText(why)
  } finally {
    rmSync(recordDir(id), { recursive: true, force: true })
  }
})

test('with both sidebars open, Restart stays beside Delete and the id of the run is whole', async ({
  page,
}) => {
  const id = 'exec-0a1b2c3d'
  writeFailedRun(id, 'Held_Run', world().root, {})
  try {
    await page.setViewportSize({ width: 1280, height: 800 })
    await page.goto('/')
    await openSection(page, 'Executions')
    await sidePanel(page).locator(`.list-row[data-execution="${id}"] .list-item`).click()
    await page.getByRole('button', { name: /^Show or hide the changes/ }).click()
    await expect(page.getByRole('complementary', { name: 'Changes' })).toBeVisible()

    const restart = await restartButton(page).boundingBox()
    const remove = await page
      .locator('.head-actions')
      .getByRole('button', { name: 'Delete' })
      .boundingBox()
    expect(remove!.y).toBe(restart!.y)
    expect(remove!.x).toBeGreaterThan(restart!.x)
    // The lines the text of the title is drawn on.
    const lines = await page.getByRole('button', { name: 'Rename this run' }).evaluate((title) => {
      const text = document.createRange()
      text.selectNodeContents(title)
      return new Set([...text.getClientRects()].map((one) => one.top)).size
    })
    expect(lines).toBe(1)
  } finally {
    rmSync(recordDir(id), { recursive: true, force: true })
  }
})
