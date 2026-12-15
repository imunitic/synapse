import { readFileSync, writeFileSync } from 'node:fs'
import { expect, test, type Page } from './fixtures.ts'
import {
  launchCard,
  openLaunch,
  openSection,
  startRunWithoutTerminal,
  world,
  showingPage,
} from './helpers.ts'

const bar = (page: Page) => page.getByRole('tablist', { name: 'Open pages' })
const order = async (page: Page) => bar(page).getByRole('tab').allInnerTexts()
// The whole tab, which is what is dragged and middle-clicked, not only its label.
const tab = (page: Page, name: string) =>
  page.locator('.tabbar .tab').filter({ has: page.getByRole('tab', { name, exact: true }) })

// A point near the right edge of a tab, which is its right half however wide the tab is.
async function rightHalf(page: Page, name: string) {
  const box = await tab(page, name).boundingBox()
  return { x: (box?.width ?? 100) - 8, y: 10 }
}

// Home, the General settings and the page that starts terminals, in that order.
async function openThree(page: Page) {
  await page.goto('/')
  await openSection(page, 'Settings')
  await page
    .locator('.settings-item')
    .filter({ hasText: /^General/ })
    .click()
  await page.getByRole('button', { name: 'Terminals', exact: true }).click()
  await expect.poll(() => order(page)).toEqual(['Home', 'General settings', 'New terminal'])
}

async function type(page: Page, text: string) {
  await page.locator('.terminal-view:not([hidden]) .terminal-host').click()
  await page.keyboard.type(text)
  await page.keyboard.press('Enter')
}

async function startShell(page: Page) {
  await page.getByRole('button', { name: 'Terminals', exact: true }).click()
  await openLaunch(page)
  await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
  await expect(page.getByRole('tab', { name: 'Shell 1' })).toBeVisible()
}

test.describe('moving a tab', () => {
  test('is done by dragging it before another one', async ({ page }) => {
    await openThree(page)
    await tab(page, 'New terminal').dragTo(tab(page, 'General settings'), {
      targetPosition: { x: 4, y: 10 },
    })
    await expect.poll(() => order(page)).toEqual(['Home', 'New terminal', 'General settings'])
  })

  test('is done by dragging it after another one, in its right half', async ({ page }) => {
    await openThree(page)
    await tab(page, 'General settings').dragTo(tab(page, 'New terminal'), {
      targetPosition: await rightHalf(page, 'New terminal'),
    })
    await expect.poll(() => order(page)).toEqual(['Home', 'New terminal', 'General settings'])
  })

  test('puts a tab last when it is dropped in the space after the last one', async ({ page }) => {
    await openThree(page)
    const box = await bar(page).boundingBox()
    await tab(page, 'General settings').dragTo(bar(page), {
      // In the empty space after the tabs, left of the Changes icon in the corner.
      targetPosition: { x: (box?.width ?? 800) - 80, y: 10 },
    })
    await expect.poll(() => order(page)).toEqual(['Home', 'New terminal', 'General settings'])
  })

  test('keeps the Home tab first: it is not dragged, and nothing is dropped before it', async ({
    page,
  }) => {
    await openThree(page)
    await tab(page, 'Home').dragTo(tab(page, 'New terminal'), {
      targetPosition: await rightHalf(page, 'New terminal'),
    })
    await expect.poll(() => order(page)).toEqual(['Home', 'General settings', 'New terminal'])
    await tab(page, 'New terminal').dragTo(tab(page, 'Home'), { targetPosition: { x: 4, y: 10 } })
    await expect.poll(() => order(page)).toEqual(['Home', 'New terminal', 'General settings'])
  })

  test('changes nothing when the tab is let go anywhere else', async ({ page }) => {
    await openThree(page)
    await tab(page, 'New terminal').dragTo(page.locator('.content'))
    expect(await order(page)).toEqual(['Home', 'General settings', 'New terminal'])
    // And the page that was showing is still the one that is.
    await expect(page.getByRole('tab', { name: 'New terminal' })).toHaveAttribute(
      'aria-selected',
      'true',
    )
  })

  test('is done from the keyboard with Alt and an arrow, and not for the Home tab', async ({
    page,
  }) => {
    await openThree(page)
    await page.getByRole('tab', { name: 'New terminal', exact: true }).press('Alt+ArrowLeft')
    await expect.poll(() => order(page)).toEqual(['Home', 'New terminal', 'General settings'])
    await page.getByRole('tab', { name: 'New terminal', exact: true }).press('Alt+ArrowLeft')
    expect(await order(page)).toEqual(['Home', 'New terminal', 'General settings'])
    await page.getByRole('tab', { name: 'Home', exact: true }).press('Alt+ArrowRight')
    expect(await order(page)).toEqual(['Home', 'New terminal', 'General settings'])
  })

  test('keeps the page that was showing', async ({ page }) => {
    await openThree(page)
    await tab(page, 'General settings').dragTo(tab(page, 'New terminal'), {
      targetPosition: await rightHalf(page, 'New terminal'),
    })
    await expect.poll(() => order(page)).toEqual(['Home', 'New terminal', 'General settings'])
    await expect(page.getByRole('tab', { name: 'New terminal' })).toHaveAttribute(
      'aria-selected',
      'true',
    )
  })

  test('keeps the Home tab, which has no close button and is not closed by the middle button', async ({
    page,
  }) => {
    await openThree(page)
    await expect(page.getByRole('button', { name: 'Close Home' })).toHaveCount(0)
    await expect(bar(page).getByRole('button', { name: /^Close / })).toHaveCount(2)
    await tab(page, 'Home').click({ button: 'middle' })
    await expect(tab(page, 'Home')).toBeVisible()
    await expect(page.getByRole('alertdialog')).toHaveCount(0)
    expect(await order(page)).toEqual(['Home', 'General settings', 'New terminal'])
  })

  test('shows the Home page when every other tab is closed', async ({ page }) => {
    await openThree(page)
    await page.getByRole('button', { name: 'Close New terminal' }).click()
    await page.getByRole('button', { name: 'Close General settings' }).click()
    await expect.poll(() => order(page)).toEqual(['Home'])
    await expect(page.getByRole('heading', { level: 1, name: 'Home' })).toBeVisible()
    await expect(page.getByRole('tab', { name: 'Home' })).toHaveAttribute('aria-selected', 'true')
  })
})

