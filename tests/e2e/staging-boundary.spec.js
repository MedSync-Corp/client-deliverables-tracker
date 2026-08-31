import { expect, test } from '@playwright/test';

test('built login surface stays on loopback and contains no Production identifiers', async ({ page }) => {
  const requests = [];
  page.on('request', (request) => requests.push(request.url()));
  await page.route('**/*', async (route) => {
    const url = new URL(route.request().url());
    if (url.hostname === '127.0.0.1') await route.continue();
    else await route.abort('blockedbyclient');
  });
  const response = await page.goto('/login.html');
  expect(response?.ok()).toBeTruthy();
  await expect(page.getByRole('heading', { name: 'Sign in' })).toBeVisible();
  const html = await page.content();
  expect(html).not.toContain('inspwdgteuhqscoimroo');
  expect(requests.every((url) => new URL(url).hostname === '127.0.0.1')).toBeTruthy();
});

test('built environment manifest is synthetic staging and writers remain disabled', async ({ request }) => {
  const response = await request.get('/environment-manifest.js');
  expect(response.ok()).toBeTruthy();
  const body = await response.text();
  expect(body).toContain('"environment": "staging"');
  expect(body).toContain('"syntheticOnly": true');
  expect(body).toContain('"writersEnabled": false');
  expect(body).not.toContain('inspwdgteuhqscoimroo');
});
