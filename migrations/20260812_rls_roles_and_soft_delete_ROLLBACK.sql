-- Build 8 ROLLBACK: restore the pre-Build-8 policy set exactly.
-- Run as a single transaction in the Supabase SQL editor.
--
-- Restores the wide-open `TO authenticated USING (true) WITH CHECK (true)`
-- policies, including staffing_snapshots' unusual {public} + auth.role() shape
-- and staff_settings' three overlapping policies, so the catalog ends up
-- byte-comparable to where it started.
--
-- DELIBERATELY DOES NOT DROP clients.deleted_at.
-- Dropping a column destroys data if anything has been soft deleted since the
-- forward migration ran. The column is harmless when the app code is rolled
-- back (nothing writes it, nothing reads it) and the CRM never selected it.
-- Drop it manually, after checking the column is entirely NULL, only if you
-- actually want it gone:
--     SELECT count(*) FROM public.clients WHERE deleted_at IS NOT NULL;  -- expect 0
--     ALTER TABLE public.clients DROP COLUMN deleted_at;

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. Restore the original app-table policies
-- ---------------------------------------------------------------------------
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY[
    'clients','completions','weekly_commitments','weekly_overrides',
    'rollout_plans','rollout_weeks','client_addresses','client_emrs'
  ] LOOP
    EXECUTE (
      SELECT coalesce(string_agg(format('DROP POLICY IF EXISTS %I ON public.%I;', policyname, t), ' '), '')
      FROM pg_policies WHERE schemaname='public' AND tablename=t
    );
    EXECUTE format(
      'CREATE POLICY %1$I ON public.%2$I FOR ALL TO authenticated USING (true) WITH CHECK (true);',
      'auth rw ' || t, t);
  END LOOP;
END $$;

-- ---------------------------------------------------------------------------
-- 2. staffing_snapshots back to its original four {public} policies
-- ---------------------------------------------------------------------------
DO $$ BEGIN
  EXECUTE (
    SELECT coalesce(string_agg(format('DROP POLICY IF EXISTS %I ON public.staffing_snapshots;', policyname), ' '), '')
    FROM pg_policies WHERE schemaname='public' AND tablename='staffing_snapshots'
  );
END $$;
CREATE POLICY snap_sel ON public.staffing_snapshots
  FOR SELECT USING (auth.role() = 'authenticated'::text);
CREATE POLICY snap_ins ON public.staffing_snapshots
  FOR INSERT WITH CHECK (auth.role() = 'authenticated'::text);
CREATE POLICY snap_upd ON public.staffing_snapshots
  FOR UPDATE USING (auth.role() = 'authenticated'::text)
  WITH CHECK (auth.role() = 'authenticated'::text);
CREATE POLICY snap_del ON public.staffing_snapshots
  FOR DELETE USING (auth.role() = 'authenticated'::text);

-- ---------------------------------------------------------------------------
-- 3. staff_settings back to its original three overlapping policies
-- ---------------------------------------------------------------------------
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname='public' AND tablename='staff_settings') THEN
    EXECUTE (
      SELECT coalesce(string_agg(format('DROP POLICY IF EXISTS %I ON public.staff_settings;', policyname), ' '), '')
      FROM pg_policies WHERE schemaname='public' AND tablename='staff_settings'
    );
    CREATE POLICY staff_settings_rw ON public.staff_settings
      FOR ALL TO authenticated USING (true) WITH CHECK (true);
    CREATE POLICY staff_settings_insert ON public.staff_settings
      FOR INSERT TO authenticated WITH CHECK (true);
    CREATE POLICY staff_settings_update ON public.staff_settings
      FOR UPDATE TO authenticated USING (true) WITH CHECK (true);
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 4. Drop the role machinery
--
-- Order matters: policies referencing the helpers must be gone first, which
-- steps 1 to 3 have done.
-- ---------------------------------------------------------------------------
DROP POLICY IF EXISTS "user_roles admin select"       ON public.user_roles;
DROP POLICY IF EXISTS "user_roles admin write"        ON public.user_roles;
DROP POLICY IF EXISTS "auth admin can read user roles" ON public.user_roles;

DROP FUNCTION IF EXISTS public.can_read();
DROP FUNCTION IF EXISTS public.can_write();
DROP FUNCTION IF EXISTS public.is_admin();
DROP FUNCTION IF EXISTS public.current_app_role();
DROP FUNCTION IF EXISTS public.custom_access_token_hook(jsonb);

DROP TABLE IF EXISTS public.user_roles;
DROP TYPE  IF EXISTS public.app_role;

COMMIT;

-- ---------------------------------------------------------------------------
-- MANUAL STEP: also disable the hook in the dashboard under
-- Authentication > Hooks (Customize Access Token). If the hook is left
-- pointing at a function that no longer exists, token issuance fails and
-- NOBODY CAN SIGN IN. Disable the hook BEFORE running this script.
-- ---------------------------------------------------------------------------
