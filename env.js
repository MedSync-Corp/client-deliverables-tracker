import { ENVIRONMENT_MANIFEST } from './environment-manifest.js';
import { assertStagingManifest } from './lib/environment-guard.js';

let runtimeEnvironment;

export function getRuntimeEnvironment() {
  if (runtimeEnvironment) return runtimeEnvironment;
  runtimeEnvironment = assertStagingManifest(ENVIRONMENT_MANIFEST, {
    currentOrigin: globalThis.location?.origin,
  });
  return runtimeEnvironment;
}

export const SUPABASE_URL = ENVIRONMENT_MANIFEST.supabaseUrl || '';
export const SUPABASE_ANON_KEY = ENVIRONMENT_MANIFEST.publishableKey || '';
