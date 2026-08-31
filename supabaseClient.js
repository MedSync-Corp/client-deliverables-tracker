import { getRuntimeEnvironment } from './env.js';

let _supabase = null;
export function supabaseReady(){
  try { getRuntimeEnvironment(); return true; } catch { return false; }
}
export async function getSupabase(){
  if(_supabase) return _supabase;
  const environment = getRuntimeEnvironment();
  const mod = await import('./vendor/supabase-client.js');
  _supabase = mod.createClient(environment.supabaseUrl, environment.publishableKey, {
    auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true },
  });
  return _supabase;
}
