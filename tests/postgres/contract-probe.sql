do $$
begin
  if (select count(*) from public.clients) <> 1 then raise exception 'synthetic seed count mismatch'; end if;
  if exists (select 1 from public.clients where contact_email not like '%@synthetic.example.invalid') then
    raise exception 'non-synthetic fixture detected';
  end if;
  if (select environment from private.environment_guard where singleton) <> 'staging' then
    raise exception 'environment guard mismatch';
  end if;
  if not (select synthetic_only from private.environment_guard where singleton) then
    raise exception 'synthetic guard mismatch';
  end if;
end
$$;

begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000011', true);
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000011","email":"admin@synthetic.example.invalid","role":"authenticated"}', true);

do $$
declare
  v_first jsonb;
  v_replay jsonb;
  v_saved jsonb;
  v_imported jsonb;
  v_rollout jsonb;
  v_plan_id uuid;
  v_week_one uuid;
  v_week_two uuid;
begin
  if public.current_app_role_v1() <> 'admin'::public.app_role then raise exception 'table role lookup failed'; end if;
  begin
    insert into public.clients (name) values ('Direct write must fail');
    raise exception 'direct client write unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;

  v_first := public.set_client_status_v1(
    '00000000-0000-0000-0000-000000000201',
    '00000000-0000-0000-0000-000000000101', 'paused_client', null, null
  );
  v_replay := public.set_client_status_v1(
    '00000000-0000-0000-0000-000000000201',
    '00000000-0000-0000-0000-000000000101', 'paused_client', null, null
  );
  if v_first <> v_replay or v_first->>'status' <> 'APPLIED' then raise exception 'exact replay failed'; end if;
  begin
    perform public.set_client_status_v1(
      '00000000-0000-0000-0000-000000000201',
      '00000000-0000-0000-0000-000000000101', 'active', null, '2026-08-31'
    );
    raise exception 'conflicting replay unexpectedly succeeded';
  exception when unique_violation then
    if sqlerrm <> 'IDEMPOTENCY_KEY_CONFLICT' then raise; end if;
  end;
  if not exists (
    select 1 from public.clients
    where id = '00000000-0000-0000-0000-000000000101'
      and status = 'paused_client' and paused and pause_reason = 'client' and not completed
  ) then raise exception 'status dual-write mismatch'; end if;

  v_saved := public.save_client_v1(
    '00000000-0000-0000-0000-000000000202', null,
    '{"name":"Synthetic Atomic Client","acronym":"SAC","total_lives":25,"reported_lives":30,"first_roster_date":"2026-08-31","ehr_access":false,"is_test":true,"contact_name":"Synthetic","contact_email":"atomic@synthetic.example.invalid","instructions":"Synthetic only","sales_partner":"Synthetic Partner"}'::jsonb,
    '[{"line1":"2 Fixture Way","line2":"","city":"Testville","state":"MA","zip":"00000"}]'::jsonb,
    '[{"vendor":"Synthetic EMR","details":"No connection"}]'::jsonb,
    '{"weekly_qty":10,"start_week":"2026-08-31"}'::jsonb
  );
  if v_saved->>'status' <> 'APPLIED' then raise exception 'atomic client save failed'; end if;
  if (select count(*) from public.client_addresses where client_fk = (v_saved->>'clientId')::uuid) <> 1 then
    raise exception 'atomic address save failed';
  end if;

  v_imported := public.import_client_v1(
    '00000000-0000-0000-0000-000000000203', null, 'Synthetic Import Client', 'SIC',
    'Synthetic Partner', 44, '2026-08-31', false
  );
  perform public.set_client_deleted_v1(
    '00000000-0000-0000-0000-000000000204', (v_imported->>'clientId')::uuid, true
  );
  if not exists(select 1 from public.clients where id = (v_imported->>'clientId')::uuid and deleted_at is not null) then
    raise exception 'atomic client soft delete failed';
  end if;

  v_rollout := public.create_rollout_plan_v1(
    '00000000-0000-0000-0000-000000000205', (v_saved->>'clientId')::uuid,
    25, 5, 2, 10, '[10,10]'::jsonb, '2026-08-31', 'Synthetic rollout'
  );
  v_plan_id := (v_rollout->>'planId')::uuid;
  select id into v_week_one from public.rollout_weeks where plan_fk = v_plan_id and week_index = 1;
  select id into v_week_two from public.rollout_weeks where plan_fk = v_plan_id and week_index = 2;
  perform public.update_rollout_week_qty_v1(
    '00000000-0000-0000-0000-000000000206', v_week_one, 1, 10
  );
  perform public.confirm_rollout_week_v1(
    '00000000-0000-0000-0000-000000000207', v_plan_id, v_week_one, 1
  );
  if (public.confirm_rollout_week_v1(
    '00000000-0000-0000-0000-000000000207', v_plan_id, v_week_one, 1
  )->>'status') <> 'CONFIRMED' then raise exception 'rollout replay failed'; end if;
  perform public.confirm_rollout_week_v1(
    '00000000-0000-0000-0000-000000000208', v_plan_id, v_week_two, 2
  );
  perform public.reopen_rollout_week_v1(
    '00000000-0000-0000-0000-000000000209', v_plan_id, v_week_two, 2
  );
  perform public.cancel_rollout_plan_v1(
    '00000000-0000-0000-0000-000000000210', v_plan_id
  );
  if not exists(select 1 from public.rollout_plans where id = v_plan_id and status = 'canceled') then
    raise exception 'rollout transaction chain failed';
  end if;
end
$$;
reset role;
do $$
begin
  if (select count(*) from private.operation_receipts where completed_at is not null) <> 10 then
    raise exception 'receipt count mismatch';
  end if;
end
$$;
rollback;

begin;
set local role dd_staging_reset;
select private.reset_synthetic_v1('aaaaaaaaaaaaaaaaaaaa');
reset role;
do $$
begin
  if (select count(*) from public.clients) <> 0 then raise exception 'reset did not clear clients'; end if;
  if (select fixture_epoch from private.environment_guard where singleton) <> 1 then raise exception 'fixture epoch did not advance'; end if;
end
$$;
rollback;
