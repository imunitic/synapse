import { execFileSync, spawn } from 'node:child_process'
import { randomBytes } from 'node:crypto'
import { mkdtempSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { expect, type Locator, type Page } from '@playwright/test'
import { resetSettings, worldAt, type World } from './world.ts'

// The world of this run of the tests.
export function world(): World {
  const root = process.env.E2E_WORLD
  if (root === undefined) throw new Error('E2E_WORLD is not set')
  return worldAt(root)
}

// A name no other test uses, for a definition a test makes.
export function uniqueName(prefix: string): string {
  return `E2e_${prefix}_${randomBytes(3).toString('hex')}`
}

// The side panel, where the same words may also be on the page beside it.
export function sidePanel(page: Page) {
  return page.getByRole('complementary', { name: 'Side panel' })
}

// Opens the page where a terminal is started, from the rail.
export async function openLaunch(page: Page) {
  await page.getByRole('button', { name: 'Terminals', exact: true }).click()
  await expect(page.getByRole('heading', { level: 1, name: 'Terminals' })).toBeVisible()
}

// The card on that page for a shell or a harness.
export function launchCard(page: Page, name: 'Shell' | 'Claude Code' | 'Codex' | 'OpenCode') {
  return page.getByRole('tabpanel').getByLabel(name, { exact: true })
}

// Opens a section of the rail and its panel, whatever it showed before.
export async function openSection(
  page: Page,
  section: 'Definitions' | 'Executions' | 'Vault' | 'Settings',
) {
  const button = page.getByRole('button', { name: section, exact: true })
  if ((await button.getAttribute('aria-pressed')) !== 'true') await button.click()
  await expect(button).toHaveAttribute('aria-pressed', 'true')
}

// Replaces what is in the editor with text: the page's one editor, or the one `content` finds.
export async function setEditorText(page: Page, text: string, content?: Locator) {
  await (content ?? page.locator('.cm-content')).click()
  await page.keyboard.press('ControlOrMeta+A')
  await page.keyboard.insertText(text)
}

export function editor(page: Page) {
  return page.locator('.cm-content')
}

// Puts synapse.conf and the app's settings back as the world began.
export function resetWorldSettings(): void {
  resetSettings(world())
}

// Opens a folding card of the execution page, if it is folded, so its rows can be read.
export async function openCard(page: Page, name: 'Outcomes' | 'Trace' | 'Events'): Promise<void> {
  const button = page.getByLabel(name, { exact: true }).locator('.card-fold')
  if ((await button.getAttribute('aria-expanded')) === 'false') await button.click()
  await expect(button).toHaveAttribute('aria-expanded', 'true')
}

// A repository on main as a clone has it: `origin/HEAD` points at the default branch of the remote,
// which is at the one commit. Two commits wait on branches of their own for the default branch to
// move on to: `upstream`, which changes the first line of a.txt and adds incoming.txt, and after it
// `upstream-later`, which adds later.txt. `comeIn` moves the default branch of the remote, as a
// fetch does; `git` runs a command in the repository and returns what it printed.
export function clonedRepository() {
  const dir = mkdtempSync(join(tmpdir(), 'sd-clone-'))
  const git = (...args: string[]) =>
    execFileSync('git', ['-c', 'user.name=A', '-c', 'user.email=a@example.com', ...args], {
      cwd: dir,
      encoding: 'utf8',
    }).trim()
  const comeIn = (commit: string) => git('update-ref', 'refs/remotes/origin/main', commit)
  const commit = (message: string, files: Record<string, string>) => {
    for (const [file, text] of Object.entries(files)) writeFileSync(join(dir, file), text)
    git('add', '-A')
    git('commit', '-q', '-m', message)
  }
  git('init', '-q', '-b', 'main')
  commit('first', { 'a.txt': 'one\ntwo\nthree\n' })
  comeIn('main')
  git('symbolic-ref', 'refs/remotes/origin/HEAD', 'refs/remotes/origin/main')
  git('checkout', '-q', '-b', 'upstream')
  commit('came in', { 'a.txt': 'ONE incoming\ntwo\nthree\n', 'incoming.txt': 'came in\n' })
  git('checkout', '-q', '-b', 'upstream-later')
  commit('came in later', { 'later.txt': 'came in later\n' })
  git('checkout', '-q', 'main')
  return { dir, git, comeIn }
}

// Starts a run without a terminal from the command line, as the run dialog does not, and opens its
// page from the Executions panel. The engine answers with the world's script, so the run goes on in
// the background and ends by itself; its id is returned.
export async function startRunWithoutTerminal(page: Page, pipeline: string): Promise<string> {
  const id = `exec-${randomBytes(4).toString('hex')}`
  spawn('synapse-pipeline', ['run', pipeline, '--id', id], {
    cwd: world().root,
    stdio: 'ignore',
  }).unref()
  await page.goto('/')
  await openSection(page, 'Executions')
  const row = sidePanel(page).locator(`.list-row[data-execution="${id}"] .list-item`)
  await expect(row).toBeVisible({ timeout: 30_000 })
  await row.click()
  await expect(page.getByRole('heading', { level: 1, name: id })).toBeVisible()
  return id
}
