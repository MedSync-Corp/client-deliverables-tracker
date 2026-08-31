import { createHash } from 'node:crypto';
import { readFile, readdir, stat } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const dist = path.join(root, 'dist');
const denylist = JSON.parse(await readFile(path.join(root, 'config/production-denylist.json'), 'utf8'));
const ledger = JSON.parse(await readFile(path.join(dist, 'artifact-ledger.json'), 'utf8'));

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

const actual = (await files(dist)).filter((name) => name !== 'artifact-ledger.json');
if (JSON.stringify(actual) !== JSON.stringify(Object.keys(ledger.files).sort())) throw new Error('Artifact file inventory drift.');

const forbidden = [...denylist.projectRefs, ...denylist.origins];
for (const relative of actual) {
  const bytes = await readFile(path.join(dist, relative));
  const digest = createHash('sha256').update(bytes).digest('hex');
  if (digest !== ledger.files[relative]) throw new Error(`Artifact digest mismatch: ${relative}`);
  const body = bytes.toString('utf8');
  for (const token of forbidden) if (body.includes(token)) throw new Error(`Production token in artifact: ${relative}`);
  if (body.includes('cdn.tailwindcss.com')) throw new Error(`Unpinned Tailwind runtime in artifact: ${relative}`);
  if (/service_role|SUPABASE_SERVICE_ROLE|DATABASE_URL|DIRECT_URL/.test(body)) throw new Error(`Secret capability in artifact: ${relative}`);
}

const environmentModule = await readFile(path.join(dist, 'environment-manifest.js'), 'utf8');
if (!environmentModule.includes('"environment": "staging"') || !environmentModule.includes('"syntheticOnly": true') || !environmentModule.includes('"writersEnabled": false')) {
  throw new Error('Artifact staging invariants missing.');
}
console.log(JSON.stringify({ releaseSha: ledger.releaseSha, fileCount: actual.length, productionTokens: 0, secretCapabilities: 0 }));
