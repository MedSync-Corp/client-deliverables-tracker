// PUBLIC BY DESIGN. This file is served to every browser that loads the app,
// and it is meant to be. It contains no secret.
//
// If you have arrived here because it looks like leaked credentials, please
// read this before raising it:
//
//   SUPABASE_ANON_KEY is Supabase's *publishable* client key. Its JWT payload
//   literally says {"role":"anon"}. Every Supabase browser application ships
//   this key in client-side code; there is no way to call the API from a
//   browser without it. It is the equivalent of a public API endpoint, not a
//   password. It is NOT a database credential, and it is NOT the service_role
//   key (which is secret, is never in this repo, and grants full access).
//
// Access is enforced server-side by Postgres Row Level Security, not by
// hiding this key. Verified against production 2026-08-13, holding only this
// key and no session:
//
//   - SELECT on all 16 tables (including the clients backups): 0 rows
//   - INSERT: refused, 401, "new row violates row-level security policy"
//   - UPDATE and DELETE against a real client id: 0 rows affected
//   - POST /auth/v1/signup: refused, "Signups not allowed for this instance"
//   - RPC is_admin / can_write / can_read / current_app_role: refused, 401
//   - Zero RLS policies target the anon or public roles; RLS is enabled on
//     all 16 tables; anon does not carry BYPASSRLS
//
// In other words: this key gets you an unauthenticated connection that can
// read nothing and write nothing. Data is only reachable after signing in,
// and then only what that user's role permits.
//
// The secret that DOES matter is the service_role key. It is not in this repo,
// not in this file, and must never be committed.
//
// Reference: https://supabase.com/docs/guides/api/api-keys

export const SUPABASE_URL = "https://inspwdgteuhqscoimroo.supabase.co";
export const SUPABASE_ANON_KEY = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Imluc3B3ZGd0ZXVocXNjb2ltcm9vIiwicm9sZSI6ImFub24iLCJpYXQiOjE3NjExNzk5NzIsImV4cCI6MjA3Njc1NTk3Mn0.9RxcoTVjjVUDFtyEb1Dy0JpWgVyUsPKEKa-3C3adZWY";
