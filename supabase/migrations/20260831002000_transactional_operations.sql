begin;

create or replace function private.assert_exact_keys_v1(
  p_value jsonb,
  p_keys text[],
  p_label text
)
returns void
language plpgsql
immutable
set search_path = ''
as $$
declare v_actual text[];
begin
  if jsonb_typeof(p_value) <> 'object' then
    raise exception using errcode = '22023', message = p_label || '_OBJECT_REQUIRED';
  end if;
  select coalesce(array_agg(actual.key order by actual.key), array[]::text[]) into v_actual
  from jsonb_object_keys(p_value) as actual(key);
  if v_actual <> (select array_agg(expected.key order by expected.key) from unnest(p_keys) as expected(key)) then
    raise exception using errcode = '22023', message = p_label || '_KEYS_INVALID';
  end if;
end
$$;

create or replace function private.apply_weekly_commitment_v1(
  p_client_id uuid,
  p_weekly_qty bigint,
  p_start_week date,
  p_actor text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare v_id uuid;
begin
  if p_weekly_qty <= 0 or p_start_week is null then
    raise exception using errcode = '22023', message = 'COMMITMENT_INVALID';
  end if;
  perform 1 from public.clients where id = p_client_id and deleted_at is null for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'CLIENT_NOT_FOUND';
  end if;
  perform 1 from public.weekly_commitments
    where client_fk = p_client_id and active order by id for update;
  update public.weekly_commitments set active = false
    where client_fk = p_client_id and active;
  insert into public.weekly_commitments
    (client_fk, weekly_qty, start_week, active, inserted_by)
  values (p_client_id, p_weekly_qty, p_start_week, true, p_actor)
  returning id into v_id;
  return v_id;
end
$$;

create or replace function public.set_weekly_commitment_v1(
  p_idempotency_key uuid,
  p_client_id uuid,
  p_weekly_qty bigint,
  p_start_week date
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_request jsonb := jsonb_build_object('clientId', p_client_id, 'weeklyQty', p_weekly_qty, 'startWeek', p_start_week);
  v_result jsonb;
  v_id uuid;
begin
  if not (select private.can_write_v1()) then
    raise exception using errcode = '42501', message = 'WRITE_ROLE_REQUIRED';
  end if;
  v_result := private.begin_operation_v1(p_idempotency_key, 'SET_WEEKLY_COMMITMENT_V1', v_request);
  if v_result is not null then return v_result; end if;
  v_id := private.apply_weekly_commitment_v1(p_client_id, p_weekly_qty, p_start_week, auth.jwt()->>'email');
  v_result := jsonb_build_object('status', 'APPLIED', 'clientId', p_client_id, 'commitmentId', v_id);
  return private.finish_operation_v1(p_idempotency_key, v_result);
end
$$;

create or replace function public.set_client_status_v1(
  p_idempotency_key uuid,
  p_client_id uuid,
  p_status text,
  p_expected_updated_at timestamptz default null,
  p_reactivation_start date default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_request jsonb := jsonb_build_object(
    'clientId', p_client_id, 'status', p_status,
    'expectedUpdatedAt', p_expected_updated_at, 'reactivationStart', p_reactivation_start
  );
  v_result jsonb;
  v_current timestamptz;
begin
  if not (select private.can_write_v1()) then
    raise exception using errcode = '42501', message = 'WRITE_ROLE_REQUIRED';
  end if;
  if p_status not in ('active', 'paused_client', 'paused_medsync', 'awaiting_patients', 'term', 'contract_complete') then
    raise exception using errcode = '22023', message = 'STATUS_INVALID';
  end if;
  v_result := private.begin_operation_v1(p_idempotency_key, 'SET_CLIENT_STATUS_V1', v_request);
  if v_result is not null then return v_result; end if;
  select updated_at into v_current from public.clients
    where id = p_client_id and deleted_at is null for update;
  if not found then raise exception using errcode = 'P0002', message = 'CLIENT_NOT_FOUND'; end if;
  if p_expected_updated_at is not null and v_current <> p_expected_updated_at then
    raise exception using errcode = '40001', message = 'STALE_CLIENT_VERSION';
  end if;
  update public.clients set
    status = p_status,
    paused = p_status in ('paused_client', 'paused_medsync'),
    pause_reason = case p_status when 'paused_client' then 'client' when 'paused_medsync' then 'medsync' else null end,
    completed = p_status in ('awaiting_patients', 'term', 'contract_complete'),
    updated_at = now()
  where id = p_client_id;
  if p_status = 'active' and p_reactivation_start is not null then
    update public.weekly_commitments set start_week = p_reactivation_start
    where client_fk = p_client_id and active;
  end if;
  v_result := jsonb_build_object('status', 'APPLIED', 'clientId', p_client_id, 'clientStatus', p_status);
  return private.finish_operation_v1(p_idempotency_key, v_result);
end
$$;

create or replace function public.save_client_v1(
  p_idempotency_key uuid,
  p_client_id uuid,
  p_client jsonb,
  p_addresses jsonb,
  p_emrs jsonb,
  p_commitment jsonb default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_request jsonb := jsonb_build_object('clientId', p_client_id, 'client', p_client, 'addresses', p_addresses, 'emrs', p_emrs, 'commitment', p_commitment);
  v_result jsonb;
  v_client_id uuid := p_client_id;
  v_item jsonb;
  v_commitment_id uuid;
begin
  if not (select private.can_write_v1()) then
    raise exception using errcode = '42501', message = 'WRITE_ROLE_REQUIRED';
  end if;
  perform private.assert_exact_keys_v1(p_client, array[
    'name','acronym','total_lives','reported_lives','first_roster_date','ehr_access',
    'is_test','contact_name','contact_email','instructions','sales_partner'
  ], 'CLIENT');
  if jsonb_typeof(p_addresses) <> 'array' or jsonb_typeof(p_emrs) <> 'array' then
    raise exception using errcode = '22023', message = 'CLIENT_CHILD_ARRAYS_REQUIRED';
  end if;
  if coalesce(trim(p_client->>'name'), '') = '' then
    raise exception using errcode = '22023', message = 'CLIENT_NAME_REQUIRED';
  end if;
  for v_item in select value from jsonb_array_elements(p_addresses) loop
    perform private.assert_exact_keys_v1(v_item, array['line1','line2','city','state','zip'], 'ADDRESS');
  end loop;
  for v_item in select value from jsonb_array_elements(p_emrs) loop
    perform private.assert_exact_keys_v1(v_item, array['vendor','details'], 'EMR');
  end loop;
  if p_commitment is not null then
    perform private.assert_exact_keys_v1(p_commitment, array['weekly_qty','start_week'], 'COMMITMENT');
  end if;

  v_result := private.begin_operation_v1(p_idempotency_key, 'SAVE_CLIENT_V1', v_request);
  if v_result is not null then return v_result; end if;

  if v_client_id is null then
    insert into public.clients (
      name, acronym, total_lives, reported_lives, first_roster_date, ehr_access,
      is_test, contact_name, contact_email, instructions, sales_partner
    ) values (
      trim(p_client->>'name'), nullif(trim(p_client->>'acronym'), ''),
      (p_client->>'total_lives')::bigint, nullif(p_client->>'reported_lives', '')::bigint,
      nullif(p_client->>'first_roster_date', '')::date, (p_client->>'ehr_access')::boolean,
      (p_client->>'is_test')::boolean, nullif(trim(p_client->>'contact_name'), ''),
      nullif(trim(p_client->>'contact_email'), ''), nullif(trim(p_client->>'instructions'), ''),
      nullif(trim(p_client->>'sales_partner'), '')
    ) returning id into v_client_id;
  else
    perform 1 from public.clients where id = v_client_id and deleted_at is null for update;
    if not found then raise exception using errcode = 'P0002', message = 'CLIENT_NOT_FOUND'; end if;
    update public.clients set
      name = trim(p_client->>'name'), acronym = nullif(trim(p_client->>'acronym'), ''),
      total_lives = (p_client->>'total_lives')::bigint,
      reported_lives = nullif(p_client->>'reported_lives', '')::bigint,
      first_roster_date = nullif(p_client->>'first_roster_date', '')::date,
      ehr_access = (p_client->>'ehr_access')::boolean,
      is_test = (p_client->>'is_test')::boolean,
      contact_name = nullif(trim(p_client->>'contact_name'), ''),
      contact_email = nullif(trim(p_client->>'contact_email'), ''),
      instructions = nullif(trim(p_client->>'instructions'), ''),
      sales_partner = nullif(trim(p_client->>'sales_partner'), ''), updated_at = now()
    where id = v_client_id;
  end if;

  delete from public.client_addresses where client_fk = v_client_id;
  insert into public.client_addresses (client_fk, line1, line2, city, state, zip)
  select v_client_id, nullif(trim(value->>'line1'), ''), nullif(trim(value->>'line2'), ''),
    nullif(trim(value->>'city'), ''), nullif(trim(value->>'state'), ''), nullif(trim(value->>'zip'), '')
  from jsonb_array_elements(p_addresses);

  delete from public.client_emrs where client_fk = v_client_id;
  insert into public.client_emrs (client_fk, vendor, details)
  select v_client_id, nullif(trim(value->>'vendor'), ''), nullif(trim(value->>'details'), '')
  from jsonb_array_elements(p_emrs);

  if p_commitment is not null then
    v_commitment_id := private.apply_weekly_commitment_v1(
      v_client_id, (p_commitment->>'weekly_qty')::bigint,
      (p_commitment->>'start_week')::date, auth.jwt()->>'email'
    );
  end if;

  v_result := jsonb_build_object('status', 'APPLIED', 'clientId', v_client_id, 'commitmentId', v_commitment_id);
  return private.finish_operation_v1(p_idempotency_key, v_result);
end
$$;

create or replace function public.import_client_v1(
  p_idempotency_key uuid,
  p_client_id uuid,
  p_name text,
  p_acronym text,
  p_sales_partner text,
  p_reported_lives bigint,
  p_first_roster_date date,
  p_ehr_access boolean
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_request jsonb := jsonb_build_object(
    'clientId', p_client_id, 'name', p_name, 'acronym', p_acronym,
    'salesPartner', p_sales_partner, 'reportedLives', p_reported_lives,
    'firstRosterDate', p_first_roster_date, 'ehrAccess', p_ehr_access
  );
  v_result jsonb;
  v_client_id uuid := p_client_id;
begin
  if not (select private.can_write_v1()) then
    raise exception using errcode = '42501', message = 'WRITE_ROLE_REQUIRED';
  end if;
  v_result := private.begin_operation_v1(p_idempotency_key, 'IMPORT_CLIENT_V1', v_request);
  if v_result is not null then return v_result; end if;
  if v_client_id is null then
    if coalesce(trim(p_name), '') = '' then
      raise exception using errcode = '22023', message = 'CLIENT_NAME_REQUIRED';
    end if;
    insert into public.clients (
      name, acronym, sales_partner, reported_lives, first_roster_date, ehr_access
    ) values (
      trim(p_name), nullif(trim(p_acronym), ''), nullif(trim(p_sales_partner), ''),
      p_reported_lives, p_first_roster_date, coalesce(p_ehr_access, false)
    ) returning id into v_client_id;
  else
    perform 1 from public.clients where id = v_client_id and deleted_at is null for update;
    if not found then raise exception using errcode = 'P0002', message = 'CLIENT_NOT_FOUND'; end if;
    update public.clients set
      sales_partner = coalesce(p_sales_partner, sales_partner),
      reported_lives = coalesce(p_reported_lives, reported_lives),
      first_roster_date = coalesce(p_first_roster_date, first_roster_date),
      ehr_access = coalesce(p_ehr_access, ehr_access), updated_at = now()
    where id = v_client_id;
  end if;
  v_result := jsonb_build_object('status', 'APPLIED', 'clientId', v_client_id);
  return private.finish_operation_v1(p_idempotency_key, v_result);
end
$$;

create or replace function public.set_client_deleted_v1(
  p_idempotency_key uuid,
  p_client_id uuid,
  p_deleted boolean
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_request jsonb := jsonb_build_object('clientId', p_client_id, 'deleted', p_deleted);
  v_result jsonb;
begin
  if not (select private.is_admin_v1()) then
    raise exception using errcode = '42501', message = 'ADMIN_ROLE_REQUIRED';
  end if;
  v_result := private.begin_operation_v1(p_idempotency_key, 'SET_CLIENT_DELETED_V1', v_request);
  if v_result is not null then return v_result; end if;
  perform 1 from public.clients where id = p_client_id for update;
  if not found then raise exception using errcode = 'P0002', message = 'CLIENT_NOT_FOUND'; end if;
  update public.clients set deleted_at = case when p_deleted then now() else null end, updated_at = now()
    where id = p_client_id;
  v_result := jsonb_build_object('status', case when p_deleted then 'DELETED' else 'RESTORED' end, 'clientId', p_client_id);
  return private.finish_operation_v1(p_idempotency_key, v_result);
end
$$;

revoke all on function public.set_weekly_commitment_v1(uuid, uuid, bigint, date) from public, anon;
revoke all on function public.set_client_status_v1(uuid, uuid, text, timestamptz, date) from public, anon;
revoke all on function public.save_client_v1(uuid, uuid, jsonb, jsonb, jsonb, jsonb) from public, anon;
revoke all on function public.import_client_v1(uuid, uuid, text, text, text, bigint, date, boolean) from public, anon;
revoke all on function public.set_client_deleted_v1(uuid, uuid, boolean) from public, anon;
grant execute on function public.set_weekly_commitment_v1(uuid, uuid, bigint, date) to authenticated;
grant execute on function public.set_client_status_v1(uuid, uuid, text, timestamptz, date) to authenticated;
grant execute on function public.save_client_v1(uuid, uuid, jsonb, jsonb, jsonb, jsonb) to authenticated;
grant execute on function public.import_client_v1(uuid, uuid, text, text, text, bigint, date, boolean) to authenticated;
grant execute on function public.set_client_deleted_v1(uuid, uuid, boolean) to authenticated;

commit;
