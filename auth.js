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
    if (!session && !location.pathname.endsWith('login.html')) {
      sessionStorage.setItem('postLoginRedirect', location.pathname + location.search);
      location.href = redirect;
    }
  });

  return user;
}

/* ===== Roles (Build 8) =====
   The role lives in the `user_role` claim of the access token, stamped by the
   custom access token auth hook.

   This is a UI convenience ONLY. RLS is the real enforcement: every policy
   resolves the role server-side and a forged claim here buys nothing, because
   the browser never gets to choose what the database believes. Hiding a button
   is about not showing people controls that will fail, not about security.

   Tokens minted before the hook was enabled carry no claim. Those resolve to
   null here, and `canX()` below then falls back to permissive so that a
   pre-hook session is never worse off than it was before this build. The
   database is still the gate in that case, so a non-admin cannot actually
   delete anything even though the button is visible to them. */
let __roleCache;

export async function getUserRole() {
  if (__roleCache !== undefined) return __roleCache;
  const supabase = await getSupabase();
  const { data: { session } } = await supabase.auth.getSession();
  const token = session?.access_token;
  if (!token) return (__roleCache = null);
  try {
    // Decode the JWT payload. No verification here on purpose: this value is
    // never trusted for access control, only for what to render.
    const payload = JSON.parse(
      decodeURIComponent(
        atob(token.split('.')[1].replace(/-/g, '+').replace(/_/g, '/'))
          .split('').map(c => '%' + c.charCodeAt(0).toString(16).padStart(2, '0')).join('')
      )
    );
    const r = payload.user_role;
    return (__roleCache = (r === 'viewer' || r === 'editor' || r === 'admin') ? r : null);
  } catch {
    return (__roleCache = null);
  }
}

export async function isAdmin()  { return (await getUserRole()) === 'admin'; }
export async function canWrite() { const r = await getUserRole(); return r === null || r === 'editor' || r === 'admin'; }
// Unknown role (pre-hook token) resolves permissive; RLS still enforces.
export async function canDelete() { const r = await getUserRole(); return r === null || r === 'admin'; }
export async function canAdminPage() { const r = await getUserRole(); return r === null || r === 'admin'; }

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
