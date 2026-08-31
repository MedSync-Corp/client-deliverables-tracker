import assert from 'node:assert/strict';
import { readFile, readdir } from 'node:fs/promises';
import test from 'node:test';

const migrations = new URL('../../supabase/migrations/', import.meta.url);

test('migration ledger is ordered, delete-free, and contains no production repair', async () => {
  const names = (await readdir(migrations)).sort();
  assert.deepEqual(names, [
    '20260831000000_synthetic_baseline.sql',
    '20260831001000_authoritative_roles_and_receipts.sql',
    '20260831002000_transactional_operations.sql',
    '20260831003000_transactional_rollout_and_reset.sql',
  ]);
  const body = (await Promise.all(names.map((name) => readFile(new URL(name, migrations), 'utf8')))).join('\n');
  assert.doesNotMatch(body, /clients_backup_|inspwdgteuhqscoimroo|Texas Alliance|TAMG/);
  assert.doesNotMatch(body, /drop\s+(table|column|type)/i);
  assert.match(body, /current_app_role_v1/);
  const roleBody = body.match(/function public\.current_app_role_v1\(\)[\s\S]*?\$\$;/)?.[0] || '';
  assert.doesNotMatch(roleBody, /auth\.jwt\(\)|user_role['"]|user_role\s*claim/i);
});

test('all required transactions and safety guards are versioned', async () => {
  const body = (await Promise.all((await readdir(migrations)).map((name) =>
    readFile(new URL(name, migrations), 'utf8')))).join('\n');
  for (const functionName of [
    'save_client_v1', 'set_weekly_commitment_v1', 'set_client_status_v1',
    'create_rollout_plan_v1', 'confirm_rollout_week_v1', 'reopen_rollout_week_v1',
  ]) assert.match(body, new RegExp(`function public\\.${functionName}\\(`));
  assert.match(body, /IDEMPOTENCY_KEY_CONFLICT/);
  assert.match(body, /for update/);
  assert.match(body, /STAGING_RESET_TARGET_DENIED/);
  assert.match(body, /pg_has_role\(session_user, 'dd_staging_reset', 'member'\)/);
});

test('synthetic seed contains no real domain, origin, or production identifier', async () => {
  const seed = await readFile(new URL('../../supabase/seed.sql', import.meta.url), 'utf8');
  assert.match(seed, /synthetic\.example\.invalid/);
  assert.doesNotMatch(seed, /medsyncorp\.com|supabase\.co|inspwdgteuhqscoimroo/);
});
