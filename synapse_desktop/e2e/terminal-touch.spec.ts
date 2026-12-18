import { expect, test, type Page } from './fixtures.ts'
import { launchCard, openLaunch, world } from './helpers.ts'

// A touch screen, as on an iPad.
test.use({ hasTouch: true })

const screen = (page: Page) => page.locator('.terminal-view:not([hidden]) .terminal-host')

// One finger moved from fromY to toY over the terminal, in ten steps, then lifted.
async function swipe(page: Page, fromY: number, toY: number) {
  const box = await screen(page).boundingBox()
  if (box === null) throw new Error('the terminal is not on the page')
  await page.evaluate(
    ({ x, from, to }) => {
      const target = document.elementFromPoint(x, from)
      if (target === null) throw new Error('nothing under the finger')
      const at = (y: number) => new Touch({ identifier: 1, target, clientX: x, clientY: y })
      const fire = (type: string, y: number, down: boolean) =>
        target.dispatchEvent(
          new TouchEvent(type, {
            touches: down ? [at(y)] : [],
            changedTouches: [at(y)],
            bubbles: true,
            cancelable: true,
          }),
        )
      fire('touchstart', from, true)
      for (let step = 1; step <= 10; step++)
        fire('touchmove', from + ((to - from) * step) / 10, true)
      fire('touchend', to, false)
    },
    { x: box.x + box.width / 2, from: fromY, to: toY },
  )
}

test('a finger scrolls the terminal back through its history and down again', async ({ page }) => {
  await page.goto('/')
  await openLaunch(page)
  await page.getByLabel('Start in').fill(world().root)
  await launchCard(page, 'Shell').getByRole('button', { name: 'New shell' }).click()
  await screen(page).click()
  await page.keyboard.type(`for i in $(seq 1 300); do printf 'line-%03d\\n' "$i"; done`)
  await page.keyboard.press('Enter')
  await expect(screen(page)).toContainText('line-300')
  await expect(screen(page)).not.toContainText('line-100')

  // A finger moving down shows older lines, as on any touch screen.
  const box = await screen(page).boundingBox()
  if (box === null) throw new Error('the terminal is not on the page')
  await swipe(page, box.y + 40, box.y + box.height - 40)
  await expect(screen(page)).not.toContainText('line-300')

  // Moving up comes back to the newest lines.
  for (let i = 0; i < 6; i++) await swipe(page, box.y + box.height - 40, box.y + 40)
  await expect(screen(page)).toContainText('line-300')
})
