import { expect, test, type Page } from '@playwright/test';

// Runs against the demo resort (Testberg) that every build includes.

async function pick(page: Page, query: string, button: 'Start here' | 'Add stop') {
  await page.getByRole('button', { name: 'Find a lift or run' }).click();
  await page.getByLabel('Lift or run name or number').fill(query);
  await page.getByRole('button', { name: new RegExp(`^${query}`) }).first().click();
  await page.getByRole('region', { name: `Selected: ${query}` }).getByRole('button', { name: button }).click();
}

async function shot(page: Page, name: string) {
  await page.waitForTimeout(600);
  await page.screenshot({ path: `test-results/screens/${test.info().project.name}-${name}.png` });
}

test('plans, shares and reopens a route', async ({ page }) => {
  await page.goto('./');
  await expect(page.getByText(/Demo data/)).toBeVisible();
  await expect(page.locator('canvas.maplibregl-canvas')).toBeVisible();
  await shot(page, '1-start');

  await pick(page, 'Valley Gondola', 'Start here');
  await pick(page, 'Upper Chair', 'Add stop');
  await page.getByRole('button', { name: /Return to start/ }).click();

  const steps = page.getByRole('list', { name: 'Steps' });
  await expect(steps.getByText('Ride Valley Gondola (gondola)')).toBeVisible();
  await expect(steps.getByText('Ski Panorama (red)')).toBeVisible();
  await expect(steps.getByText('Ride Upper Chair (chairlift)')).toBeVisible();
  await expect(steps.getByText('Ski Valley Run (red)')).toBeVisible();
  if (test.info().project.name === 'phone') await page.getByRole('button', { name: 'Show route details' }).click();
  await shot(page, '2-route');

  // The address always holds the plan, so reloading (or sharing it) restores it.
  await expect(page).toHaveURL(/#r=[\w-]+/);
  await page.reload();
  await expect(page.getByText('Route opened from link')).toBeVisible();
  await expect(page.getByRole('list', { name: 'Steps' }).getByText('Ride Upper Chair (chairlift)')).toBeVisible();

  // Blue only: the red runs are no longer allowed, the planner explains and offers a fix.
  await page.getByRole('group', { name: 'Hardest runs' }).getByRole('button', { name: 'Blue' }).click();
  await expect(page.getByRole('alert')).toContainText('No connection to stop 2');
  await page.getByRole('button', { name: 'Allow harder runs' }).click();
  await expect(page.getByRole('alert')).toHaveCount(0);

  await page.getByRole('button', { name: 'Share' }).click();
  await expect(page.getByRole('link', { name: 'Open in the iPhone app' })).toHaveAttribute('href', /^doloroutes:\/\/route\?r=/);
  await shot(page, '3-share');
  await page.keyboard.press('Escape');

  await page.getByRole('button', { name: 'Save', exact: true }).click();
  await page.getByLabel('Route name').fill('Testberg loop');
  await page.getByRole('button', { name: 'Save', exact: true }).last().click();
  await expect(page.getByText('Saved “Testberg loop”')).toBeVisible();
  await page.getByRole('button', { name: 'Saved routes' }).first().click();
  await expect(page.getByRole('dialog').getByText('Testberg loop')).toBeVisible();
});

test('selects lifts by tapping the map', async ({ page }) => {
  await page.goto('./');
  await expect(page.locator('canvas.maplibregl-canvas')).toBeVisible();
  // Wait for our layers, then tap the middle of the Valley Gondola.
  await page.waitForFunction(() => {
    const w = window as unknown as { __dolo?: { map: { getLayer(id: string): unknown; loaded(): boolean } } };
    return Boolean(w.__dolo?.map.getLayer('dolo-lifts')) && w.__dolo!.map.loaded();
  });
  const point = await page.evaluate(() => {
    const w = window as unknown as { __dolo: { map: { project(c: [number, number]): { x: number; y: number }; jumpTo(o: object): void } } };
    w.__dolo.map.jumpTo({ center: [11.805, 46.504], zoom: 15 });
    return w.__dolo.map.project([11.805, 46.504]);
  });
  await page.waitForTimeout(800);
  const box = (await page.locator('.map').boundingBox())!;
  await page.mouse.click(box.x + point.x, box.y + point.y);
  await expect(page.getByRole('region', { name: 'Selected: Valley Gondola' })).toBeVisible();
  await shot(page, '4-tap');
});

test('keeps working offline after the first visit', async ({ page, context, browserName }) => {
  test.skip(browserName !== 'chromium');
  await page.goto('./');
  await expect(page.getByText(/Demo data/)).toBeVisible();
  await page.evaluate(async () => {
    await navigator.serviceWorker.ready;
  });
  await page.reload(); // now controlled by the service worker
  await expect(page.getByText(/Demo data/)).toBeVisible();
  await context.setOffline(true);
  await page.reload();
  await expect(page.getByRole('heading', { name: 'Plan a ski day' })).toBeVisible();
  await pick(page, 'Valley Gondola', 'Start here');
  await expect(page.getByText('Add another stop')).toBeVisible();
  await context.setOffline(false);
});
