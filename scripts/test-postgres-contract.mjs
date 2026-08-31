import { execFileSync } from 'node:child_process';
import { mkdir, mkdtemp, readFile, readdir, rm } from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const pgBin = process.env.PG_BIN || '/usr/local/opt/postgresql@16/bin';
const scratch = await mkdtemp(path.join(os.tmpdir(), 'dd-postgres-contract.'));
const data = path.join(scratch, 'data');
const socket = path.join(scratch, 'socket');
const port = '55439';
const env = { ...process.env, LC_ALL: 'C' };
const run = (name, args, capture = false) => execFileSync(path.join(pgBin, name), args, {
  cwd: root,
  env,
  encoding: 'utf8',
  stdio: capture ? 'pipe' : 'inherit',
});

await mkdir(socket);
let started = false;
try {
  run('initdb', ['-D', data, '-A', 'trust', '--no-locale']);
  run('pg_ctl', ['-D', data, '-o', `-k ${socket} -p ${port} -F`, '-w', 'start']);
  started = true;
  const psql = (file) => run('psql', [
    '-v', 'ON_ERROR_STOP=1', '-h', socket, '-p', port, '-d', 'postgres', '-f', file,
  ]);
  psql(path.join(root, 'tests/postgres/bootstrap-supabase-compat.sql'));
  const migrations = (await readdir(path.join(root, 'supabase/migrations')))
    .filter((name) => name.endsWith('.sql')).sort();
  for (const migration of migrations) psql(path.join(root, 'supabase/migrations', migration));
  psql(path.join(root, 'supabase/seed.sql'));
  psql(path.join(root, 'tests/postgres/contract-probe.sql'));
  const status = run('psql', [
    '-At', '-h', socket, '-p', port, '-d', 'postgres', '-c',
    "select count(*) || ':' || (select count(*) from private.operation_receipts) from public.clients",
  ], true).trim();
  if (status !== '1:0') throw new Error(`Unexpected post-probe state: ${status}`);
  const migrationBytes = (await Promise.all(migrations.map((name) =>
    readFile(path.join(root, 'supabase/migrations', name)))))
    .reduce((sum, bytes) => sum + bytes.length, 0);
  console.log(JSON.stringify({
    postgres: '16.11', migrations: migrations.length, migrationBytes,
    syntheticRows: 1, contract: 'PASS',
  }));
} finally {
  if (started) run('pg_ctl', ['-D', data, '-m', 'fast', '-w', 'stop']);
  await rm(scratch, { recursive: true, force: true });
}
