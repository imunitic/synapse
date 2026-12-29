import { spawn, spawnSync } from 'node:child_process'
import { randomBytes } from 'node:crypto'
import { appendFileSync, existsSync, mkdirSync, readdirSync, rmSync } from 'node:fs'
import { join } from 'node:path'
import { expect, type Locator, type Page } from '@playwright/test'
import { resetSettings, worldAt, type World } from './world.ts'

// The world of this run of the tests.
export function world(): World {
  const root = process.env.E2E_WORLD
  if (root === undefined) throw new Error('E2E_WORLD is not set')
  return worldAt(root)
}

// The executions the engine has recorded so far.
export function executions(): string[] {
  const dir = join(world().work, 'pipelines')
  return existsSync(dir) ? readdirSync(dir).filter((name) => name.startsWith('exec-')) : []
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
  section: 'Definitions' | 'Executions' | 'Vault' | 'Brain' | 'Settings',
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

// Takes away all that the brain of the world holds.
export function emptyBrain(): void {
  rmSync(join(world().work, 'brain'), { recursive: true, force: true })
}

// Where the personality of the world is kept.
export function personalityFile(): string {
  return join(world().work, 'brain', 'personality.jsonl')
}

// A line of the personality, as `synapse personality` writes it. What is left out is empty.
export interface PersonalityChange {
  kind: 'seeded' | 'noticed' | 'entered' | 'left' | 'reset'
  at: string
  id?: string
  text?: string
  episode?: string
  shown?: string
  to?: string
}

// Adds changes to the personality of the world.
export function writePersonality(changes: readonly PersonalityChange[]): void {
  mkdirSync(join(world().work, 'brain'), { recursive: true })
  appendFileSync(personalityFile(), changes.map((change) => `${JSON.stringify(change)}\n`).join(''))
}

function runOnBrain(program: 'synapse' | 'synapse-hook', args: string[], input: string): string {
  const result = spawnSync(program, args, { cwd: world().root, input, encoding: 'utf8' })
  if (result.status !== 0) {
    throw new Error(`${program} ${args.join(' ')} failed: ${result.stderr}${result.error ?? ''}`)
  }
  return result.stdout.trim()
}

// Runs `synapse brain` with the text on its standard input, and gives what it prints: for `learn`
// and `remember` the id of the new entry.
export function brain(args: string[], text = ''): string {
  return runOnBrain('synapse', ['brain', ...args], text)
}

// Sends a prompt to the hook as a new session of Claude Code does. A session is shown a fragment
// only once, so each prompt has a session of its own.
export function sendPrompt(prompt: string): void {
  const session = `e2e-${randomBytes(4).toString('hex')}`
  runOnBrain(
    'synapse-hook',
    ['prompt-context', '--harness', 'claude'],
    JSON.stringify({
      session_id: session,
      cwd: world().root,
      hook_event_name: 'UserPromptSubmit',
      prompt,
    }),
  )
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

// The page of the tab that is showing. Every tab's page stays mounted, so an unscoped locator can
// match a hidden page of another tab.
export function showingPage(page: Page): Locator {
  return page.locator('.content .page-slot:not([hidden])')
}
