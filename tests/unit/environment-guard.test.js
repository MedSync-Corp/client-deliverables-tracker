import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import { EnvironmentBoundaryError, assertStagingManifest } from '../../lib/environment-guard.js';

const root = new URL('../../', import.meta.url);
const load = async (name) => JSON.parse(await readFile(new URL(name, root), 'utf8'));

test('accepts the exact synthetic staging manifest', async () => {
  const manifest = await load('config/staging-manifest.test.json');
  const denylist = await load('config/production-denylist.json');
  assert.equal(assertStagingManifest(manifest, {
    currentOrigin: 'http://127.0.0.1:4173', denylist,
  }).environment, 'staging');
});

for (const [name, mutate, code] of [
  ['production project', (m, d) => Object.assign(m, { projectRef: d.projectRefs[0], supabaseUrl: d.origins[0], authIssuer: `${d.origins[0]}/auth/v1` }), 'PRODUCTION_PROJECT_DENIED'],
  ['production origin', (m, d) => Object.assign(m, { allowedOrigin: d.origins[1] }), 'PRODUCTION_ORIGIN_DENIED'],
  ['writer enablement', (m) => Object.assign(m, { writersEnabled: true }), 'WRITERS_MUST_BE_DISABLED'],
  ['real data mode', (m) => Object.assign(m, { syntheticOnly: false }), 'SYNTHETIC_ONLY_REQUIRED'],
  ['origin mismatch', () => {}, 'ORIGIN_MISMATCH'],
]) {
  test(`rejects ${name}`, async () => {
    const manifest = await load('config/staging-manifest.test.json');
    const denylist = await load('config/production-denylist.json');
    mutate(manifest, denylist);
    assert.throws(() => assertStagingManifest(manifest, {
      currentOrigin: name === 'origin mismatch' ? 'https://wrong.example' : manifest.allowedOrigin,
      denylist,
    }), (error) => error instanceof EnvironmentBoundaryError && error.code === code);
  });
}

test('rejects added manifest keys', async () => {
  const manifest = await load('config/staging-manifest.test.json');
  assert.throws(() => assertStagingManifest({ ...manifest, surprise: true }),
    (error) => error.code === 'MANIFEST_SHAPE_INVALID');
});
