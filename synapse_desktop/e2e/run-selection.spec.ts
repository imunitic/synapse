// Choosing the harness, model and effort of a run in the run dialog: the fields wait for a harness,
// the check of the pipeline is made with the choice, and the run is started with it.

import { overrideBus } from './bus.ts'
import { expect, test } from './fixtures.ts'
import { openSection, sidePanel } from './helpers.ts'

test('the run dialog starts a run with the harness, model and effort that were chosen', async ({
  page,
}) => {
  const checks: string[][] = []
  const starts: unknown[] = []
  await overrideBus(
    page,
    {
      cli: (real, params) => {
        checks.push((params as { args: string[] }).args)
        return { result: real }
      },
    },
    {
      answers: {
        'terminal.start': (params) => {
          starts.push(params)
          return { error: { code: 'unavailable', message: 'not started here' } }
        },
      },
    },
  )
  await page.goto('/')
  await openSection(page, 'Definitions')
  await sidePanel(page).getByRole('button', { name: 'Run Develop_Feature' }).click()
  const dialog = page.getByRole('dialog')
  const harness = dialog.getByLabel('Harness', { exact: true })
  const model = dialog.getByRole('combobox', { name: 'Model of the run' })
  const effort = dialog.getByLabel('Effort', { exact: true })
  const folded = dialog.locator('details.run-selection > summary')
  await expect(dialog.getByRole('button', { name: 'Start run' })).toBeEnabled()

  // Folded, and saying what is chosen; open, the three are in one row.
  await expect(folded).toHaveText('Harness, model and effort: as the definitions say')
  await expect(harness).toBeHidden()
  await folded.click()
  const rows = await Promise.all(
    [harness, model, effort].map(async (c) => (await c.boundingBox())!.y),
  )
  expect(Math.max(...rows) - Math.min(...rows)).toBeLessThanOrEqual(1)

  // Nothing is chosen, so the model and the effort wait for a harness.
  await expect(harness).toHaveValue('')
  await expect(model).toBeDisabled()
  await expect(effort).toBeDisabled()

  await harness.selectOption('Codex')
  await expect(model).toBeEnabled()
  await expect(effort).toBeEnabled()
  await expect(effort.locator('option')).toHaveText([
    'Its default',
    'none',
    'minimal',
    'low',
    'medium',
    'high',
    'xhigh',
    'max',
    'ultra',
    'persistent',
  ])

  // OpenCode types its variant, which needs a model.
  await harness.selectOption('Opencode')
  await expect(effort).toBeDisabled()
  await model.fill('prov/model')
  await expect(effort).toBeEnabled()
  await effort.fill('high')

  await harness.selectOption('Codex')
  await expect(model).toHaveValue('')
  await model.fill('gpt-x')
  await effort.selectOption('high')
  await expect(folded).toHaveText('Harness, model and effort: Codex · gpt-x · high')
  // The check of the pipeline is made with the choice.
  await expect
    .poll(() =>
      checks.some((args) =>
        ['--interactive', '--harness', 'codex', '--model', 'gpt-x', '--effort', 'high'].every((a) =>
          args.includes(a),
        ),
      ),
    )
    .toBe(true)

  await dialog.getByRole('button', { name: 'Start run' }).click()
  await expect.poll(() => starts.length).toBe(1)
  expect(starts[0]).toMatchObject({
    pipeline: 'Develop_Feature',
    selection: { harness: 'Codex', model: 'gpt-x', effort: 'high' },
  })
})

test('the run dialog starts a run with no selection when no harness is chosen', async ({
  page,
}) => {
  const starts: unknown[] = []
  await overrideBus(
    page,
    {},
    {
      answers: {
        'terminal.start': (params) => {
          starts.push(params)
          return { error: { code: 'unavailable', message: 'not started here' } }
        },
      },
    },
  )
  await page.goto('/')
  await openSection(page, 'Definitions')
  await sidePanel(page).getByRole('button', { name: 'Run Develop_Feature' }).click()
  const dialog = page.getByRole('dialog')
  await expect(dialog.getByRole('button', { name: 'Start run' })).toBeEnabled()
  await dialog.getByRole('button', { name: 'Start run' }).click()
  await expect.poll(() => starts.length).toBe(1)
  expect(starts[0]).not.toHaveProperty('selection')
})

test('the run dialog lists the models of the harness that is chosen', async ({ page }) => {
  // Low, so that the dialog has no room for the list.
  await page.setViewportSize({ width: 1000, height: 560 })
  await page.goto('/')
  await openSection(page, 'Definitions')
  await sidePanel(page).getByRole('button', { name: 'Run Develop_Feature' }).click()
  const dialog = page.getByRole('dialog')
  const harness = dialog.getByLabel('Harness', { exact: true })
  const model = dialog.getByRole('combobox', { name: 'Model of the run' })
  const folded = dialog.locator('details.run-selection > summary')
  const options = dialog.getByRole('listbox').getByRole('option')
  await folded.click()

  for (const [name, first] of [
    ['Claude', 'sonnet'],
    ['Codex', 'gpt-stub-a'],
    ['Opencode', 'openrouter/z-ai/glm-5.3-flash'],
  ] as const) {
    await harness.selectOption(name)
    await expect(model).toHaveValue('')
    await model.click()
    const option = options.filter({ hasText: first }).first()
    await expect(option).toBeVisible()
    // The whole list is in the window, and nothing of the dialog lies over it.
    const list = (await dialog.getByRole('listbox').boundingBox())!
    expect(list.y).toBeGreaterThanOrEqual(0)
    expect(list.y + list.height).toBeLessThanOrEqual(560)
    await option.click()
    await expect(model).toHaveValue(first)
    await expect(options).toHaveCount(0)
    await expect(folded).toContainText(first)
  }

  // Escape shuts the list first, and the dialog only when there is none.
  await model.click()
  await expect(options.first()).toBeVisible()
  await model.press('Escape')
  await expect(options).toHaveCount(0)
  await expect(dialog).toBeVisible()
  await model.press('Escape')
  await expect(dialog).toHaveCount(0)
})

test('a model typed in the run dialog is used when "Start run" is clicked straight after', async ({
  page,
}) => {
  // High, so that the dialog is not at its full height and would grow or shrink with what is in it.
  await page.setViewportSize({ width: 1280, height: 1300 })
  const starts: unknown[] = []
  await overrideBus(
    page,
    {},
    {
      answers: {
        'terminal.start': (params) => {
          starts.push(params)
          return { error: { code: 'unavailable', message: 'not started here' } }
        },
      },
    },
  )
  await page.goto('/')
  await openSection(page, 'Definitions')
  await sidePanel(page).getByRole('button', { name: 'Run Develop_Feature' }).click()
  const dialog = page.getByRole('dialog')
  await dialog.locator('details.run-selection > summary').click()
  await dialog.getByLabel('Harness', { exact: true }).selectOption('Claude')
  await dialog.getByRole('combobox', { name: 'Model of the run' }).fill('claude-full-id-1')
  const start = dialog.getByRole('button', { name: 'Start run' })
  await expect(start).toBeEnabled()
  await expect(dialog.getByText('No listed model has those words.')).toBeVisible()
  // The box is left on the press: nothing may move from under the pointer before the release.
  const before = await start.boundingBox()
  await start.hover()
  await page.mouse.down()
  await page.waitForTimeout(200)
  expect(await start.boundingBox()).toEqual(before)
  await page.mouse.up()
  await expect.poll(() => starts.length).toBe(1)
  expect(starts[0]).toMatchObject({ selection: { harness: 'Claude', model: 'claude-full-id-1' } })
})
