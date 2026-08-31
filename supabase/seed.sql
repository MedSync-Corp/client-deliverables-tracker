insert into auth.users (
  instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
  confirmation_token, email_change, email_change_token_new, recovery_token
) values (
  '00000000-0000-0000-0000-000000000000',
  '00000000-0000-0000-0000-000000000011',
  'authenticated', 'authenticated', 'admin@synthetic.example.invalid',
  extensions.crypt('synthetic-not-a-provider-credential', extensions.gen_salt('bf')), now(),
  '{"provider":"email","providers":["email"]}'::jsonb, '{}'::jsonb, now(), now(),
  '', '', '', ''
) on conflict (id) do nothing;

insert into public.user_roles (user_id, role)
values ('00000000-0000-0000-0000-000000000011', 'admin')
on conflict (user_id) do update set role = excluded.role;

insert into public.clients (
  id, client_id, name, acronym, total_lives, reported_lives, first_roster_date,
  ehr_access, contact_name, contact_email, instructions, sales_partner, is_test
) values (
  '00000000-0000-0000-0000-000000000101', 'SYNTHETIC-001',
  'Synthetic Northstar Clinic', 'SYN1', 120, 150, '2026-08-03', false,
  'Synthetic Operator', 'operator@synthetic.example.invalid',
  'Synthetic-only fixture. Never copy Production data.', 'Synthetic Partner', true
) on conflict (id) do nothing;

insert into public.client_addresses (client_fk, line1, city, state, zip)
values ('00000000-0000-0000-0000-000000000101', '1 Fixture Way', 'Testville', 'MA', '00000');

insert into public.client_emrs (client_fk, vendor, details)
values ('00000000-0000-0000-0000-000000000101', 'Synthetic EMR', 'No provider connection');

insert into public.weekly_commitments (client_fk, weekly_qty, start_week, active, inserted_by)
values ('00000000-0000-0000-0000-000000000101', 30, '2026-08-03', true, 'seed@synthetic.example.invalid');
