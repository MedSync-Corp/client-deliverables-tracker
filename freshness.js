// freshness.js: retires "is your screen up to date?" from the SOP.
//
// Three separate staleness problems, three separate fixes:
//   1. The page snapshots at load and never refetches. -> "Data as of HH:MM"
//      plus an explicit Refresh control, so the age of what you are reading is
//      always on screen instead of being assumed.
//   2. A tab left open all day keeps showing morning numbers. -> refetch when
//      the tab becomes visible again after being hidden longer than STALE_MS.
//   3. A tab open since before a deploy runs old JS forever, and old JS can
//      compute different numbers. -> compare the deployed version marker
//      against the one bundled in this page and offer a reload.
//
// Display only. Nothing here reads or writes a number.
import { APP_VERSION, fetchDeployedVersion } from './version.js';

const STALE_MS = 3 * 60 * 1000; // hidden longer than this => refetch on return
const DASH_TZ = 'America/New_York';

let __lastLoadedAt = null;
let __reloadBannerShown = false;

const timeFmt = new Intl.DateTimeFormat('en-US', {
  timeZone: DASH_TZ, hour: '2-digit', minute: '2-digit', hour12: true
});

function renderStamp() {
  const el = document.getElementById('dataAsOf');
  if (!el || !__lastLoadedAt) return;
  // Always New York time, so two people in different zones read the SAME clock.
  el.textContent = `Data as of ${timeFmt.format(__lastLoadedAt)} ET`;
  el.title = `Fetched ${__lastLoadedAt.toLocaleString()} (your local time)`;
}

/** Call at the end of every successful page load/refetch. */
export function markDataLoaded() {
  __lastLoadedAt = new Date();
  renderStamp();
}

function showReloadBanner() {
  if (__reloadBannerShown) return;
  __reloadBannerShown = true;
  const bar = document.createElement('div');
  bar.className = 'fixed bottom-4 left-1/2 -translate-x-1/2 z-50 flex items-center gap-3 ' +
    'bg-indigo-600 text-white text-sm px-4 py-2.5 rounded-full shadow-lg';
  bar.innerHTML = `
    <span>A newer version of this dashboard is available.</span>
    <button type="button" data-reload class="px-3 py-1 rounded-full bg-white text-indigo-700 font-medium hover:bg-indigo-50">Reload</button>
    <button type="button" data-dismiss aria-label="Dismiss" class="opacity-80 hover:opacity-100">&times;</button>`;
  bar.querySelector('[data-reload]').onclick = () => location.reload();
  bar.querySelector('[data-dismiss]').onclick = () => bar.remove();
  document.body.appendChild(bar);
}

async function checkDeployedVersion() {
  const deployed = await fetchDeployedVersion();
  if (deployed && deployed !== APP_VERSION) showReloadBanner();
}

/**
 * Wire freshness for a page.
 * @param {() => (void|Promise<void>)} refetch  re-runs this page's data load.
 */
export function wireFreshness(refetch) {
  const btn = document.getElementById('refreshData');
  if (btn) {
    btn.addEventListener('click', async () => {
      btn.disabled = true;
      const prev = btn.textContent;
      btn.textContent = 'Refreshing...';
      try { await refetch(); } finally { btn.disabled = false; btn.textContent = prev; }
      checkDeployedVersion();
    });
  }

  let hiddenSince = null;
  document.addEventListener('visibilitychange', async () => {
    if (document.hidden) { hiddenSince = Date.now(); return; }
    const away = hiddenSince ? Date.now() - hiddenSince : 0;
    hiddenSince = null;
    checkDeployedVersion();
    if (away > STALE_MS) await refetch();
  });

  checkDeployedVersion();
  renderStamp();
}
