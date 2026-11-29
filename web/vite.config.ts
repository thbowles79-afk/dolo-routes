import react from '@vitejs/plugin-react';
import { createHash } from 'node:crypto';
import { readdirSync, readFileSync, statSync, writeFileSync } from 'node:fs';
import { join, relative, resolve } from 'node:path';
import { defineConfig, type Plugin } from 'vite';

function listFiles(dir: string): string[] {
  return readdirSync(dir).flatMap((name) => {
    const path = join(dir, name);
    return statSync(path).isDirectory() ? listFiles(path) : [path];
  });
}

/**
 * Writes dist/sw.js after the build: precaches every built file (app shell, fonts, ski data)
 * and versions the cache by content hash, so a new deploy replaces the old offline copy.
 */
function serviceWorker(): Plugin {
  let outDir = 'dist';
  return {
    name: 'dolo-service-worker',
    apply: 'build',
    configResolved(config) {
      outDir = resolve(config.root, config.build.outDir);
    },
    closeBundle() {
      const files = listFiles(outDir)
        .map((f) => relative(outDir, f).split('\\').join('/'))
        .filter((f) => f !== 'sw.js' && !f.endsWith('.map'))
        .sort();
      const hash = createHash('sha256');
      for (const f of files) hash.update(f).update(readFileSync(join(outDir, f)));
      const template = readFileSync(resolve(import.meta.dirname, 'scripts/sw-template.js'), 'utf8');
      const precache = ['./', ...files.map((f) => `./${f}`)];
      writeFileSync(
        join(outDir, 'sw.js'),
        template.replace('__VERSION__', hash.digest('hex').slice(0, 12)).replace('__PRECACHE__', JSON.stringify(precache)),
      );
    },
  };
}

export default defineConfig({
  // Relative base: works on GitHub Pages (/repo/), Cloudflare Pages (/) or any sub-folder.
  base: './',
  plugins: [react(), serviceWorker()],
  build: {
    chunkSizeWarningLimit: 1500,
    sourcemap: true,
  },
});