test.describe('closing a tab with the middle button', () => {
  test('closes a page that has nothing going on at once', async ({ page }) => {
    await openThree(page)
    await tab(page, 'General settings').click({ button: 'middle' })
    await expect.poll(() => order(page)).toEqual(['Home', 'New terminal'])
    await expect(page.getByRole('alertdialog')).toHaveCount(0)
  })

  test('asks first for the terminals page while a session is running', async ({ page }) => {
    await page.goto('/')
    await startShell(page)
    await tab(page, 'Terminals').click({ button: 'middle' })
    const question = page.getByRole('alertdialog', { name: 'Close Terminals?' })
    await expect(question).toContainText(
      'One session is still running, and closing the tab ends it.',
    )
    // Nothing has closed.
    await expect(tab(page, 'Terminals')).toBeVisible()

    await question.getByRole('button', { name: 'Keep it open' }).click()
    await expect(question).toHaveCount(0)
    await expect(tab(page, 'Terminals')).toBeVisible()

    await tab(page, 'Terminals').click({ button: 'middle' })
    await question.getByRole('button', { name: 'Close Terminals' }).click()
    await expect(tab(page, 'Terminals')).toHaveCount(0)
    await expect(question).toHaveCount(0)
  })

  test('is asked of the close button too, and Escape keeps the tab', async ({ page }) => {
    await page.goto('/')
    await startShell(page)
    await page.getByRole('button', { name: 'Close Terminals' }).click()
    const question = page.getByRole('alertdialog', { name: 'Close Terminals?' })
    await expect(question).toBeVisible()
    await page.keyboard.press('Escape')
    await expect(question).toHaveCount(0)
    await expect(tab(page, 'Terminals')).toBeVisible()
  })

  test('does not ask once the session has ended', async ({ page }) => {
    await page.goto('/')
    await startShell(page)
    await type(page, 'exit')
    await expect(page.getByText('The session ended.')).toBeVisible()
    await tab(page, 'Terminals').click({ button: 'middle' })
    await expect(tab(page, 'Terminals')).toHaveCount(0)
    await expect(page.getByRole('alertdialog')).toHaveCount(0)
  })

  test('counts the sessions that are running', async ({ page }) => {
    await page.goto('/')
    await startShell(page)
    await page.getByRole('tab', { name: 'New terminal' }).click()
    await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
    await expect(page.getByRole('tab', { name: 'Shell 2' })).toBeVisible()
    await tab(page, 'Terminals').click({ button: 'middle' })
    await expect(page.getByRole('alertdialog')).toContainText(
      '2 sessions are still running, and closing the tab ends them.',
    )
  })
})

