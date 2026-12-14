const { spawn } = require('node:child_process');
const { createInterface } = require('node:readline');
const assert = require('node:assert/strict');
const { chromium, webkit } = require('playwright-core');

const now = Date.parse('2026-12-14T07:30:00Z');
async function fixture(t, { engine = chromium, standby = false } = {}) {
  const server = spawn(process.execPath, [require.resolve('./preview.cjs')], {
    env: { PATH: process.env.PATH, TZ: 'Pacific/Auckland', FIXED_NOW: String(now),
      PORT: '0', HOST: '127.0.0.1', STANDBY: standby ? '1' : '' },
    stdio: ['ignore', 'pipe', 'inherit']
  });
  t.after(() => server.kill());
  const output = createInterface({ input: server.stdout });
  let line;
  for await (line of output) if (line.startsWith('Admin WebUI preview on ')) break;
  const origin = String(line).match(/http:\/\/127\.0\.0\.1:\d+$/)?.[0];
  assert.ok(origin, 'Expected local preview child to bind its own port');
  const browser = await engine.launch();
  t.after(() => browser.close());
  async function open(width = 1440, colorScheme = 'light') {
    const page = await browser.newPage({
      baseURL: origin, serviceWorkers: 'block', reducedMotion: 'reduce', locale: 'en-NZ',
      timezoneId: 'Pacific/Auckland', colorScheme, hasTouch: width < 600,
      viewport: { width, height: width < 600 ? 844 : 940 }
    });
    const errors = [];
    page.on('pageerror', error => errors.push(error.message));
    t.after(() => assert.deepEqual(errors, []));
    page.setDefaultTimeout(5000);
    await page.clock.setFixedTime(now);
    page.writes = [];
    await page.route('**/*', route => {
      const request = route.request();
      if (new URL(request.url()).origin !== origin) {
        return request.resourceType() === 'image'
          ? route.fulfill({ contentType: 'image/svg+xml', body: '<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32"><circle r="16" cx="16" cy="16" fill="#8292ae"/></svg>' })
          : route.abort();
      }
      if (request.method() !== 'GET') {
        page.writes.push(request);
        return route.fulfill({ status: page.writeStatus || 200, json: page.writeStatus ? { error: 'Fixture refused' } : { ok: true } });
      }
      return route.continue();
    });
    return page;
  }
  return { open };
}
module.exports = { fixture, webkit };
