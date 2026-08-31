begin;

create or replace function public.create_rollout_plan_v1(
  p_idempotency_key uuid,
  p_client_id uuid,
  p_total_population bigint,
  p_test_files_qty bigint,
  p_weeks_planned integer,
  p_weekly_qty bigint,
  p_week_quantities jsonb,
  p_start_week date,
  p_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_request jsonb := jsonb_build_object(
    'clientId', p_client_id, 'totalPopulation', p_total_population,
    'testFilesQty', p_test_files_qty, 'weeksPlanned', p_weeks_planned,
    'weeklyQty', p_weekly_qty, 'weekQuantities', p_week_quantities,
    'startWeek', p_start_week, 'note', p_note
  );
  v_result jsonb;
  v_plan_id uuid;
  v_commitment_id uuid;
  v_index integer;
  v_qty bigint;
begin
  if not (select private.can_write_v1()) then
    raise exception using errcode = '42501', message = 'WRITE_ROLE_REQUIRED';
  end if;
  if p_total_population <= 0 or p_test_files_qty < 0 or p_weeks_planned <= 0 or
     p_weekly_qty <= 0 or p_start_week is null or jsonb_typeof(p_week_quantities) <> 'array' or
     jsonb_array_length(p_week_quantities) <> p_weeks_planned then
    raise exception using errcode = '22023', message = 'ROLLOUT_INPUT_INVALID';
  end if;
  if (select coalesce(sum(value::text::bigint), 0) from jsonb_array_elements(p_week_quantities))
      <> greatest(p_total_population - p_test_files_qty, 0) then
    raise exception using errcode = '22023', message = 'ROLLOUT_QUANTITY_SUM_INVALID';
  end if;

  v_result := private.begin_operation_v1(p_idempotency_key, 'CREATE_ROLLOUT_PLAN_V1', v_request);
  if v_result is not null then return v_result; end if;
  perform 1 from public.clients where id = p_client_id and deleted_at is null for update;
  if not found then raise exception using errcode = 'P0002', message = 'CLIENT_NOT_FOUND'; end if;
  perform 1 from public.rollout_plans
    where client_fk = p_client_id and status = 'active' order by id for update;
  if found then raise exception using errcode = '23505', message = 'ACTIVE_ROLLOUT_EXISTS'; end if;

  insert into public.rollout_plans (
    client_fk, total_population, test_files_qty, weeks_planned, weekly_qty, status, note
  ) values (
    p_client_id, p_total_population, p_test_files_qty, p_weeks_planned, p_weekly_qty, 'active', p_note
  ) returning id into v_plan_id;

  v_index := 0;
  for v_qty in select value::text::bigint from jsonb_array_elements(p_week_quantities) loop
    v_index := v_index + 1;
    insert into public.rollout_weeks (plan_fk, week_index, qty)
    values (v_plan_id, v_index, v_qty);
  end loop;
  v_commitment_id := private.apply_weekly_commitment_v1(
    p_client_id, p_weekly_qty, p_start_week, auth.jwt()->>'email'
  );
  update public.clients set is_test = false, updated_at = now() where id = p_client_id;

  v_result := jsonb_build_object(
    'status', 'CREATED', 'clientId', p_client_id, 'planId', v_plan_id,
    'commitmentId', v_commitment_id, 'weeksCreated', p_weeks_planned
  );
  return private.finish_operation_v1(p_idempotency_key, v_result);
end
$$;

create or replace function public.confirm_rollout_week_v1(
  p_idempotency_key uuid,
  p_plan_id uuid,
  p_week_id uuid,
  p_expected_week_index integer
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_request jsonb := jsonb_build_object('planId', p_plan_id, 'weekId', p_week_id, 'expectedWeekIndex', p_expected_week_index);
  v_result jsonb;
  v_current_index integer;
  v_completed boolean;
begin
  if not (select private.can_write_v1()) then
    raise exception using errcode = '42501', message = 'WRITE_ROLE_REQUIRED';
  end if;
  v_result := private.begin_operation_v1(p_idempotency_key, 'CONFIRM_ROLLOUT_WEEK_V1', v_request);
  if v_result is not null then return v_result; end if;
  perform 1 from public.rollout_plans where id = p_plan_id and status = 'active' for update;
  if not found then raise exception using errcode = 'P0002', message = 'ACTIVE_ROLLOUT_NOT_FOUND'; end if;
  perform 1 from public.rollout_weeks where plan_fk = p_plan_id order by week_index for update;
  select min(week_index) into v_current_index
  from public.rollout_weeks where plan_fk = p_plan_id and not confirmed;
  if v_current_index is null then raise exception using errcode = '22023', message = 'ROLLOUT_ALREADY_COMPLETE'; end if;
  if v_current_index <> p_expected_week_index then
    raise exception using errcode = '40001', message = 'ROLLOUT_PREDECESSOR_MISMATCH';
  end if;
  update public.rollout_weeks set confirmed = true, confirmed_at = now(), confirmed_by = auth.jwt()->>'email'
    where id = p_week_id and plan_fk = p_plan_id and week_index = p_expected_week_index and not confirmed;
  if not found then raise exception using errcode = 'P0002', message = 'ROLLOUT_WEEK_NOT_FOUND'; end if;
  select not exists(select 1 from public.rollout_weeks where plan_fk = p_plan_id and not confirmed)
    into v_completed;
  if v_completed then update public.rollout_plans set status = 'completed' where id = p_plan_id; end if;
  v_result := jsonb_build_object('status', 'CONFIRMED', 'planId', p_plan_id, 'weekId', p_week_id, 'planCompleted', v_completed);
  return private.finish_operation_v1(p_idempotency_key, v_result);
end
$$;

create or replace function public.reopen_rollout_week_v1(
  p_idempotency_key uuid,
  p_plan_id uuid,
  p_week_id uuid,
  p_expected_week_index integer
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_request jsonb := jsonb_build_object('planId', p_plan_id, 'weekId', p_week_id, 'expectedWeekIndex', p_expected_week_index);
  v_result jsonb;
  v_last_confirmed integer;
begin
  if not (select private.can_write_v1()) then
    raise exception using errcode = '42501', message = 'WRITE_ROLE_REQUIRED';
  end if;
  v_result := private.begin_operation_v1(p_idempotency_key, 'REOPEN_ROLLOUT_WEEK_V1', v_request);
  if v_result is not null then return v_result; end if;
  perform 1 from public.rollout_plans where id = p_plan_id for update;
  if not found then raise exception using errcode = 'P0002', message = 'ROLLOUT_NOT_FOUND'; end if;
  perform 1 from public.rollout_weeks where plan_fk = p_plan_id order by week_index for update;
  select max(week_index) into v_last_confirmed
  from public.rollout_weeks where plan_fk = p_plan_id and confirmed;
  if v_last_confirmed is distinct from p_expected_week_index then
    raise exception using errcode = '40001', message = 'ROLLOUT_REOPEN_PREDECESSOR_MISMATCH';
  end if;
  update public.rollout_weeks set confirmed = false, confirmed_at = null, confirmed_by = null
    where id = p_week_id and plan_fk = p_plan_id and week_index = p_expected_week_index and confirmed;
  if not found then raise exception using errcode = 'P0002', message = 'CONFIRMED_ROLLOUT_WEEK_NOT_FOUND'; end if;
  update public.rollout_plans set status = 'active' where id = p_plan_id;
  v_result := jsonb_build_object('status', 'REOPENED', 'planId', p_plan_id, 'weekId', p_week_id);
  return private.finish_operation_v1(p_idempotency_key, v_result);
end
$$;

create or replace function public.update_rollout_week_qty_v1(
  p_idempotency_key uuid,
  p_week_id uuid,
  p_expected_week_index integer,
  p_qty bigint
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_request jsonb := jsonb_build_object('weekId', p_week_id, 'expectedWeekIndex', p_expected_week_index, 'qty', p_qty);
  v_result jsonb;
begin
  if not (select private.can_write_v1()) then raise exception using errcode = '42501', message = 'WRITE_ROLE_REQUIRED'; end if;
  if p_qty < 0 then raise exception using errcode = '22023', message = 'ROLLOUT_QUANTITY_INVALID'; end if;
  v_result := private.begin_operation_v1(p_idempotency_key, 'UPDATE_ROLLOUT_WEEK_QTY_V1', v_request);
  if v_result is not null then return v_result; end if;
  update public.rollout_weeks set qty = p_qty
    where id = p_week_id and week_index = p_expected_week_index and not confirmed;
  if not found then raise exception using errcode = '40001', message = 'ROLLOUT_WEEK_NOT_EDITABLE'; end if;
  v_result := jsonb_build_object('status', 'UPDATED', 'weekId', p_week_id, 'qty', p_qty);
  return private.finish_operation_v1(p_idempotency_key, v_result);
end
$$;

create or replace function public.cancel_rollout_plan_v1(
  p_idempotency_key uuid,
  p_plan_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_request jsonb := jsonb_build_object('planId', p_plan_id);
  v_result jsonb;
begin
  if not (select private.can_write_v1()) then raise exception using errcode = '42501', message = 'WRITE_ROLE_REQUIRED'; end if;
  v_result := private.begin_operation_v1(p_idempotency_key, 'CANCEL_ROLLOUT_PLAN_V1', v_request);
  if v_result is not null then return v_result; end if;
  perform 1 from public.rollout_plans where id = p_plan_id and status = 'active' for update;
  if not found then raise exception using errcode = '40001', message = 'ACTIVE_ROLLOUT_NOT_FOUND'; end if;
  update public.rollout_plans set status = 'canceled' where id = p_plan_id;
  v_result := jsonb_build_object('status', 'CANCELED', 'planId', p_plan_id);
  return private.finish_operation_v1(p_idempotency_key, v_result);
end
$$;

create or replace function private.reset_synthetic_v1(p_project_ref text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare v_guard private.environment_guard%rowtype;
begin
  if not pg_catalog.pg_has_role(session_user, 'dd_staging_reset', 'member') then
    raise exception using errcode = '42501', message = 'STAGING_RESET_ROLE_REQUIRED';
  end if;
  select * into strict v_guard from private.environment_guard where singleton for update;
  if v_guard.environment <> 'staging' or not v_guard.synthetic_only or v_guard.project_ref <> p_project_ref then
    raise exception using errcode = '42501', message = 'STAGING_RESET_TARGET_DENIED';
  end if;
  truncate table
    public.rollout_weeks, public.rollout_plans, public.weekly_overrides,
    public.weekly_commitments, public.completions, public.client_addresses,
    public.client_emrs, public.clients, private.operation_receipts
    restart identity;
  update private.environment_guard
    set fixture_epoch = fixture_epoch + 1, last_reset_at = now()
    where singleton;
  return jsonb_build_object('status', 'RESET', 'fixtureEpoch', v_guard.fixture_epoch + 1, 'projectRef', p_project_ref);
end
$$;

revoke all on function public.create_rollout_plan_v1(uuid, uuid, bigint, bigint, integer, bigint, jsonb, date, text) from public, anon;
revoke all on function public.confirm_rollout_week_v1(uuid, uuid, uuid, integer) from public, anon;
revoke all on function public.reopen_rollout_week_v1(uuid, uuid, uuid, integer) from public, anon;
grant execute on function public.create_rollout_plan_v1(uuid, uuid, bigint, bigint, integer, bigint, jsonb, date, text) to authenticated;
grant execute on function public.confirm_rollout_week_v1(uuid, uuid, uuid, integer) to authenticated;
grant execute on function public.reopen_rollout_week_v1(uuid, uuid, uuid, integer) to authenticated;
revoke all on function public.update_rollout_week_qty_v1(uuid, uuid, integer, bigint) from public, anon;
revoke all on function public.cancel_rollout_plan_v1(uuid, uuid) from public, anon;
grant execute on function public.update_rollout_week_qty_v1(uuid, uuid, integer, bigint) to authenticated;
grant execute on function public.cancel_rollout_plan_v1(uuid, uuid) to authenticated;
revoke all on function private.reset_synthetic_v1(text) from public, anon, authenticated;
grant execute on function private.reset_synthetic_v1(text) to dd_staging_reset;
grant usage on schema private to dd_staging_reset;
grant select, update on private.environment_guard to dd_staging_reset;
grant truncate on private.operation_receipts to dd_staging_reset;
grant truncate on public.rollout_weeks, public.rollout_plans, public.weekly_overrides,
  public.weekly_commitments, public.completions, public.client_addresses,
  public.client_emrs, public.clients to dd_staging_reset;

commit;
