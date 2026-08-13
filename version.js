// Deploy marker.
//
// BUMP THIS ON EVERY DEPLOY. One line, one file.
//
// Why this shape: GitHub Pages has no build step and ES module specifiers are
// static, so there is nothing that can stamp a hash into the bundle at build
// time. The usual two-file pattern (a constant in the bundle plus a separate
// version.json fetched at runtime) can drift, and when it drifts it nags every
// user to reload forever. Here the bundled constant and the fetched marker are
// THE SAME FILE: version.js is imported normally for the constant, and also
// re-fetched as text with cache:'no-store' and regexed for the same literal.
// They cannot disagree, so a false "reload" prompt is not reachable.
//
// Failure mode if someone forgets to bump it: the banner simply never appears,
// which is the same behaviour as before this file existed. It fails quiet, not
// loud, and it can never move a number.
export const APP_VERSION = '2026-08-12-build9a';

// Matches the literal above in the raw text of this file.
const VERSION_RE = /APP_VERSION\s*=\s*'([^']+)'/;

export async function fetchDeployedVersion() {
  try {
    const res = await fetch(`./version.js?cb=${Date.now()}`, { cache: 'no-store' });
    if (!res.ok) return null;
    const txt = await res.text();
    return VERSION_RE.exec(txt)?.[1] ?? null;
  } catch {
    return null; // offline or blocked: stay quiet
  }
}
