import { expect, test, type Page } from './fixtures.ts'
import { execFileSync } from 'node:child_process'
import { existsSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { openSection, sidePanel, uniqueName, world } from './helpers.ts'

// A pipeline of this test alone with the prompt it names, and the text of its export. Both
// definitions are here when it is made; `remove` takes them away, imported or not.
function sharedPipeline() {
  const pipeline = uniqueName('Shared')
  const prompt = `${pipeline}_Prompt`
  const pipelineFile = join(world().definitions, `${pipeline}.synapse`)
  const promptFile = join(world().definitions, `${prompt}.synapse`)
  const promptText = `Prompt ${prompt} [Prompt => "Read the notes and list them."];\n`
  const remove = () => {
    rmSync(pipelineFile, { force: true })
    rmSync(promptFile, { force: true })
  }
  writeFileSync(
    pipelineFile,
    `Pipeline ${pipeline} {\n   Work [Harness => Claude, Prompt => ${prompt}];\n}\n`,
  )
  writeFileSync(promptFile, promptText)
  let exported: string
  try {
    exported = execFileSync('synapse-pipeline', ['export', pipeline], {
      cwd: world().root,
      encoding: 'utf8',
    })
  } catch (error) {
    remove()
    throw error
  }
  return { pipeline, prompt, pipelineFile, promptFile, promptText, exported, remove }
}

async function openDefinitions(page: Page) {
  await page.goto('/')
  await openSection(page, 'Definitions')
}

function importDialog(page: Page) {
  return page.getByRole('dialog', { name: 'Import a pipeline' })
}

async function openImport(page: Page) {
  await openDefinitions(page)
  await sidePanel(page).getByRole('button', { name: 'Import a pipeline' }).click()
  await expect(importDialog(page)).toBeVisible()
  return importDialog(page)
}

function exportFile(name: string, text: string) {
  return { name: `${name}.json`, mimeType: 'application/json', buffer: Buffer.from(text) }
}

// Drags files over the side panel and drops them there, as a person does from a file manager.
async function dropOnPanel(page: Page, files: { name: string; text: string }[]) {
  const dataTransfer = await page.evaluateHandle((given) => {
    const transfer = new DataTransfer()
    for (const { name, text } of given) {
      transfer.items.add(new File([text], name, { type: 'application/json' }))
    }
    return transfer
  }, files)
  const target = sidePanel(page).getByRole('heading', { name: 'Definitions' })
  await target.dispatchEvent('dragover', { dataTransfer })
  await expect(sidePanel(page).locator('.definitions-panel')).toHaveClass(/dropping/)
  await target.dispatchEvent('drop', { dataTransfer })
  await expect(sidePanel(page).locator('.definitions-panel')).not.toHaveClass(/dropping/)
}

test('a pipeline is exported as one file', async ({ page }) => {
  await openDefinitions(page)
  await sidePanel(page).getByRole('button', { name: 'Pipelines' }).click()
  await sidePanel(page).getByRole('button', { name: 'Develop_Feature', exact: true }).click()

  const downloading = page.waitForEvent('download')
  await page.getByRole('button', { name: 'Export', exact: true }).click()
  const download = await downloading
  expect(download.suggestedFilename()).toBe('Develop_Feature.json')
  const exported = JSON.parse(readFileSync(await download.path(), 'utf8')) as {
    format: string
    definitions: { kind: string; name: string }[]
  }
  expect(exported.format).toBe('synapse-pipeline-export/v1')
  expect(exported.definitions[0]).toMatchObject({ kind: 'pipeline', name: 'Develop_Feature' })
})

test('a picked file is previewed and imported', async ({ page }) => {
  const shared = sharedPipeline()
  try {
    shared.remove()
    const dialog = await openImport(page)
    await dialog
      .getByLabel('Export file', { exact: true })
      .setInputFiles(exportFile(shared.pipeline, shared.exported))

    const prompt = dialog.getByRole('listitem', { name: `prompt ${shared.prompt}` })
    await expect(prompt.locator('.badge')).toHaveText('new')
    await expect(prompt).toContainText('Read the notes and list them.')
    expect(existsSync(shared.pipelineFile)).toBe(false)

    await dialog.getByRole('button', { name: 'Import', exact: true }).click()
    await expect(dialog.getByRole('status')).toHaveText('Imported. It can run.')
    expect(readFileSync(shared.promptFile, 'utf8')).toBe(shared.promptText)

    await dialog.getByRole('button', { name: `Open ${shared.pipeline}` }).click()
    await expect(dialog).toBeHidden()
    await expect(page.getByRole('heading', { level: 1, name: shared.pipeline })).toBeVisible()
    await sidePanel(page).getByRole('button', { name: 'Pipelines' }).click()
    await expect(
      sidePanel(page).getByRole('button', { name: shared.pipeline, exact: true }),
    ).toBeVisible()
  } finally {
    shared.remove()
  }
})

test('a dropped file is previewed', async ({ page }) => {
  const shared = sharedPipeline()
  try {
    shared.remove()
    await openDefinitions(page)
    const file = { name: `${shared.pipeline}.json`, text: shared.exported }

    await dropOnPanel(page, [file, file])
    await expect(sidePanel(page).getByRole('alert')).toContainText('Drop one file at a time')
    await expect(importDialog(page)).toBeHidden()

    await dropOnPanel(page, [file])
    await expect(
      importDialog(page).getByRole('listitem', { name: `pipeline ${shared.pipeline}` }),
    ).toBeVisible()
    await expect(sidePanel(page).getByText('Drop one file at a time')).toBeHidden()
    expect(existsSync(shared.pipelineFile)).toBe(false)
  } finally {
    shared.remove()
  }
})

test('a pasted export is previewed and imported', async ({ page }) => {
  const shared = sharedPipeline()
  try {
    shared.remove()
    const dialog = await openImport(page)
    await dialog.getByText('Paste the export instead').click()
    await expect(dialog.getByRole('button', { name: 'Preview' })).toBeDisabled()
    await dialog.getByLabel('Content of the export file').fill(shared.exported)
    await dialog.getByRole('button', { name: 'Preview' }).click()

    await expect(
      dialog.getByRole('listitem', { name: `pipeline ${shared.pipeline}` }),
    ).toBeVisible()
    await dialog.getByRole('button', { name: 'Import', exact: true }).click()
    await expect(dialog.getByRole('status')).toHaveText('Imported. It can run.')
    expect(existsSync(shared.pipelineFile)).toBe(true)
  } finally {
    shared.remove()
  }
})

test('an export that does not name its program is previewed without it', async ({ page }) => {
  const shared = sharedPipeline()
  try {
    const { exported_by: program, ...anonymous } = JSON.parse(shared.exported) as {
      exported_by: string
    }
    const dialog = await openImport(page)
    const file = dialog.getByLabel('Export file', { exact: true })
    await file.setInputFiles(exportFile(shared.pipeline, shared.exported))
    await expect(dialog.getByText(`exported by ${program}`)).toBeVisible()
    await dialog.getByRole('button', { name: 'Back' }).click()

    await file.setInputFiles(exportFile(shared.pipeline, JSON.stringify(anonymous)))
    await expect(
      dialog.getByRole('listitem', { name: `pipeline ${shared.pipeline}` }),
    ).toBeVisible()
    await expect(dialog.getByText('exported by')).toBeHidden()
  } finally {
    shared.remove()
  }
})

test('pasted text that is not an export says why and stays', async ({ page }) => {
  const dialog = await openImport(page)
  await dialog.getByText('Paste the export instead').click()
  const box = dialog.getByLabel('Content of the export file')
  await box.fill('{"not": "an export"}')
  await dialog.getByRole('button', { name: 'Preview' }).click()
  await expect(dialog.getByRole('alert')).not.toBeEmpty()
  await expect(box).toHaveValue('{"not": "an export"}')
  await expect(dialog.getByRole('button', { name: 'Import', exact: true })).toBeHidden()
})

test('a different definition is replaced only when chosen', async ({ page }) => {
  const shared = sharedPipeline()
  const mine = `Prompt ${shared.prompt} [Prompt => "My own words."];\n`
  try {
    writeFileSync(shared.promptFile, mine)
    const file = exportFile(shared.pipeline, shared.exported)
    let dialog = await openImport(page)
    await dialog.getByLabel('Export file', { exact: true }).setInputFiles(file)

    const prompt = dialog.getByRole('listitem', { name: `prompt ${shared.prompt}` })
    await expect(prompt.locator('.badge')).toHaveText('different')
    await expect(dialog.getByRole('button', { name: 'Import', exact: true })).toBeDisabled()
    await dialog.getByRole('button', { name: 'Cancel' }).click()
    await expect(dialog).toBeHidden()
    expect(readFileSync(shared.promptFile, 'utf8')).toBe(mine)

    dialog = await openImport(page)
    await dialog.getByLabel('Export file', { exact: true }).setInputFiles(file)
    await prompt.getByLabel('Replace mine').check()

    await prompt.getByRole('button', { name: 'Compare' }).click()
    const versions = page.getByRole('dialog', { name: `Both versions of ${shared.prompt}.synapse` })
    await expect(versions).toContainText('My own words.')
    await expect(versions).toContainText('Read the notes and list them.')
    await versions.getByRole('button', { name: 'Close' }).click()
    await expect(versions).toBeHidden()
    await expect(dialog).toBeVisible()
    await expect(prompt.getByLabel('Replace mine')).toBeChecked()

    await dialog.getByRole('button', { name: 'Import', exact: true }).click()
    await expect(dialog.getByRole('status')).toHaveText('Imported. It can run.')
    expect(readFileSync(shared.promptFile, 'utf8')).toBe(shared.promptText)
  } finally {
    shared.remove()
  }
})

// Imports the export over definitions that differ from it, with each of them replaced.
async function replaceByImport(page: Page, shared: ReturnType<typeof sharedPipeline>) {
  await sidePanel(page).getByRole('button', { name: 'Import a pipeline' }).click()
  const dialog = importDialog(page)
  await dialog
    .getByLabel('Export file', { exact: true })
    .setInputFiles(exportFile(shared.pipeline, shared.exported))
  for (const item of [`pipeline ${shared.pipeline}`, `prompt ${shared.prompt}`]) {
    await dialog.getByRole('listitem', { name: item }).getByLabel('Replace mine').check()
  }
  await dialog.getByRole('button', { name: 'Import', exact: true }).click()
  await expect(dialog.getByRole('status')).toHaveText('Imported. It can run.')
  return dialog
}

// Puts other definitions in the place of the exported ones: another harness and another prompt.
function writeMine(shared: ReturnType<typeof sharedPipeline>) {
  writeFileSync(
    shared.pipelineFile,
    `Pipeline ${shared.pipeline} {\n   Work [Harness => Codex, Prompt => ${shared.prompt}];\n}\n`,
  )
  writeFileSync(shared.promptFile, `Prompt ${shared.prompt} [Prompt => "My own words."];\n`)
}

test('an open pipeline page shows what an import replaced', async ({ page }) => {
  const shared = sharedPipeline()
  try {
    writeMine(shared)
    await openDefinitions(page)
    await sidePanel(page).getByRole('button', { name: 'Pipelines' }).click()
    await sidePanel(page).getByRole('button', { name: shared.pipeline, exact: true }).click()
    const graph = page.getByRole('region', { name: 'Graph' })
    const source = page.getByRole('region', { name: 'Source', exact: true })
    const prompt = page.locator('.prompt-text')
    await page.getByText('The prompt', { exact: true }).click()
    await expect(graph).toContainText('Codex')
    await expect(source).toContainText('Harness => Codex')
    await expect(prompt).toContainText('My own words.')

    const dialog = await replaceByImport(page, shared)
    await dialog.getByRole('button', { name: `Open ${shared.pipeline}` }).click()
    await expect(dialog).toBeHidden()

    await expect(graph).toContainText('Claude')
    await expect(graph).not.toContainText('Codex')
    await expect(source).toContainText('Harness => Claude')
    await expect(prompt).toContainText('Read the notes and list them.')
  } finally {
    shared.remove()
  }
})

test('an open prompt page shows what an import replaced', async ({ page }) => {
  const shared = sharedPipeline()
  try {
    writeMine(shared)
    await openDefinitions(page)
    await sidePanel(page).getByRole('button', { name: 'Prompts' }).click()
    await sidePanel(page).getByRole('button', { name: shared.prompt, exact: true }).click()
    const attributes = page.getByRole('region', { name: 'Attributes' })
    const source = page.getByRole('region', { name: 'Source', exact: true })
    await expect(attributes).toContainText('My own words.')
    await expect(source).toContainText('My own words.')

    const dialog = await replaceByImport(page, shared)
    await dialog.getByRole('button', { name: 'Close' }).click()
    await expect(dialog).toBeHidden()

    await expect(attributes).toContainText('Read the notes and list them.')
    await expect(source).toContainText('Read the notes and list them.')
  } finally {
    shared.remove()
  }
})

test('an imported pipeline that cannot run says why', async ({ page }) => {
  const shared = sharedPipeline()
  const broken = join(world().definitions, `${uniqueName('Broken')}.synapse`)
  try {
    shared.remove()
    writeFileSync(broken, 'Prompt {\n')
    const incomplete = JSON.parse(shared.exported) as { definitions: { name: string }[] }
    incomplete.definitions = incomplete.definitions.filter((d) => d.name !== shared.prompt)
    const dialog = await openImport(page)
    await dialog
      .getByLabel('Export file', { exact: true })
      .setInputFiles(exportFile(shared.pipeline, JSON.stringify(incomplete)))
    await dialog.getByRole('button', { name: 'Import', exact: true }).click()

    // The file that does not load is another one's problem, and only a warning.
    const reasons = dialog.getByRole('alert', { name: 'Problems' }).getByRole('listitem')
    await expect(reasons).toHaveCount(1)
    await expect(reasons).toContainText(`${shared.pipeline}.synapse:2:`)
    await expect(reasons).toContainText(shared.prompt)
  } finally {
    rmSync(broken, { force: true })
    shared.remove()
  }
})
