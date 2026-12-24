import { expect, test } from './fixtures.ts'
import { existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { overrideBus } from './bus.ts'
import { resetWorldSettings, setEditorText, showingPage, world } from './helpers.ts'

test.beforeEach(() => {
  resetWorldSettings()
})

test.afterEach(() => {
  resetWorldSettings()
})

// A vault in the world, which is the vault until the settings are put back.
function useVault(name: string, notes: Record<string, string>): string {
  const vault = join(world().root, name)
  for (const [path, text] of Object.entries(notes)) {
    mkdirSync(join(vault, path, '..'), { recursive: true })
    writeFileSync(join(vault, path), text)
  }
  const before = readFileSync(world().conf, 'utf8')
  writeFileSync(world().conf, `${before}SYNAPSE_VAULT_DIR=${vault}\n`)
  return vault
}

test('a shipped schema is changed with an override from its page, and the override deleted again', async ({
  page,
}) => {
  const vault = useVault('override-vault', {
    'notes/p/Plain.md': '---\nschema: vault-note/v1\ntitle: Plain\n---\n# Plain\n\n## Summary\n',
  })
  const file = join(vault, '.synapse', 'schema-overrides', 'vault-note', 'v1.synapse')
  try {
    await page.goto('/')
    await page.getByRole('button', { name: 'Vault', exact: true }).first().click()
    await page.getByRole('group', { name: 'Show' }).getByRole('button', { name: 'Schemas' }).click()
    const row = page.locator('.list[aria-label="Schemas"]').getByRole('button', {
      name: /^vault-note v1/,
    })
    await expect(row).not.toContainText('overridden')
    await row.click()
    const shown = showingPage(page)
    await expect(shown.getByRole('heading', { level: 1, name: 'vault-note/v1' })).toBeVisible()
    await expect(shown.getByRole('region', { name: 'Override' })).toHaveCount(0)

    // The editor starts with the override's head and the names of the schema's parts.
    await shown.getByRole('button', { name: 'Change with an override' }).click()
    const content = shown.locator('.cm-content')
    await expect(content).toContainText('Override Vault_Note [Version => 1] {')
    await expect(content).toContainText('-- Lint: No_Hard_Wrap')
    await expect(shown.getByRole('button', { name: 'Revise with an agent' })).toBeVisible()
    await expect(shown.getByRole('region', { name: 'Problems' })).toContainText('None.')
    // The starting text is not saved as it is.
    await expect(shown.getByRole('button', { name: 'Save' })).toBeDisabled()

    // A mistyped part name is a problem, and Save waits until it is fixed.
    const start = await content.innerText()
    const typed = (lint: string) =>
      start.replace(/\}\s*$/, `   Lint ${lint} [Severity => Error];\n}\n`)
    await setEditorText(page, typed('No_Hard_Wrapp'), content)
    await expect(shown.getByRole('alert', { name: 'Problems' })).toContainText('No_Hard_Wrapp')
    await expect(shown.getByRole('button', { name: 'Save' })).toBeDisabled()
    await setEditorText(page, typed('No_Hard_Wrap'), content)
    await expect(shown.getByRole('region', { name: 'Problems' })).toContainText('None.')
    await shown.getByRole('button', { name: 'Save' }).click()

    // The page says the schema is changed, and shows what the override sets.
    const override = shown.getByRole('region', { name: 'Override' })
    await expect(override).toBeVisible()
    await expect(override.getByRole('list', { name: 'Parts it changes' })).toContainText(
      'Lint No_Hard_Wrap: Severity Error',
    )
    await expect(shown.getByRole('button', { name: 'Change with an override' })).toHaveCount(0)
    expect(readFileSync(file, 'utf8')).toContain('Lint No_Hard_Wrap [Severity => Error];')
    await expect(row).toContainText('overridden')

    // Delete asks first; the shipped schema is used as it is again.
    let asked = ''
    page.once('dialog', (dialog) => {
      asked = dialog.message()
      void dialog.accept()
    })
    await override.getByRole('button', { name: 'Delete the override' }).click()
    await expect(shown.getByRole('button', { name: 'Change with an override' })).toBeVisible()
    await expect(shown.getByRole('region', { name: 'Override' })).toHaveCount(0)
    expect(asked).toContain('The shipped schema is used as it is again')
    expect(existsSync(file)).toBe(false)
    await expect(row).not.toContainText('overridden')
  } finally {
    rmSync(vault, { recursive: true, force: true })
  }
})

test('the page of a schema is there before its notes are checked', async ({ page }) => {
  const vault = useVault('health-vault', {
    'notes/p/Plain.md': '---\nschema: vault-note/v1\ntitle: Plain\n---\n# Plain\n\n## Summary\n',
  })
  let letCheckAnswer = () => {}
  const held = new Promise<void>((resolve) => {
    letCheckAnswer = resolve
  })
  await overrideBus(page, {
    cli: async (result, params) => {
      if ((params as { args: string[] }).args[0] === 'vault-check') await held
      return { result }
    },
  })
  try {
    await page.goto('/')
    await page.getByRole('button', { name: 'Vault', exact: true }).first().click()
    await page.getByRole('group', { name: 'Show' }).getByRole('button', { name: 'Schemas' }).click()
    await page
      .locator('.list[aria-label="Schemas"]')
      .getByRole('button', { name: /^vault-note v1/ })
      .click()
    const shown = showingPage(page)
    const health = shown.getByRole('region', { name: 'Health' })
    await expect(health).toContainText('Checking the notes…')
    await expect(shown.getByRole('region', { name: 'Source' })).toContainText('Schema Vault_Note')
    await expect(shown.getByRole('button', { name: 'Change with an override' })).toBeEnabled()

    letCheckAnswer()
    await expect(health).toContainText('0 notes pass, one note fails.')
    await expect(health.getByRole('list', { name: 'Failing notes' })).toContainText('Plain.md')
  } finally {
    letCheckAnswer()
    rmSync(vault, { recursive: true, force: true })
  }
})

test('the language reference stands below the text of a schema and in the editor of an override', async ({
  page,
}) => {
  const vault = useVault('reference-vault', { 'Index.md': '# Index\n' })
  try {
    await page.goto('/')
    await page.getByRole('button', { name: 'Vault', exact: true }).first().click()
    await page.getByRole('group', { name: 'Show' }).getByRole('button', { name: 'Schemas' }).click()
    await page
      .locator('.list[aria-label="Schemas"]')
      .getByRole('button', { name: /^vault-note v1/ })
      .click()
    const reference = showingPage(page).locator('details.dsl-reference')
    await expect(reference).toHaveCount(1)
    await expect(reference).not.toHaveAttribute('open', '')

    await reference.locator('summary').click()
    await expect(reference.getByLabel('A schema')).toContainText('Schema Name [Version => 1')
    const lint = reference.getByRole('table', { name: 'Attributes of Lint' })
    await expect(lint.getByRole('row', { name: /^Severity/ })).toContainText('Warn')
    await expect(reference.getByRole('table', { name: 'What a rule can read' })).toContainText(
      'body.blocks',
    )

    await showingPage(page).getByRole('button', { name: 'Change with an override' }).click()
    await expect(reference).toHaveCount(1)
    await reference.locator('summary').click()
    await expect(reference.getByLabel('An override')).toContainText('Override Vault_Note')
  } finally {
    rmSync(vault, { recursive: true, force: true })
  }
})
