import { spawnSync } from 'node:child_process'
import { rmSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { expect, test } from './fixtures.ts'
import { showingPage, sidePanel, startRunWithoutTerminal, world } from './helpers.ts'

// Answers a waiting run from the command line, as a person or an agent beside the app does.
function answer(id: string, ...args: string[]) {
  const told = spawnSync('synapse-pipeline', ['answer', id, ...args], { encoding: 'utf8' })
  expect(told.stderr).toBe('')
  expect(told.status).toBe(0)
}

test('a run is paused after its step and goes on when it is resumed', async ({ page }) => {
  // Its first step waits for an answer, so the pause is asked for while a step runs.
  const file = join(world().definitions, 'Paused_Run.synapse')
  writeFileSync(
    file,
    `Pipeline Paused_Run {
   Ask_First [Harness => Claude, Prompt => "Ask which file to change, then change it."];
   Check     [Harness => Claude, Prompt => "Check the result."];
}
`,
  )
  try {
    const id = await startRunWithoutTerminal(page, 'Paused_Run')
    const row = sidePanel(page).locator(`.list-row[data-execution="${id}"]`)
    await expect(row).toContainText('needs you', { timeout: 30_000 })
    const run = showingPage(page)
    const pause = run.getByRole('button', { name: 'Pause', exact: true })
    const resume = run.getByRole('button', { name: 'Resume', exact: true })

    // Taken back before the step has ended, and asked for again.
    await pause.click()
    await expect(run.getByText('Pausing after the step Ask_First')).toBeVisible()
    await resume.click()
    await expect(run.getByText(/^Pausing/)).toHaveCount(0)
    await pause.click()
    await expect(resume).toBeVisible()

    answer(id, 'a.txt')
    await expect(run.getByText('Paused before the step Check')).toBeVisible({ timeout: 30_000 })
    await expect(run.locator('.badge[data-status="paused"]')).toBeVisible()

    await resume.click()
    await expect(run.locator('.badge[data-status="completed"]')).toBeVisible({ timeout: 30_000 })
    await expect(pause).toHaveCount(0)
    await expect(resume).toHaveCount(0)
  } finally {
    rmSync(file, { force: true })
  }
})

test("a run's page shows its question with the answer an agent gave, and who gave it", async ({
  page,
}) => {
  const id = await startRunWithoutTerminal(page, 'Asking_Run')
  const questions = showingPage(page).getByRole('region', { name: 'Questions' })
  await expect(questions).toContainText('Which file should I change?', { timeout: 30_000 })
  await expect(questions).toContainText('No answer yet')

  answer(id, '--by', 'claude', 'a.txt')
  await expect(questions).toContainText('a.txt', { timeout: 30_000 })
  await expect(questions).toContainText('answered by claude')
})
