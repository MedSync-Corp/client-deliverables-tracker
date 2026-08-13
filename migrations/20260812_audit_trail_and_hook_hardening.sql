-- Build 9: audit trail + auth hook hardening
-- Forward migration. Run as a single transaction in the Supabase SQL editor.
--
-- CHANGES NO EXISTING NUMBER AND NO EXISTING ROW.
-- Two nullable columns are added and one function gets its search_path pinned.
-- Existing rows keep NULL attribution: this is forward-only by design, because
-- backfilling attribution would mean inventing who did something.
--
-- ---------------------------------------------------------------------------
-- WHY
-- ---------------------------------------------------------------------------
-- During Build 8 gate-2 testing a stray weekly_overrides row was written to a
-- live client record. Nothing in the data identified it as a test. It was
-- traceable only because the person who wrote it remembered doing so.
--
-- weekly_overrides and weekly_commitments are where a skip week and a target
-- change land. Those are the two most consequential edits in the application
-- and neither recorded an author. completions already had the column but only
-- reconcile.js populated it, so most completion rows carry no attribution
-- either. This migration adds the columns; the client code fills them.
-- ---------------------------------------------------------------------------

BEGIN;

-- ===========================================================================
-- 1. Attribution columns
--
-- text, not a uuid FK to auth.users, deliberately and for two reasons:
--   a) completions.inserted_by is already text holding an email address, and
--      rollout_weeks.confirmed_by is text as well. Matching them keeps one
--      readable convention rather than two.
--   b) The shared account is being retired in this same build. A FK would
--      either block deleting that auth user or cascade history away. Storing
--      the address as text means history stays readable after the account it
--      refers to is gone, which is exactly what we want.
-- ===========================================================================

ALTER TABLE public.weekly_overrides   ADD COLUMN IF NOT EXISTS inserted_by text NULL;
ALTER TABLE public.weekly_commitments ADD COLUMN IF NOT EXISTS inserted_by text NULL;

COMMENT ON COLUMN public.weekly_overrides.inserted_by IS
  'Email of the signed-in user who wrote this override or skip week. NULL for '
  'rows created before Build 9. Forward-only: never backfilled, because that '
  'would mean inventing an author.';
COMMENT ON COLUMN public.weekly_commitments.inserted_by IS
  'Email of the signed-in user who set this weekly target. NULL for rows '
  'created before Build 9. Forward-only.';

-- Not indexed on purpose. These are for reading a specific row's history, not
-- for querying by author, and both tables are small (hundreds of rows).

-- ===========================================================================
-- 2. Pin the auth hook's search_path (advisor WARN)
--
-- The four helper functions already pin search_path = ''. The hook did not.
-- Every reference inside it is already schema-qualified (public.user_roles,
-- public.app_role), and jsonb_set / to_jsonb live in pg_catalog which is always
-- implicitly in scope, so pinning is a no-op behaviourally and closes the
-- warning.
--
-- Body is otherwise character-identical to what Build 8 deployed.
-- ===========================================================================

CREATE OR REPLACE FUNCTION public.custom_access_token_hook(event jsonb)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SET search_path = ''
AS $$
DECLARE
  claims     jsonb;
  found_role public.app_role;
BEGIN
  SELECT role INTO found_role
  FROM public.user_roles
  WHERE user_id = (event->>'user_id')::uuid;

  claims := event->'claims';

  IF found_role IS NOT NULL THEN
    claims := jsonb_set(claims, '{user_role}', to_jsonb(found_role));
  ELSE
    claims := jsonb_set(claims, '{user_role}', 'null');
  END IF;

  event := jsonb_set(event, '{claims}', claims);
  RETURN event;
END;
$$;

-- CREATE OR REPLACE resets privileges on some Postgres versions, so restate the
-- grants rather than assuming they survived. These must match Build 8 exactly:
-- the hook is callable ONLY by supabase_auth_admin.
GRANT EXECUTE ON FUNCTION public.custom_access_token_hook(jsonb) TO supabase_auth_admin;
REVOKE EXECUTE ON FUNCTION public.custom_access_token_hook(jsonb) FROM authenticated, anon, PUBLIC;

-- ===========================================================================
-- 3. DO NOT revoke EXECUTE on can_read / can_write / is_admin /
--    current_app_role.
--
-- The advisor flags all four as "callable by authenticated via RPC" and the
-- obvious remediation is to revoke. DO NOT. RLS policy expressions are
-- evaluated as the querying user, so without EXECUTE on these helpers every
-- policy fails to evaluate and every authenticated user is locked out of the
-- entire application.
--
-- They are safe to expose: each takes no arguments and returns only the
-- caller's own role, which the caller already knows. There is no other user's
-- data to leak and no parameter to manipulate.
--
-- This is recorded in CLAUDE.md as well, because the warning will keep
-- reappearing in future advisor sweeps and the fix looks obvious.
-- ===========================================================================

COMMIT;
