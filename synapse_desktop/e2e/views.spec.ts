import { expect, test } from './fixtures.ts'
import { existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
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

test('a shipped report and view are read, copied to the vault, edited, saved and deleted', async ({
  page,
}) => {
  const vault = useVault('views-vault', {
    'designs/p/Ready design.md':
      '---\ntitle: Ready design\nnote_id: p-1\nproject: p\n---\n## Status\nReady\n',
    'tasks/p/Work.md': '---\ntitle: Work\ntask_id: p-2\nstatus: IN-PROGRESS\n---\n- [ ] one\n',
  })
  const copy = join(vault, '.synapse', 'views', 'Ready_Without_Task.synapse')
  try {
    await page.goto('/')
    await page.getByRole('button', { name: 'Vault', exact: true }).first().click()
    await page.getByRole('group', { name: 'Show' }).getByRole('button', { name: 'Views' }).click()

    // The shipped report Status shows each of its sections with its rows.
    await page.getByRole('button', { name: /^Status/ }).click()
    const shown = showingPage(page)
    await expect(shown.getByRole('heading', { level: 1, name: 'Status' })).toBeVisible()
    const notCompiled = shown.getByRole('region', { name: 'Ready, not yet compiled' })
    await expect(
      notCompiled.getByRole('button', { name: /Ready, not yet compiled · 1/ }),
    ).toBeVisible()
    await expect(shown.getByRole('region', { name: 'In progress' })).toContainText('Work')
    // A shipped report can only be read.
    await expect(shown.getByRole('button', { name: 'Edit' })).toHaveCount(0)

    // A row opens its note.
    await notCompiled.getByRole('button', { name: 'Ready design' }).click()
    await expect(page.getByRole('tab', { name: 'Ready design' })).toHaveAttribute(
      'aria-selected',
      'true',
    )

    // The shipped view is copied to the vault, and the copy takes its place.
    await page.getByRole('button', { name: /^Ready_Without_Task/ }).click()
    const view = showingPage(page)
    await expect(view.getByRole('heading', { level: 1, name: 'Ready_Without_Task' })).toBeVisible()
    await view.getByRole('button', { name: 'Copy to the vault' }).click()
    await expect(view.getByRole('button', { name: 'Edit' })).toBeVisible()
    await expect(view.getByText('vault', { exact: true })).toBeVisible()
    const shipped = readFileSync(copy, 'utf8')

    // An error in the text is marked where it is, and fixed it can be saved.
    await view.getByRole('button', { name: 'Edit' }).click()
    await setEditorText(
      page,
      shipped.replace('Fields =>', 'Fieldz =>'),
      view.locator('.cm-content'),
    )
    await expect(view.getByRole('alert', { name: 'Problems' })).toContainText('Fieldz')
    await expect(view.locator('.cm-lintRange-error')).toHaveCount(1)
    await expect(view.getByRole('button', { name: 'Save' })).toBeDisabled()
    const fixed = shipped.replace('Design notes that are ready', 'Designs that are ready')
    await setEditorText(page, fixed, view.locator('.cm-content'))
    await expect(view.getByRole('region', { name: 'Problems' })).toContainText('None.')
    await expect(view.locator('.cm-lintRange-error')).toHaveCount(0)
    await view.getByRole('button', { name: 'Save' }).click()
    await expect(view.getByRole('button', { name: 'Edit' })).toBeVisible()
    expect(readFileSync(copy, 'utf8')).toBe(fixed)
    await expect(view.getByText(/Designs that are ready/).first()).toBeVisible()

    // Delete asks first, and names the report that uses the view; the shipped one is back.
    let asked = ''
    page.once('dialog', (dialog) => {
      asked = dialog.message()
      void dialog.accept()
    })
    await view.getByRole('button', { name: 'Delete' }).click()
    await expect(view.getByRole('button', { name: 'Copy to the vault' })).toBeVisible()
    expect(asked).toContain('Status')
    expect(existsSync(copy)).toBe(false)
  } finally {
    rmSync(vault, { recursive: true, force: true })
  }
})

test('a new view is written by an agent, read, checked and saved into the vault', async ({
  page,
}) => {
  const vault = useVault('new-view-vault', {
    'tasks/p/Work.md': '---\ntitle: Work\ntask_id: p-2\nstatus: IN-PROGRESS\n---\n- [ ] one\n',
  })
  const saved = join(vault, '.synapse', 'views', 'Open_Tasks.synapse')
  try {
    await page.goto('/')
    await page.getByRole('button', { name: 'Vault', exact: true }).first().click()
    await page.getByRole('group', { name: 'Show' }).getByRole('button', { name: 'Views' }).click()
    await page.getByRole('button', { name: 'New view or report' }).click()
    await page.getByRole('menuitem', { name: 'New view' }).click()
    const shown = showingPage(page)
    await expect(shown.getByRole('heading', { level: 1, name: 'New view' })).toBeVisible()
    // The agent is offered once it is chosen, as on the definition editor.
    await shown.getByRole('button', { name: 'Build with an agent' }).click()

    // The template is valid as it is; the agent's text replaces it and is checked again.
    await expect(shown.getByRole('region', { name: 'Problems' })).toContainText('None.')
    await shown.getByLabel('Describe what it should do').fill('The tasks in progress.')
    await shown.getByRole('button', { name: 'Build', exact: true }).click()
    await expect(shown.locator('.cm-content')).toContainText('View Open_Tasks')
    const written = (await shown.locator('.cm-content').innerText()).trim()
    await expect(shown.getByText('Saved as .synapse/views/Open_Tasks.synapse')).toBeVisible()
    await expect(shown.getByRole('table', { name: /^Rows of/ })).toContainText('Work')
    expect(existsSync(saved)).toBe(false)

    // A text that declares a report is not a view.
    await setEditorText(
      page,
      'Report R [Description => "r"] {\n   Recent [View => Recently_Updated];\n}\n',
      shown.locator('.cm-content'),
    )
    await expect(shown.getByRole('alert', { name: 'Problems' })).toContainText(
      'declares a report, not a view',
    )
    await expect(shown.getByRole('button', { name: 'Save' })).toBeDisabled()
    await setEditorText(page, written, shown.locator('.cm-content'))
    await expect(shown.getByRole('region', { name: 'Problems' })).toContainText('None.')

    // Saved, the view's own page takes the place of this one.
    await shown.getByRole('button', { name: 'Save' }).click()
    const view = showingPage(page)
    await expect(view.getByRole('heading', { level: 1, name: 'Open_Tasks' })).toBeVisible()
    await expect(view.getByRole('button', { name: 'Edit' })).toBeVisible()
    expect(readFileSync(saved, 'utf8')).toContain('View Open_Tasks')
  } finally {
    rmSync(vault, { recursive: true, force: true })
  }
})
