import { expect, test, type Page } from '@playwright/test';
import { readFileSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';

// Runs against the demo resort (Testberg) that every build includes.

async function pick(page: Page, query: string, button: 'Start here' | 'Add stop') {
  await page.getByRole('button', { name: 'Find a lift, run or place' }).click();
  await page.getByLabel('Lift, run, village, pass or hut').fill(query);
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

test('highlights a route step on the map', async ({ page }) => {
  await page.goto('./');
  await expect(page.getByText(/Demo data/)).toBeVisible();
  await page.waitForFunction(() => {
    const w = window as unknown as { __dolo?: { map: { getLayer(id: string): unknown } } };
    return Boolean(w.__dolo?.map.getLayer('dolo-step-glow'));
  });
  await pick(page, 'Valley Gondola', 'Start here');
  await pick(page, 'Upper Chair', 'Add stop');
  if (test.info().project.name === 'phone') await page.getByRole('button', { name: 'Show route details' }).click();

  const highlighted = () =>
    page.evaluate(async () => {
      const w = window as unknown as {
        __dolo: { map: { getSource(id: string): { getData(): Promise<GeoJSON.FeatureCollection> } } };
      };
      const data = await w.__dolo.map.getSource('dolo-step').getData();
      return data.features.map((f) => (f.geometry as GeoJSON.LineString).coordinates.length);
    });
  expect(await highlighted()).toEqual([]);

  const step = page.getByRole('list', { name: 'Steps' }).getByRole('button', { name: /Ride Upper Chair/ });
  await step.click();
  await expect(step).toHaveAttribute('aria-current', 'true');
  await expect.poll(highlighted).toEqual([expect.any(Number)]);
  await shot(page, '6-step');

  // Picking another step moves the highlight; changing the route clears it.
  const other = page.getByRole('list', { name: 'Steps' }).getByRole('button', { name: /Ride Valley Gondola/ });
  await other.click();
  await expect(other).toHaveAttribute('aria-current', 'true');
  await expect(step).not.toHaveAttribute('aria-current');
  await page.getByRole('button', { name: /Return to start/ }).click();
  await expect.poll(highlighted).toEqual([]);
});

test('uses ski buses only when turned on', async ({ page }) => {
  await page.goto('./');
  await expect(page.getByText(/Demo data/)).toBeVisible();
  await page.waitForFunction(() => {
    const w = window as unknown as { __dolo?: { map: { getLayer(id: string): unknown } } };
    return Boolean(w.__dolo?.map.getLayer('dolo-buses'));
  });
  const busLayer = () =>
    page.evaluate(() => {
      const w = window as unknown as { __dolo: { map: { getLayoutProperty(l: string, p: string): unknown } } };
      return w.__dolo.map.getLayoutProperty('dolo-buses', 'visibility');
    });

  await pick(page, 'Upper Chair', 'Start here');
  await pick(page, 'Valley Gondola', 'Add stop');
  // Blue only: the only way down from the Upper Chair is the shuttle, which is off by default.
  await page.getByRole('group', { name: 'Hardest runs' }).getByRole('button', { name: 'Blue' }).click();
  await expect(page.getByRole('alert')).toContainText('No connection to stop 2');
  expect(await busLayer()).toBe('none');

  await page.getByLabel('Use ski buses').check();
  await expect(page.getByRole('alert')).toHaveCount(0);
  const steps = page.getByRole('list', { name: 'Steps' });
  await expect(steps.getByText('Take Testberg shuttle to Testberg valley')).toBeVisible();
  await expect(steps.getByText(/about every 20 min · Free with the ski pass · check the timetable/)).toBeVisible();
  await expect.poll(busLayer).toBe('visible');
  // Ski buses travel in route links too.
  await expect(page).toHaveURL(/#r=[\w-]+/);
  await page.reload();
  await expect(page.getByRole('list', { name: 'Steps' }).getByText('Take Testberg shuttle to Testberg valley')).toBeVisible();
  if (test.info().project.name === 'phone') await page.getByRole('button', { name: 'Show route details' }).click();
  await steps.getByRole('button', { name: /Take Testberg shuttle/ }).click();
  await shot(page, '7-bus');
});

test('loads a ready-made tour as an editable route', async ({ page }) => {
  await page.goto('./');
  await expect(page.getByText(/Demo data/)).toBeVisible();
  const tours = page.getByRole('region', { name: 'Ready-made tours' });
  await tours.getByRole('button', { name: /Testberg loop/ }).click();
  await expect(page.getByRole('heading', { name: 'Testberg loop' })).toBeVisible();
  const steps = page.getByRole('list', { name: 'Steps' });
  await expect(steps.getByText('Ride Upper Chair (chairlift)')).toBeVisible();
  await expect(steps.getByText('Ski Valley Run (red)')).toBeVisible();
  // It's an ordinary route now: stops can be changed, and the tours list is gone until it's cleared.
  await expect(page.getByRole('button', { name: 'Move stop 3 up' })).toBeVisible();
  await expect(tours).toHaveCount(0);
  await shot(page, '8-tour');
});

test('finds a hut and plans a lunch stop there', async ({ page }) => {
  await page.goto('./');
  await expect(page.getByText(/Demo data/)).toBeVisible();
  await page.waitForFunction(() => {
    const w = window as unknown as { __dolo?: { map: { getLayer(id: string): unknown; loaded(): boolean } } };
    return Boolean(w.__dolo?.map.getLayer('dolo-places')) && w.__dolo!.map.loaded();
  });
  await pick(page, 'Valley Gondola', 'Start here');
  // The hut's German name finds it too.
  await page.getByRole('button', { name: 'Find a lift, run or place' }).click();
  await page.getByLabel('Lift, run, village, pass or hut').fill('testahütte');
  await shot(page, '9-search');
  await page.getByRole('button', { name: /^Baita Testa/ }).click();
  const card = page.getByRole('region', { name: 'Selected: Baita Testa' });
  await expect(card.getByText('Hut · Testberg')).toBeVisible();
  await card.getByRole('button', { name: 'Add stop' }).click();

  await expect(page.getByRole('region', { name: 'From Valley Gondola' }).getByText('Baita Testa')).toBeVisible();
  const steps = page.getByRole('list', { name: 'Steps' });
  await expect(steps.getByText('Ride Valley Gondola (gondola)')).toBeVisible();
  await expect(steps.getByText('Ski Panorama (red)')).toBeVisible();

  // Huts are on the map too: tapping one selects it.
  const point = await page.evaluate(() => {
    const w = window as unknown as { __dolo: { map: { project(c: [number, number]): { x: number; y: number }; jumpTo(o: object): void } } };
    w.__dolo.map.jumpTo({ center: [11.8201, 46.5150], zoom: 15.5 });
    return w.__dolo.map.project([11.82018, 46.51518]);
  });
  await page.waitForTimeout(800);
  const box = (await page.locator('.map').boundingBox())!;
  await page.mouse.click(box.x + point.x, box.y + point.y);
  await expect(page.getByRole('region', { name: 'Selected: Gipfelstube' })).toBeVisible();
  await shot(page, '9-hut');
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

test('switches to newer ski data after an update', async ({ page, browserName }) => {
  test.skip(browserName !== 'chromium');
  // Simulates a deploy by changing the built files the preview server is serving.
  const files = ['demo.json', 'version.json'].map((f) => resolve(import.meta.dirname, '../dist/data', f));
  const original = files.map((f) => readFileSync(f, 'utf8'));
  try {
    await page.goto('./');
    await expect(page.getByText(/Demo data/)).toBeVisible();
    await page.evaluate(async () => {
      await navigator.serviceWorker.ready;
    });
    await page.reload(); // controlled by the service worker, ski data saved for offline use
    await expect(page.getByText(/Demo data/)).toBeVisible();

    // New ski data under the same file names: a lift is renamed.
    const demo = JSON.parse(original[0]!);
    demo.dataVersion = '20990101T000000Z';
    for (const e of demo.edges) if (e.name === 'Valley Gondola') e.name = 'Valley Gondola 2099';
    writeFileSync(files[0]!, JSON.stringify(demo));
    writeFileSync(files[1]!, JSON.stringify({ dataVersion: demo.dataVersion }));

    // A planner left open finds out when its tab comes back into view...
    await page.evaluate(() => document.dispatchEvent(new Event('visibilitychange')));
    const banner = page.getByRole('status').filter({ hasText: 'Newer ski data is available.' });
    await expect(banner).toBeVisible();
    await shot(page, '5-update');

    // ...and a single reload uses the new data, not the copy saved for offline use.
    await banner.getByRole('button', { name: 'Reload' }).click();
    await pick(page, 'Valley Gondola 2099', 'Start here');
    await expect(banner).toBeHidden();
  } finally {
    files.forEach((f, i) => writeFileSync(f, original[i]!));
  }
});
