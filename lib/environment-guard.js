const PROJECT_REF = /^[a-z]{20}$/;
const SHA = /^[0-9a-f]{40}$/;

export class EnvironmentBoundaryError extends Error {
  constructor(code, message) {
    super(message);
    this.name = 'EnvironmentBoundaryError';
    this.code = code;
  }
}

function assert(condition, code, message) {
  if (!condition) throw new EnvironmentBoundaryError(code, message);
}

export function assertStagingManifest(manifest, { currentOrigin, denylist } = {}) {
  assert(manifest && Object.getPrototypeOf(manifest) === Object.prototype,
    'MANIFEST_INVALID', 'Environment manifest must be a plain object.');

  const exactKeys = [
    'allowedOrigin', 'authIssuer', 'environment', 'migrationHead',
    'projectRef', 'publishableKey', 'releaseSha', 'schemaVersion',
    'supabaseUrl', 'syntheticOnly', 'writersEnabled',
  ];
  const actualKeys = Object.keys(manifest).sort();
  assert(JSON.stringify(actualKeys) === JSON.stringify(exactKeys),
    'MANIFEST_SHAPE_INVALID', 'Environment manifest keys are not exact.');
  assert(manifest.schemaVersion === 1, 'MANIFEST_VERSION_INVALID', 'Unsupported manifest version.');
  assert(manifest.environment === 'staging', 'ENVIRONMENT_NOT_STAGING', 'Only staging is accepted.');
  assert(PROJECT_REF.test(manifest.projectRef), 'PROJECT_REF_INVALID', 'Staging project ref is invalid.');
  assert(manifest.supabaseUrl === `https://${manifest.projectRef}.supabase.co`,
    'SUPABASE_URL_MISMATCH', 'Supabase URL does not match the project ref.');
  assert(manifest.authIssuer === `${manifest.supabaseUrl}/auth/v1`,
    'AUTH_ISSUER_MISMATCH', 'Auth issuer does not match the staging Supabase URL.');
  assert(typeof manifest.publishableKey === 'string' &&
    (manifest.publishableKey.startsWith('sb_publishable_') || manifest.publishableKey.startsWith('eyJ')),
  'PUBLISHABLE_KEY_INVALID', 'A Supabase publishable key is required.');
  assert(/^https:\/\/.+/.test(manifest.allowedOrigin) || /^http:\/\/127\.0\.0\.1:\d+$/.test(manifest.allowedOrigin),
    'ORIGIN_INVALID', 'Allowed origin must be HTTPS or the exact loopback test origin.');
  assert(SHA.test(manifest.releaseSha), 'RELEASE_SHA_INVALID', 'Release SHA must be an exact commit.');
  assert(/^\d{14}$/.test(manifest.migrationHead), 'MIGRATION_HEAD_INVALID', 'Migration head is invalid.');
  assert(manifest.syntheticOnly === true, 'SYNTHETIC_ONLY_REQUIRED', 'Staging must be synthetic-only.');
  assert(manifest.writersEnabled === false, 'WRITERS_MUST_BE_DISABLED', 'External writers must remain disabled.');

  if (currentOrigin !== undefined) {
    assert(currentOrigin === manifest.allowedOrigin, 'ORIGIN_MISMATCH', 'Browser origin is outside staging.');
  }

  if (denylist) {
    assert(Array.isArray(denylist.projectRefs) && Array.isArray(denylist.origins),
      'DENYLIST_INVALID', 'Production denylist is malformed.');
    assert(!denylist.projectRefs.includes(manifest.projectRef),
      'PRODUCTION_PROJECT_DENIED', 'Production project ref is prohibited.');
    assert(!denylist.origins.includes(manifest.supabaseUrl) && !denylist.origins.includes(manifest.allowedOrigin),
      'PRODUCTION_ORIGIN_DENIED', 'Production origin is prohibited.');
  }

  return Object.freeze({ ...manifest });
}
