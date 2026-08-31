import { execFileSync } from 'node:child_process';
import { readFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const denylistPath = 'config/production-denylist.json';
const denylist = JSON.parse(await readFile(path.join(root, denylistPath), 'utf8'));
const tracked = execFileSync('git', ['ls-files', '--cached', '--others', '--exclude-standard'], {
  cwd: root, encoding: 'utf8',
}).trim().split('\n').filter(Boolean);
const allowed = new Set([denylistPath, 'tests/unit/environment-guard.test.js', 'scripts/verify-artifact.mjs']);
const forbidden = [...denylist.projectRefs, ...denylist.origins];
const findings = [];
const runtimeFiles = tracked.filter((relative) =>
  /\.(html|js)$/.test(relative) &&
  !relative.startsWith('tests/') &&
  !relative.startsWith('scripts/') &&
  !relative.startsWith('migrations/'));

for (const relative of runtimeFiles) {
  if (allowed.has(relative)) continue;
  const body = await readFile(path.join(root, relative), 'utf8').catch(() => '');
  for (const token of forbidden) if (body.includes(token)) findings.push({ relative, token });
  if (/service_role|SUPABASE_SERVICE_ROLE|DATABASE_URL|DIRECT_URL/.test(body)) findings.push({ relative, token: 'secret-capability-name' });
}

if (findings.length) throw new Error(`Source boundary failed: ${JSON.stringify(findings)}`);
console.log(JSON.stringify({ trackedFiles: tracked.length, runtimeFiles: runtimeFiles.length, productionTokensOutsideAuthority: 0, secretCapabilities: 0 }));
