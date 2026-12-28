import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { expect, test } from './fixtures.ts'

// The stub `claude` answers `/usage` with this fixture. The stub `codex` app-server exits at
// once and the stub `opencode` says it is 0.0.0, so those two come out unavailable.
const fixture = JSON.parse(
  readFileSync(join(import.meta.dirname, '..', 'shared', 'examples', '_usage-claude.json'), 'utf8'),
) as { result: string }

// Every window line of the fixture, as the status bar reads it.
const windows = fixture.result
  .split('\n')
  .map((line) => /^(.+?): (\d+(?:\.\d+)?)% used · resets /.exec(line))
  .filter((match) => match !== null)
  .map((match) => ({ name: match[1], percent: Number(match[2]) }))

const deciding = windows.filter(
  (window) => window.name === 'Current session' || window.name === 'Current week (all models)',
)
const highest = Math.round(Math.max(...deciding.map((window) => window.percent)))
// The limit the figure belongs to: the first deciding window with the highest percent.
const limit =
  deciding.find((window) => Math.round(window.percent) === highest)?.name === 'Current session'
    ? '5h'
    : 'week'
const band = highest <= 50 ? 'green' : highest <= 85 ? 'orange' : 'red'

// The event comes once all three harnesses are read; the stub Codex app-server exits at once.
const READ_MS = 15_000

test('shows the Claude usage in the status bar and every window in its panel', async ({ page }) => {
  expect(deciding).toHaveLength(2)
  await page.goto('/')

  const usage = page.locator('.statusbar-usage')
  const items = usage.getByRole('button')
  const claude = usage.getByRole('button', { name: /^Claude:/ })
  await expect(claude).toBeVisible({ timeout: READ_MS })
  await expect(items).toHaveCount(1)
  await expect(claude).toHaveText(`Claude ${limit} ${highest}%`)
  await expect(claude.locator('.usage-dot')).toHaveClass(new RegExp(`usage-dot-${band}`))
  await expect(usage.getByRole('button', { name: /^Codex:/ })).toHaveCount(0)
  await expect(usage.getByRole('button', { name: /^Opencode:/ })).toHaveCount(0)
  await expect(usage.locator('.mono')).toHaveCount(0)

  await claude.click()
  const panel = page.getByRole('dialog', { name: 'Harness usage' })
  await expect(panel).toBeVisible()
  const claudeSection = panel.getByRole('region', { name: 'Claude' })
  for (const window of windows) {
    const row = claudeSection.getByRole('listitem').filter({ hasText: window.name })
    await expect(row).toContainText(`${Math.round(window.percent)}%`)
  }
  for (const harness of ['Codex', 'Opencode']) {
    const section = panel.getByRole('region', { name: harness })
    await expect(section.locator('.usage-state')).toHaveText('unavailable')
    await expect(section.locator('.usage-reason')).not.toBeEmpty()
  }

  await page.keyboard.press('Escape')
  await expect(panel).toBeHidden()
})

test('says "No usage" once the harnesses are read and none has a figure, with the reasons', async ({
  page,
}) => {
  let release = () => {}
  const released = new Promise<void>((resolve) => {
    release = resolve
  })
  let reached = () => {}
  const read = new Promise<void>((resolve) => {
    reached = resolve
  })
  // The host's own event is held until `release`, and says that Claude has no figure either.
  await page.routeWebSocket('**/api/bus', (client) => {
    const host = client.connectToServer()
    host.onMessage((raw) => {
      const message = JSON.parse(String(raw)) as {
        kind: string
        topic?: string
        data?: { readings: { harness: string }[] }
      }
      if (message.kind !== 'event' || message.topic !== 'usage' || message.data === undefined) {
        client.send(raw)
        return
      }
      const readings = message.data.readings.map((reading) => ({
        ...reading,
        windows: [],
        spend: null,
        observedAt: null,
        state: 'not-installed',
        reason: `${reading.harness} was not found.`,
      }))
      reached()
      void released.then(() => client.send(JSON.stringify({ ...message, data: { readings } })))
    })
  })
  await page.goto('/')

  const items = page.locator('.statusbar-usage').getByRole('button')
  await read
  await expect(page.locator('.statusbar')).toBeVisible()
  await expect(items).toHaveCount(0)

  release()
  await expect(items).toHaveCount(1)
  await expect(items).toHaveText('No usage')
  await expect(items.locator('.usage-dot')).toHaveClass(/usage-dot-grey/)

  await items.click()
  const panel = page.getByRole('dialog', { name: 'Harness usage' })
  for (const harness of ['Claude', 'Codex', 'Opencode']) {
    await expect(panel.getByRole('region', { name: harness })).toContainText(
      `${harness} was not found.`,
    )
  }
  await items.click()
  await expect(panel).toBeHidden()
})
