// auth.js
import { getSupabase } from './supabaseClient.js';

export async function getCurrentUser() {
  const supabase = await getSupabase();
  const { data: { session } } = await supabase.auth.getSession();
  return session?.user || null;
}

/* Invite and password-recovery links arrive as a URL fragment carrying a
   one-time token, and Supabase sends them to the project's configured Site URL,
   which is not necessarily the page that knows what to do with them. Without
   this, an invited person lands on the dashboard or the sign-in form with a
   valid session but no password, and can never sign in again.

   Route any such fragment to the page that exists to handle it, preserving the
   fragment so the token survives the hop. Runs before anything else on every
   protected page, and on login.html. */
export function routeAuthFragment() {
  const h = location.hash || '';
  // A live invite/recovery token, OR the error fragment Supabase sends back when
  // that token has expired or was already used. Both belong on the same page:
  // one so a password can be set, the other so the person is told why the link
  // did not work instead of staring at a sign-in form they have no password for.
  const isAuthLink = /[#&]type=(invite|recovery|signup)/.test(h);
  const isAuthError = /[#&](error|error_code)=/.test(h);
  if (!isAuthLink && !isAuthError) return false;
  if (location.pathname.endsWith('accept-invite.html')) return false;
  location.replace('./accept-invite.html' + h);
  return true;
}

export async function requireAuth(redirect = './login.html') {
  if (routeAuthFragment()) throw new Error('Redirecting to invite acceptance');
  const user = await getCurrentUser();
  if (!user) {
    // remember where to return after login
    sessionStorage.setItem('postLoginRedirect', location.pathname + location.search);
    location.href = redirect;
    throw new Error('Redirecting to login');
  }

  // If the session ends while the page is open (expiry or sign-out elsewhere),
  // redirect instead of letting later queries silently fall back to the anon
  // role and return empty results.
  const supabase = await getSupabase();
  supabase.auth.onAuthStateChange((_event, session) => {
    clearRoleCache();
    if (!session && !location.pathname.endsWith('login.html')) {
      sessionStorage.setItem('postLoginRedirect', location.pathname + location.search);
      location.href = redirect;
    }
  });

  return user;
}

/* ===== Roles (Phase 1C) =====
   The role is resolved from the server-authoritative user_roles table through
   a narrow RPC. JWT role claims are deliberately ignored because they can stay
   stale after a demotion.

   This is a UI convenience ONLY. RLS is the real enforcement: every policy
   resolves the role server-side and a forged claim here buys nothing, because
   the browser never gets to choose what the database believes. Hiding a button
   is about not showing people controls that will fail, not about security.

   Unknown or failed role resolution is deny, including in the UI. */
let __roleCache;

export async function getUserRole() {
  if (__roleCache !== undefined) return __roleCache;
  const supabase = await getSupabase();
  const { data, error } = await supabase.rpc('current_app_role_v1');
  if (error) return (__roleCache = null);
  return (__roleCache = (data === 'viewer' || data === 'editor' || data === 'admin') ? data : null);
}

export async function isAdmin()  { return (await getUserRole()) === 'admin'; }
export async function canWrite() { const r = await getUserRole(); return r === 'editor' || r === 'admin'; }
export async function canDelete() { return (await getUserRole()) === 'admin'; }
export async function canAdminPage() { return (await getUserRole()) === 'admin'; }

export function clearRoleCache() { __roleCache = undefined; }

export async function signIn(email, password) {
  const supabase = await getSupabase();
  const { data, error } = await supabase.auth.signInWithPassword({ email, password });
  if (error) throw error;
  return data.user;
}

export async function signOut() {
  const supabase = await getSupabase();
  await supabase.auth.signOut();
  location.href = './login.html';
}

export function wireLogoutButton() {
  document.getElementById('logoutBtn')?.addEventListener('click', signOut);
}
