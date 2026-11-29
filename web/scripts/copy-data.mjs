// Copies the ski data into public/data so the web planner serves the same network as the iPhone app.
// The real dataset comes from the "Refresh ski data" workflow; the demo resort is always included
// so the planner still works (with a notice) before that has run.
import { copyFileSync, existsSync, mkdirSync, rmSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const web = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const repo = resolve(web, '..');
const out = resolve(web, 'public', 'data');
mkdirSync(out, { recursive: true });

const real = resolve(repo, 'App', 'Resources', 'SkiData', 'dolomites.json');
const demo = resolve(repo, 'Packages', 'SkiCore', 'Tests', 'SkiCoreTests', 'Fixtures', 'testberg.json');
copyFileSync(demo, resolve(out, 'demo.json'));
if (existsSync(real) && !process.env.DOLO_DEMO_ONLY) {
  copyFileSync(real, resolve(out, 'dolomites.json'));
  console.log('Ski data: Dolomites dataset copied.');
} else {
  rmSync(resolve(out, 'dolomites.json'), { force: true });
  console.log('Ski data: no Dolomites dataset yet, the planner will run on the demo resort.');
}