test.describe('switching tabs from the keyboard', () => {
  const selected = (page: Page, name: string) =>
    expect(page.getByRole('tab', { name, exact: true })).toHaveAttribute('aria-selected', 'true')

  test('goes to Home with 0, to a tab by its number and to the last with 9', async ({ page }) => {
    await openThree(page)
    await page.keyboard.press('ControlOrMeta+Digit1')
    await selected(page, 'General settings')
    await page.keyboard.press('ControlOrMeta+Digit0')
    await selected(page, 'Home')
    await page.keyboard.press('ControlOrMeta+Digit9')
    await selected(page, 'New terminal')
    // A number past the tabs goes nowhere.
    await page.keyboard.press('ControlOrMeta+Digit5')
    await selected(page, 'New terminal')
  })

  test('goes to the tab before and after with Shift and a bracket, round from the ends', async ({
    page,
  }) => {
    await openThree(page)
    await page.keyboard.press('ControlOrMeta+Shift+BracketRight')
    await selected(page, 'Home')
    await page.keyboard.press('ControlOrMeta+Shift+BracketLeft')
    await selected(page, 'New terminal')
    await page.keyboard.press('ControlOrMeta+Shift+BracketLeft')
    await selected(page, 'General settings')
  })

  test('works while a terminal has the focus', async ({ page }) => {
    await page.goto('/')
    await startShell(page)
    await page.locator('.terminal-view:not([hidden]) .terminal-host').click()
    await page.keyboard.press('ControlOrMeta+Digit0')
    await selected(page, 'Home')
  })

  test("names each tab's digit in its tooltip", async ({ page }) => {
    await openThree(page)
    await expect(page.getByRole('tab', { name: 'Home', exact: true })).toHaveAttribute(
      'title',
      /^Home \((⌘|Ctrl\+)0\)$/,
    )
    await expect(page.getByRole('tab', { name: 'New terminal', exact: true })).toHaveAttribute(
      'title',
      /^New terminal \((⌘|Ctrl\+)2\)$/,
    )
  })
})

test('asks first for the page of a run that is going on, and says it goes on', async ({ page }) => {
  // The step takes a while, so that the run is still going when its tab is closed.
  const answers = readFileSync(world().script, 'utf8')
  const slow = JSON.parse(answers) as Record<string, { delay_seconds: number }[]>
  slow.Work = [{ ...(slow.Work?.[0] ?? { delay_seconds: 0 }), delay_seconds: 6 }]
  writeFileSync(world().script, JSON.stringify(slow))
  try {
    await startRunWithoutTerminal(page, 'Fixture_Run')
    // The tab of the run is the one showing, and is found by its name when it is not.
    const name = await page.locator('.tabbar .tab[data-selected="true"] [role="tab"]').innerText()
    const run = tab(page, name)

    await run.click({ button: 'middle' })
    const question = page.getByRole('alertdialog')
    await expect(question).toContainText(
      'This run is still going. Closing the tab does not stop it.',
    )
    await question.getByRole('button', { name: 'Keep it open' }).click()
    await expect(run).toBeVisible()

    // Once it has finished nothing is asked.
    // In the page of the run, and not the badges of the finished ones in the panel beside it.
    await expect(showingPage(page).getByText('completed', { exact: true }).first()).toBeVisible({
      timeout: 30_000,
    })
    await run.click({ button: 'middle' })
    await expect(run).toHaveCount(0)
    await expect(page.getByRole('alertdialog')).toHaveCount(0)
  } finally {
    writeFileSync(world().script, answers)
  }
})

test.describe('a page that is not showing', () => {
  // The Vault settings page, which has a form, in a window too low to show all of it.
  async function openVaultSettings(page: Page) {
    await page.setViewportSize({ width: 1100, height: 320 })
    await page.goto('/')
    await page.getByRole('button', { name: 'Settings', exact: true }).click()
    await page
      .locator('.settings-item')
      .filter({ hasText: /^Vault/ })
      .click()
    await expect(page.getByRole('tab', { name: 'Vault settings', exact: true })).toBeVisible()
  }

  const field = (page: Page) => page.getByLabel('SYNAPSE_VAULT_PUSH_EVERY')

  test('keeps what was typed and its scroll while another tab shows', async ({ page }) => {
    await openVaultSettings(page)
    // A value that is refused, so that nothing is written to the settings file.
    await field(page).fill('many')
    const scrolled = await showingPage(page).evaluate((slot) => {
      slot.scrollTop = 60
      return { room: slot.scrollHeight - slot.clientHeight, top: slot.scrollTop }
    })
    expect(scrolled.room).toBeGreaterThan(0)
    expect(scrolled.top).toBeGreaterThan(0)

    await page.getByRole('tab', { name: 'Home', exact: true }).click()
    await expect(page.getByRole('heading', { level: 1, name: 'Home' })).toBeVisible()
    await expect(field(page)).toBeHidden()

    await page.getByRole('tab', { name: 'Vault settings', exact: true }).click()
    await expect(field(page)).toHaveValue('many')
    expect(await showingPage(page).evaluate((slot) => slot.scrollTop)).toBe(scrolled.top)
  })

  test('is dropped with its tab, and the page opened again is as it was at first', async ({
    page,
  }) => {
    await openVaultSettings(page)
    await field(page).fill('many')
    await page.getByRole('tab', { name: 'Home', exact: true }).click()

    await page.getByRole('button', { name: 'Close Vault settings' }).click()
    await expect(page.getByRole('tab', { name: 'Vault settings', exact: true })).toHaveCount(0)
    // Nothing of it is left mounted.
    await expect(page.locator('.page-slot')).toHaveCount(1)

    await page
      .locator('.settings-item')
      .filter({ hasText: /^Vault/ })
      .click()
    await expect(field(page)).toHaveValue('7')
  })
})
