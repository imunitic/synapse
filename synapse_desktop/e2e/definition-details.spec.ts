import { expect, test, type Page } from './fixtures.ts'
import { rmSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { openSection, setEditorText, sidePanel, world, showingPage } from './helpers.ts'

async function openDefinition(
  page: Page,
  kind: 'Pipelines' | 'Systems' | 'Agents' | 'Prompts',
  name: string,
) {
  await page.goto('/')
  await openSection(page, 'Definitions')
  await sidePanel(page).getByRole('button', { name: kind }).click()
  // A definition's description is part of its button's name, after the definition's own name.
  await sidePanel(page)
    .getByRole('button', { name: new RegExp(`^${name}( |$)`) })
    .click()
}

test('a system page lists its attributes as written and the pipeline step that uses it', async ({
  page,
}) => {
  await openDefinition(page, 'Systems', 'Strict_Reviewer')
  const attributes = page.getByLabel('Attributes')
  await expect(attributes).toContainText('Agent')
  await expect(attributes).toContainText('Reviewer')
  await expect(attributes).toContainText('Codex')
  await expect(attributes).toContainText('Review_Code')

  const used = page.getByLabel('Used by')
  await expect(used).toContainText('Develop_Feature')
  await expect(used).toContainText('step Review')
  // The pipeline is a link to its page.
  await used.getByRole('button', { name: 'Develop_Feature' }).click()
  await expect(page.getByRole('heading', { level: 1, name: 'Develop_Feature' })).toBeVisible()
})

test('an agent page says which system uses it', async ({ page }) => {
  await openDefinition(page, 'Agents', 'Reviewer')
  await expect(page.getByLabel('Attributes')).toContainText('You are a reviewer')
  const used = page.getByLabel('Used by')
  await expect(used.getByRole('button', { name: 'Strict_Reviewer' })).toBeVisible()
  await expect(used).toContainText('system')
})

test('a prompt page shows its description and text, and the steps and systems that use it', async ({
  page,
}) => {
  await openDefinition(page, 'Prompts', 'Test_Feature')
  await expect(showingPage(page).locator('.page-head')).toContainText(
    'Run the tests for a feature and report which ones fail.',
  )
  await expect(page.getByLabel('Attributes')).toContainText("Run the project's tests")
  const used = page.getByLabel('Used by')
  await expect(used.getByRole('button', { name: 'Develop_Feature' })).toBeVisible()
  await expect(used).toContainText('step Test')

  await openDefinition(page, 'Prompts', 'Review_Code')
  const system = page.getByLabel('Used by')
  await expect(system.getByRole('button', { name: 'Strict_Reviewer' })).toBeVisible()
  await expect(system).toContainText('system')
})

test('an agent that nothing uses says so', async ({ page }) => {
  const idle = join(world().definitions, 'Idle_Agent.synapse')
  writeFileSync(idle, 'Agent Idle_Agent [Prompt => "Wait."];\n')
  try {
    await openDefinition(page, 'Agents', 'Idle_Agent')
    await expect(page.getByLabel('Used by')).toContainText('No pipeline or system uses this agent')
  } finally {
    rmSync(idle, { force: true })
  }
})

test('a step page shows what its author wrote, and what Synapse adds apart from it', async ({
  page,
}) => {
  await openDefinition(page, 'Pipelines', 'Develop_Feature')
  // The first step is selected: its role and assignment are the prompt, and nothing generated is
  // among them.
  await page.getByText('The prompt', { exact: true }).click()
  const prompt = page.locator('.prompt-text')
  await expect(prompt).toContainText('You are a developer')
  await expect(prompt).not.toContainText('You are running as the step')
  await expect(prompt).not.toContainText('reply with one JSON object')

  // What the program adds is its own block, closed until it is asked for.
  const added = page.locator('.prompt-added')
  await expect(added.locator('.prompt-added-text')).toBeHidden()
  await added.getByText('Added by Synapse when it runs').click()
  await expect(added.locator('.prompt-added-text')).toContainText(
    'You are running as the step Develop',
  )
  await expect(added.locator('.prompt-added-text')).toContainText('reply with one JSON object')
  await expect(added.locator('.prompt-added-text')).not.toContainText('reported this result')

  // The prompt stays open when another step is chosen, and follows it.
  await page.getByRole('button', { name: /^Step Review/ }).click()
  await expect(page.locator('.prompt-text')).toContainText('You are a reviewer')
  await page.locator('.prompt-added').getByText('Added by Synapse when it runs').click()
  await expect(page.locator('.prompt-added-text')).toContainText(
    'The step before yours reported this result',
  )
})

test('the authored and added prompt texts are padded, set off from the card, and wrap', async ({
  page,
}) => {
  await openDefinition(page, 'Pipelines', 'Develop_Feature')
  await page.getByText('The prompt', { exact: true }).click()
  await page.locator('.prompt-added').getByText('Added by Synapse when it runs').click()
  // The background is a colour of the theme, so it is compared with what the page makes of it.
  const background = await page.evaluate(() => {
    const probe = document.body.appendChild(document.createElement('div'))
    probe.style.background = 'var(--tabbar)'
    const color = getComputedStyle(probe).backgroundColor
    probe.remove()
    return color
  })
  expect(background).not.toBe('rgba(0, 0, 0, 0)')
  for (const text of ['.prompt-text', '.prompt-added-text']) {
    const prompt = page.locator(text)
    await expect(prompt).toBeVisible()
    await expect(prompt).toHaveCSS('padding', '14px')
    await expect(prompt).toHaveCSS('background-color', background)
    await expect(prompt).toHaveCSS('white-space', 'pre-wrap')
  }
})

test('the run dialog shows the first step prompt with the input that is typed', async ({
  page,
}) => {
  await openDefinition(page, 'Pipelines', 'Develop_Feature')
  await page.getByRole('button', { name: 'Run', exact: true }).click()
  const dialog = page.getByRole('dialog')
  // The settings of the run and the buttons come first, and the prompt is closed until it is asked
  // for, so that the person does not scroll past it to start the run.
  await expect(dialog.getByRole('button', { name: 'Start run' })).toBeVisible()
  await expect(dialog.locator('.prompt-added-text')).toBeHidden()
  await dialog.getByText('The prompt of the first step, with this input').click()
  await expect(dialog.locator('.prompt-added-text')).toContainText(
    'You are running as the step Develop',
  )

  // A sentence is the input as a string.
  await dialog.getByLabel('What should this pipeline work on?').fill('fix issue 7')
  await expect(dialog.locator('.prompt-added-text')).toContainText('"fix issue 7"')

  // JSON is for a pipeline that expects an object.
  await dialog.getByRole('tab', { name: 'JSON' }).click()
  await setEditorText(page, '{"issue": 7}', dialog.locator('.cm-content'))
  await expect(dialog.locator('.prompt-added-text')).toContainText('{"issue":7}')

  // Input that is not JSON is said so when the run is started, and nothing is started.
  await setEditorText(page, '{oops', dialog.locator('.cm-content'))
  await dialog.getByRole('button', { name: 'Start run' }).click()
  await expect(dialog).toContainText('The input is not valid JSON')
})

test('the run dialog starts an interactive run, with no choice of a run without a terminal', async ({
  page,
}) => {
  await openDefinition(page, 'Pipelines', 'Develop_Feature')
  await page.getByRole('button', { name: 'Run', exact: true }).click()
  const dialog = page.getByRole('dialog')
  // Start waits for the interactive check, and the pipeline can run in a terminal.
  await expect(dialog.getByRole('button', { name: 'Start run' })).toBeEnabled()
  await expect(dialog.getByRole('checkbox')).toHaveCount(0)
  await expect(dialog).not.toContainText('runs without a terminal')
  await expect(dialog.getByLabel(/Folder its agents work in/)).toBeVisible()
})

test('a file that does not load is listed under the definitions, and the others still are', async ({
  page,
}) => {
  const broken = join(world().definitions, 'Broken_File.synapse')
  writeFileSync(broken, 'Pipeline Broken_File { A [')
  try {
    await page.goto('/')
    await openSection(page, 'Definitions')
    const panel = sidePanel(page)
    await expect(panel.getByRole('button', { name: 'Develop_Feature', exact: true })).toBeVisible()
    const problems = panel.getByLabel('Files that did not load')
    await expect(problems).toContainText('Broken_File.synapse')
    await expect(problems).toContainText('expected')
  } finally {
    rmSync(broken, { force: true })
  }
})

test('a pipeline page says how far a loop may go past its limit on a yes', async ({ page }) => {
  const extended = join(world().definitions, 'Extended_Pipeline.synapse')
  writeFileSync(
    extended,
    `Pipeline Extended_Pipeline {
   Build [Harness => Claude, Prompt => "Build the change."];
   Review [Harness => Claude, Prompt => "Review the change.",
           Outcomes => {"Approved": "Nothing is left to change.",
                        "Changes_Requested": "Something is left to change."}];
   Review -> Build [When => Changes_Requested, Max_Iterations => 5, Max_Extensions => 3];
   Review -> End [When => Changes_Requested];
   Build -> Build [When => Succeeded, Max_Iterations => 5, Max_Extensions => 3];
}
`,
  )
  try {
    await openDefinition(page, 'Pipelines', 'Extended_Pipeline')
    const edges = page.getByRole('region', { name: 'Edges and limits' }).getByRole('listitem')
    await expect(edges.nth(0)).toContainText('at most 5 times · up to 3 more on a yes')
    await expect(edges.nth(1)).not.toContainText('on a yes')
    await expect(page.getByRole('group', { name: 'Steps and edges' })).toContainText(
      'Changes_Requested · max 5 · 3 more on yes',
    )
    // Every label is drawn whole, inside the diagram, which cuts off what passes its edges.
    const outside = await page.getByRole('group', { name: 'Steps and edges' }).evaluate((svg) => {
      const frame = svg.getBoundingClientRect()
      return [...svg.querySelectorAll('.graph-arc text')]
        .filter((text) => {
          const box = text.getBoundingClientRect()
          return box.left < frame.left || box.right > frame.right
        })
        .map((text) => text.textContent)
    })
    expect(outside).toEqual([])
    await page.getByRole('button', { name: /^Step Review/ }).click()
    await expect(page.getByRole('region', { name: 'Step Review' })).toContainText(
      '→ Build · at most 5 times · up to 3 more on a yes',
    )
  } finally {
    rmSync(extended, { force: true })
  }
})

test('a step that declares outcomes shows them with their meanings, and its prompt lists them', async ({
  page,
}) => {
  const judged = join(world().definitions, 'Judged_Pipeline.synapse')
  writeFileSync(
    judged,
    `Pipeline Judged_Pipeline {
   Judge [Harness => Claude, Prompt => "Judge the change.",
          Outcomes => {"Approved": "Every requirement is met.", "Rejected": "A requirement is unmet."}];
   Fix [Harness => Claude, Prompt => "Fix it."];
   Judge -> Fix [When => Rejected];
}
`,
  )
  try {
    await openDefinition(page, 'Pipelines', 'Judged_Pipeline')
    const step = page.getByRole('region', { name: 'Step Judge' })
    await expect(step).toContainText('Approved')
    await expect(step).toContainText('Every requirement is met.')
    await expect(step).toContainText('Rejected')
    // Nothing warns about the outcome the edge waits for, which the step declares.
    await expect(step).not.toContainText("not named in this step's instructions")

    // The outcomes are what the program adds to the prompt, so they are in that block.
    await page.getByText('The prompt', { exact: true }).click()
    await page.locator('.prompt-added').getByText('Added by Synapse when it runs').click()
    const added = page.locator('.prompt-added-text')
    await expect(added).toContainText('- Approved: Every requirement is met.')
    await expect(added).toContainText('- Rejected: A requirement is unmet.')

    // The next step declares none, and says it may end with any word.
    await page.getByRole('button', { name: /^Step Fix/ }).click()
    await expect(page.getByRole('region', { name: 'Step Fix' })).toContainText('any word')
  } finally {
    rmSync(judged, { force: true })
  }
})
