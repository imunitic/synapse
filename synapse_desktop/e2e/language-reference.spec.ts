import { spawnSync } from 'node:child_process'
import { appendFileSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { expect, test, type Page } from './fixtures.ts'
import { DSL_SHAPES } from '../web/domain/dsl-reference.ts'
import { PATTERN_EXAMPLES, type PatternKind } from '../web/domain/pattern-reference.ts'
import { SCHEMA_SHAPES } from '../web/domain/schema-reference.ts'
import { VIEW_SHAPES } from '../web/domain/view-reference.ts'
import {
  openSection,
  resetWorldSettings,
  setEditorText,
  showingPage,
  sidePanel,
  uniqueName,
  world,
} from './helpers.ts'

test.afterEach(() => {
  resetWorldSettings()
})

type Kind = 'pipeline' | 'system' | 'agent' | 'prompt'

const KINDS: { kind: Kind; plural: string }[] = [
  { kind: 'pipeline', plural: 'Pipelines' },
  { kind: 'system', plural: 'Systems' },
  { kind: 'agent', plural: 'Agents' },
  { kind: 'prompt', plural: 'Prompts' },
]

async function openNew(page: Page, kind: string, plural: string) {
  await page.goto('/')
  await openSection(page, 'Definitions')
  await sidePanel(page).getByRole('button', { name: plural, exact: true }).click()
  await sidePanel(page)
    .getByRole('button', { name: `New ${kind}` })
    .click()
  await expect(page.getByRole('heading', { level: 1, name: `New ${kind}` })).toBeVisible()
}

const card = (page: Page) => page.locator('details.dsl-reference')

test('the reference is closed until it is opened, and then has a shape, attributes and rules', async ({
  page,
}) => {
  await openNew(page, 'pipeline', 'Pipelines')
  await expect(card(page)).toHaveCount(1)
  await expect(card(page)).not.toHaveAttribute('open', '')
  await expect(card(page).locator('summary')).toContainText('Language reference')

  await card(page).locator('summary').click()
  await expect(card(page).getByLabel('A pipeline')).toContainText('Pipeline Name [Description => ')
  const table = card(page).getByRole('table', { name: 'Attributes' })
  await expect(table.getByRole('row', { name: /^When/ })).toContainText('a list of patterns')
  await expect(table.getByRole('row', { name: /^Max_Iterations/ })).toContainText('integer')
  await expect(card(page).getByText('An edge back to an earlier step')).toBeVisible()
})

test('shows the attributes of the kind that is written, and no others', async ({ page }) => {
  await openNew(page, 'agent', 'Agents')
  await card(page).locator('summary').click()
  const names = card(page).getByRole('table', { name: 'Attributes' }).getByRole('rowheader')
  await expect(names).toHaveText(['Prompt', 'Description'])

  await openNew(page, 'system', 'Systems')
  await card(page).locator('summary').click()
  const system = card(page).getByRole('table', { name: 'Attributes' }).getByRole('rowheader')
  await expect(system.filter({ hasText: /^Permissions$/ })).toHaveCount(1)
  await expect(system.filter({ hasText: /^System$/ })).toHaveCount(0)
  await expect(system.filter({ hasText: /^When$/ })).toHaveCount(0)
})

test('is shown for a prompt, with its own attributes', async ({ page }) => {
  await openNew(page, 'prompt', 'Prompts')
  await card(page).locator('summary').click()
  await expect(card(page).getByLabel('A prompt')).toContainText('Prompt Name [')
  const names = card(page).getByRole('table', { name: 'Attributes' }).getByRole('rowheader')
  await expect(names).toHaveText(['Prompt', 'Description'])
})

for (const { kind, plural } of KINDS) {
  test(`the example of a ${kind} is accepted by the checker as it is shown`, async ({ page }) => {
    await openNew(page, kind, plural)
    await card(page).locator('summary').click()
    const example = (await card(page).getByLabel(`A ${kind}`, { exact: true }).textContent()) ?? ''
    expect(example).not.toBe('')
    // Its name is the only thing a person changes.
    const text = example.replace('Name', uniqueName('Example'))
    // The checker is shown to be working before the example is put to it: broken text raises the
    // problems, and the example clears them, so that "None." is the answer to the example and not
    // what the page says before it has been asked.
    await setEditorText(page, `${text}\n@@@`)
    const broken = page.getByRole('alert', { name: 'Problems' })
    await expect(broken).toContainText('To fix before it can be created')
    await setEditorText(page, text)
    await expect(broken).toHaveCount(0)
    await expect(page.getByLabel('Problems')).toContainText('None.')
    await expect(page.getByRole('button', { name: 'Create', exact: true })).toBeEnabled()
  })
}

// The section on patterns, with the names a rule there can read and no others.
async function expectPatterns(page: Page, kind: PatternKind) {
  const section = showingPage(page).locator('details.dsl-reference').getByLabel('Patterns')
  await expect(section.locator('pre').first()).toHaveText(PATTERN_EXAMPLES[kind][0]?.rule ?? '')
  await expect(section.locator('pre')).toHaveCount(PATTERN_EXAMPLES[kind].length)
  await expect(
    section.getByRole('table', { name: 'Operators' }).getByRole('rowheader', { name: 'glob' }),
  ).toBeVisible()
  const names = section.getByRole('table', { name: 'Names' })
  const read = kind === 'note' ? 'blocks' : 'outcome'
  const other = kind === 'note' ? 'outcome' : 'blocks'
  await expect(names.getByRole('rowheader', { name: read, exact: true })).toBeVisible()
  await expect(names.getByRole('rowheader', { name: other, exact: true })).toHaveCount(0)
}

test('patterns are explained for a pipeline, a view, a report and a schema, and not for a system', async ({
  page,
}) => {
  await openNew(page, 'system', 'Systems')
  await card(page).locator('summary').click()
  await expect(card(page).getByLabel('A system', { exact: true })).toBeVisible()
  await expect(card(page).getByLabel('Patterns')).toHaveCount(0)

  await openNew(page, 'pipeline', 'Pipelines')
  await card(page).locator('summary').click()
  await expectPatterns(page, 'result')

  // The schemas are listed for a vault.
  appendFileSync(world().conf, `SYNAPSE_VAULT_DIR=${world().vault}\n`)
  await page.goto('/')
  await openSection(page, 'Vault')
  const show = page.getByRole('group', { name: 'Show' })
  await show.getByRole('button', { name: 'Views' }).click()
  for (const kind of ['view', 'report']) {
    await page.getByRole('button', { name: 'New view or report' }).click()
    await page.getByRole('menuitem', { name: `New ${kind}` }).click()
    const heading = showingPage(page).getByRole('heading', { level: 1, name: `New ${kind}` })
    await expect(heading).toBeVisible()
    await expectPatterns(page, 'note')
  }

  await show.getByRole('button', { name: 'Schemas' }).click()
  await page
    .locator('.list[aria-label="Schemas"]')
    .getByRole('button', { name: /^vault-note v1/ })
    .click()
  await showingPage(page).locator('details.dsl-reference summary').click()
  await expectPatterns(page, 'note')
})

// The editor sees the syntax of a system, an agent or a prompt that stands alone, and the
// attributes of each only when a pipeline uses it. So the examples are put to the checker together,
// as a pipeline built from the other three.
test('the four examples work together, as the checker reads a pipeline built from them', () => {
  const dir = mkdtempSync(join(tmpdir(), 'synapse-dsl-'))
  try {
    const files: Record<string, string> = {
      Shape_Pipeline: DSL_SHAPES.pipeline.replace('Name', 'Shape_Pipeline'),
      Shape_System: DSL_SHAPES.system.replace('Name', 'Shape_System'),
      Shape_Agent: DSL_SHAPES.agent.replace('Name', 'Shape_Agent'),
      Shape_Prompt: DSL_SHAPES.prompt.replace('Name', 'Shape_Prompt'),
      Uses_Both:
        'Pipeline Uses_Both { Only [Agent => Shape_Agent, System => Shape_System, Prompt => Shape_Prompt]; }',
    }
    for (const [name, text] of Object.entries(files))
      writeFileSync(join(dir, `${name}.synapse`), text)
    const check = (pipeline: string) =>
      spawnSync('synapse-pipeline', ['check', pipeline], {
        encoding: 'utf8',
        env: { ...process.env, SYNAPSE_PIPELINE_PATH: dir, XDG_CONFIG_HOME: join(dir, 'xdg') },
      })
    for (const pipeline of ['Shape_Pipeline', 'Uses_Both']) {
      const result = check(pipeline)
      expect(`${pipeline}: ${result.stderr}`).not.toMatch(/error:/)
      expect(result.status).toBe(0)
    }
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('the examples of schemas, views and patterns are accepted as they are shown', () => {
  const synapse = (args: string[], text: string) => {
    const result = spawnSync('synapse', args, {
      encoding: 'utf8',
      input: text,
      env: { ...process.env, SYNAPSE_VAULT_DIR: world().vault },
    })
    return `${result.status} ${result.stdout}${result.stderr}`.trim()
  }
  const check = (text: string) => synapse(['schema', 'check', '-'], text)
  // The check is shown to be working before the examples are put to it.
  expect(check('Schema Name [Version => 1] { Section }')).toMatch(/^1 /)
  expect(check(SCHEMA_SHAPES.schema)).toBe('0 no problems')
  expect(check(SCHEMA_SHAPES.override)).toBe('0 no problems')
  const withLint = (rule: string) =>
    SCHEMA_SHAPES.schema.replace(/\}$/, `   Lint Example [Fails_When => ${rule}];\n}`)
  expect(check(withLint('[[:note, blcoks, :block]]'))).toMatch(/^1 [^]*blcoks/)
  for (const { rule } of PATTERN_EXAMPLES.note) expect(check(withLint(rule))).toBe('0 no problems')

  const checkView = (text: string) => synapse(['vault-check', '--source', '-'], text)
  expect(checkView(VIEW_SHAPES.view.replace('folder', 'foldr'))).toMatch(/^1 [^]*foldr/)
  expect(checkView(VIEW_SHAPES.view)).toMatch(/^0 /)
  // The report names a view that has to be there.
  expect(checkView(VIEW_SHAPES.report.replace('Name_Of_A_View', 'Tasks_Open'))).toMatch(/^0 /)
})

test('the examples of patterns on an edge are accepted as they are shown', () => {
  const dir = mkdtempSync(join(tmpdir(), 'synapse-dsl-'))
  try {
    const check = (rule: string) => {
      const text = DSL_SHAPES.pipeline
        .replace('Name', 'Guarded')
        .replace('When => Changes_Requested', `When => ${rule}`)
      expect(text).toContain(rule)
      writeFileSync(join(dir, 'Guarded.synapse'), text)
      const result = spawnSync('synapse-pipeline', ['check', 'Guarded'], {
        encoding: 'utf8',
        env: { ...process.env, SYNAPSE_PIPELINE_PATH: dir, XDG_CONFIG_HOME: join(dir, 'xdg') },
      })
      return `${result.status} ${result.stdout}${result.stderr}`
    }
    expect(check('[[:result, outcom, "Done"]]')).toMatch(/^1 [^]*outcom/)
    for (const { rule } of PATTERN_EXAMPLES.result) {
      const answer = check(rule)
      expect(answer).toMatch(/^0 /)
      expect(answer).not.toMatch(/error:/)
    }
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})
