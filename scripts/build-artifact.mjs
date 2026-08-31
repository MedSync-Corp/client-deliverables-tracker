import { build } from 'esbuild';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { cp, mkdir, readFile, readdir, rm, stat, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { assertStagingManifest } from '../lib/environment-guard.js';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const dist = path.join(root, 'dist');
const denylist = JSON.parse(await readFile(path.join(root, 'config/production-denylist.json'), 'utf8'));
const manifestJson = process.env.DD_ENVIRONMENT_MANIFEST_JSON;
const manifestFile = process.env.DD_ENVIRONMENT_MANIFEST;
if (manifestJson && manifestFile) {
  throw new Error('Provide exactly one DD environment manifest source.');
}
const manifestPath = path.resolve(root, manifestFile || 'config/staging-manifest.template.json');
const sourceManifest = manifestJson
  ? JSON.parse(manifestJson)
  : JSON.parse(await readFile(manifestPath, 'utf8'));
const manifestSource = manifestJson ? 'DD_ENVIRONMENT_MANIFEST_JSON' : path.relative(root, manifestPath);
const releaseSha = execFileSync('git', ['rev-parse', 'HEAD'], { cwd: root, encoding: 'utf8' }).trim();
const manifest = assertStagingManifest({ ...sourceManifest, releaseSha }, { denylist });

await rm(dist, { recursive: true, force: true });
await mkdir(path.join(dist, 'lib'), { recursive: true });
await mkdir(path.join(dist, 'vendor'), { recursive: true });

const rootAssets = (await readdir(root)).filter((name) =>
  /\.(html|js|css|svg)$/.test(name) && !['eslint.config.js', 'playwright.config.js', 'tailwind.config.js'].includes(name));

for (const name of rootAssets) {
  if (name === 'environment-manifest.js') continue;
  const source = path.join(root, name);
  const target = path.join(dist, name);
  if (name.endsWith('.html')) {
    let html = await readFile(source, 'utf8');
    html = html.replace(/\s*<script src="https:\/\/cdn\.tailwindcss\.com"><\/script>/g, '');
    if (!html.includes('./tailwind.css')) {
      html = html.replace('</head>', '  <link rel="stylesheet" href="./tailwind.css">\n</head>');
    }
    await writeFile(target, html);
  } else {
    await cp(source, target);
  }
}

await cp(path.join(root, 'lib/environment-guard.js'), path.join(dist, 'lib/environment-guard.js'));
await writeFile(path.join(dist, 'environment-manifest.js'),
  `export const ENVIRONMENT_MANIFEST = Object.freeze(${JSON.stringify(manifest, null, 2)});\n`);

await build({
  entryPoints: [path.join(root, 'scripts/vendor-supabase-entry.mjs')],
  outfile: path.join(dist, 'vendor/supabase-client.js'),
  bundle: true,
  format: 'esm',
  platform: 'browser',
  target: ['es2022'],
  minify: true,
  sourcemap: false,
  legalComments: 'none',
});

execFileSync(path.join(root, 'node_modules/.bin/tailwindcss'),
  ['-c', 'tailwind.config.js', '-i', 'styles/tailwind-input.css', '-o', 'dist/tailwind.css', '--minify'],
  { cwd: root, stdio: 'inherit' });

const csp = [
  "default-src 'self'",
  "base-uri 'self'",
  "object-src 'none'",
  "frame-ancestors 'none'",
  "form-action 'self'",
  "img-src 'self' data:",
  "font-src 'self' data:",
  "style-src 'self' 'unsafe-inline'",
  "script-src 'self' 'unsafe-inline' https://cdnjs.cloudflare.com https://cdn.jsdelivr.net https://cdn.sheetjs.com",
  `connect-src 'self' ${manifest.supabaseUrl}`,
].join('; ');

await writeFile(path.join(dist, 'vercel.json'), JSON.stringify({
  cleanUrls: false,
  headers: [{ source: '/(.*)', headers: [
    { key: 'Content-Security-Policy', value: csp },
    { key: 'Referrer-Policy', value: 'no-referrer' },
    { key: 'X-Content-Type-Options', value: 'nosniff' },
    { key: 'X-Frame-Options', value: 'DENY' },
    { key: 'Cache-Control', value: 'no-store' },
  ] }],
}, null, 2) + '\n');

async function files(dir, prefix = '') {
  const result = [];
  for (const name of (await readdir(dir)).sort()) {
    const absolute = path.join(dir, name);
    const relative = path.posix.join(prefix, name);
    if ((await stat(absolute)).isDirectory()) result.push(...await files(absolute, relative));
    else result.push(relative);
  }
  return result;
}

const ledger = {};
for (const relative of await files(dist)) {
  if (relative === 'artifact-ledger.json') continue;
  ledger[relative] = createHash('sha256').update(await readFile(path.join(dist, relative))).digest('hex');
}
await writeFile(path.join(dist, 'artifact-ledger.json'), JSON.stringify({ releaseSha, files: ledger }, null, 2) + '\n');
console.log(JSON.stringify({ releaseSha, fileCount: Object.keys(ledger).length, manifest: manifestSource }));
