begin;

create or replace function public.current_app_role_v1()
returns public.app_role
language sql
stable
security definer
set search_path = ''
as $$
  select ur.role
  from public.user_roles ur
  where ur.user_id = (select auth.uid())
$$;

create or replace function private.can_read_v1()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select (select public.current_app_role_v1()) is not null
$$;

create or replace function private.can_write_v1()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select (select public.current_app_role_v1()) in ('editor'::public.app_role, 'admin'::public.app_role)
$$;

create or replace function private.is_admin_v1()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select (select public.current_app_role_v1()) = 'admin'::public.app_role
$$;

revoke all on function public.current_app_role_v1() from public, anon;
grant execute on function public.current_app_role_v1() to authenticated;
revoke all on function private.can_read_v1() from public, anon;
revoke all on function private.can_write_v1() from public, anon;
revoke all on function private.is_admin_v1() from public, anon;
grant usage on schema private to authenticated;
grant execute on function private.can_read_v1() to authenticated;
grant execute on function private.can_write_v1() to authenticated;
grant execute on function private.is_admin_v1() to authenticated;

grant usage on schema public to authenticated;
grant select on public.clients, public.client_addresses, public.client_emrs,
  public.weekly_commitments, public.weekly_overrides, public.completions,
  public.rollout_plans, public.rollout_weeks, public.staffing_snapshots
  to authenticated;
grant select, insert, update, delete on public.user_roles to authenticated;
grant insert, update, delete on public.weekly_overrides to authenticated;
grant insert, delete on public.completions to authenticated;
grant insert, update, delete on public.staffing_snapshots to authenticated;
grant usage, select on all sequences in schema public to authenticated;

create policy clients_read on public.clients for select to authenticated
  using ((select private.can_read_v1()));
create policy client_addresses_read on public.client_addresses for select to authenticated
  using ((select private.can_read_v1()));
create policy client_emrs_read on public.client_emrs for select to authenticated
  using ((select private.can_read_v1()));
create policy weekly_commitments_read on public.weekly_commitments for select to authenticated
  using ((select private.can_read_v1()));
create policy weekly_overrides_read on public.weekly_overrides for select to authenticated
  using ((select private.can_read_v1()));
create policy completions_read on public.completions for select to authenticated
  using ((select private.can_read_v1()));
create policy rollout_plans_read on public.rollout_plans for select to authenticated
  using ((select private.can_read_v1()));
create policy rollout_weeks_read on public.rollout_weeks for select to authenticated
  using ((select private.can_read_v1()));
create policy staffing_snapshots_read on public.staffing_snapshots for select to authenticated
  using ((select private.can_read_v1()));
create policy weekly_overrides_insert on public.weekly_overrides for insert to authenticated
  with check ((select private.can_write_v1()));
create policy weekly_overrides_update on public.weekly_overrides for update to authenticated
  using ((select private.can_write_v1())) with check ((select private.can_write_v1()));
create policy weekly_overrides_delete on public.weekly_overrides for delete to authenticated
  using ((select private.can_write_v1()));
create policy completions_insert on public.completions for insert to authenticated
  with check ((select private.can_write_v1()));
create policy completions_delete on public.completions for delete to authenticated
  using ((select private.is_admin_v1()));
create policy staffing_snapshots_insert on public.staffing_snapshots for insert to authenticated
  with check ((select private.can_write_v1()));
create policy staffing_snapshots_update on public.staffing_snapshots for update to authenticated
  using ((select private.can_write_v1())) with check ((select private.can_write_v1()));
create policy staffing_snapshots_delete on public.staffing_snapshots for delete to authenticated
  using ((select private.is_admin_v1()));
create policy user_roles_admin_read on public.user_roles for select to authenticated
  using ((select private.is_admin_v1()));
create policy user_roles_admin_insert on public.user_roles for insert to authenticated
  with check ((select private.is_admin_v1()));
create policy user_roles_admin_update on public.user_roles for update to authenticated
  using ((select private.is_admin_v1())) with check ((select private.is_admin_v1()));
create policy user_roles_admin_delete on public.user_roles for delete to authenticated
  using ((select private.is_admin_v1()));

create or replace function private.begin_operation_v1(
  p_idempotency_key uuid,
  p_operation text,
  p_request jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := (select auth.uid());
  v_hash text := encode(extensions.digest(p_request::text, 'sha256'), 'hex');
  v_receipt private.operation_receipts%rowtype;
begin
  if v_actor is null then
    raise exception using errcode = '42501', message = 'AUTHENTICATED_ACTOR_REQUIRED';
  end if;
  if p_idempotency_key is null or p_operation is null or p_operation = '' then
    raise exception using errcode = '22023', message = 'OPERATION_IDENTITY_REQUIRED';
  end if;

  insert into private.operation_receipts
    (idempotency_key, operation, actor_id, request_hash)
  values (p_idempotency_key, p_operation, v_actor, v_hash)
  on conflict (idempotency_key) do nothing;

  select * into strict v_receipt
  from private.operation_receipts
  where idempotency_key = p_idempotency_key
  for update;

  if v_receipt.operation <> p_operation or v_receipt.actor_id <> v_actor or v_receipt.request_hash <> v_hash then
    raise exception using errcode = '23505', message = 'IDEMPOTENCY_KEY_CONFLICT';
  end if;
  return v_receipt.result;
end
$$;

create or replace function private.finish_operation_v1(
  p_idempotency_key uuid,
  p_result jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_result is null then
    raise exception using errcode = '22023', message = 'OPERATION_RESULT_REQUIRED';
  end if;
  update private.operation_receipts
  set result = p_result, completed_at = now()
  where idempotency_key = p_idempotency_key and result is null;
  if not found then
    select result into p_result
    from private.operation_receipts
    where idempotency_key = p_idempotency_key;
  end if;
  return p_result;
end
$$;

revoke all on function private.begin_operation_v1(uuid, text, jsonb) from public, anon, authenticated;
revoke all on function private.finish_operation_v1(uuid, jsonb) from public, anon, authenticated;

commit;
