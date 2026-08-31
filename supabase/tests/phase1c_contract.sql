begin;
select plan(22);

select has_table('public', 'clients', 'clients exists');
select has_table('private', 'operation_receipts', 'immutable operation evidence exists');
select has_table('private', 'environment_guard', 'staging reset guard exists');
select has_function('public', 'current_app_role_v1', array[]::text[], 'table-authoritative role RPC exists');
select has_function('public', 'save_client_v1', 'atomic client RPC exists');
select has_function('public', 'set_weekly_commitment_v1', 'atomic commitment RPC exists');
select has_function('public', 'set_client_status_v1', 'atomic status RPC exists');
select has_function('public', 'create_rollout_plan_v1', 'atomic rollout RPC exists');
select has_function('public', 'confirm_rollout_week_v1', 'atomic confirmation RPC exists');
select has_function('public', 'reopen_rollout_week_v1', 'atomic reopen RPC exists');
select has_index('public', 'weekly_commitments', 'weekly_commitments_one_active_per_client', 'one active commitment is enforced');
select has_index('public', 'rollout_plans', 'rollout_plans_one_active_per_client', 'one active rollout is enforced');
select is((select environment from private.environment_guard where singleton), 'staging', 'reset target is staging');
select ok((select synthetic_only from private.environment_guard where singleton), 'reset target is synthetic-only');
select is((select count(*) from public.clients)::bigint, 1::bigint, 'seed contains one synthetic client');

set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000011', true);
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000011","email":"admin@synthetic.example.invalid","role":"authenticated"}', true);

select is(public.current_app_role_v1()::text, 'admin', 'role is resolved from the table');
select throws_ok(
  $$ insert into public.clients (name) values ('Direct write must fail') $$,
  '42501', null, 'browser direct client write is denied'
);

select is(
  (public.set_client_status_v1(
    '00000000-0000-0000-0000-000000000201',
    '00000000-0000-0000-0000-000000000101',
    'paused_client', null, null
  )->>'status'),
  'APPLIED', 'status RPC applies atomically'
);
select is(
  (public.set_client_status_v1(
    '00000000-0000-0000-0000-000000000201',
    '00000000-0000-0000-0000-000000000101',
    'paused_client', null, null
  )->>'status'),
  'APPLIED', 'exact replay returns the immutable result'
);
select throws_ok(
  $$ select public.set_client_status_v1(
    '00000000-0000-0000-0000-000000000201',
    '00000000-0000-0000-0000-000000000101',
    'active', null, '2026-08-31'
  ) $$,
  '23505', 'IDEMPOTENCY_KEY_CONFLICT', 'same key with a different request is rejected'
);
select results_eq(
  $$ select status, paused, pause_reason, completed from public.clients where id = '00000000-0000-0000-0000-000000000101' $$,
  $$ values ('paused_client'::text, true, 'client'::text, false) $$,
  'canonical and legacy status fields change together'
);
select is(
  (select count(*) from private.operation_receipts where completed_at is not null)::bigint,
  1::bigint, 'one completed receipt exists after replay'
);

reset role;
select * from finish();
rollback;
