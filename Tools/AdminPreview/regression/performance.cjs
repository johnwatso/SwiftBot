// Run with node --test performance.cjs. Timings are observations, never CI gates.
// Use the same Chromium, machine and preview setup on both revisions.
const test = require('node:test');
const { fixture } = require('./fixture.cjs');

test('Overview startup, retained JS heap, resize and navigation', async t => {
  const { open } = await fixture(t);
  const samples = [];
  for (let run = 0; run < 6; run++) {
    const page = await open(1440);
    const reads = new Map();
    page.on('request', request => {
      const { pathname, search } = new URL(request.url());
      if (request.method() !== 'GET' || !pathname.startsWith('/api/')) return;
      const key = pathname + search;
      reads.set(key, (reads.get(key) || 0) + 1);
    });
    const session = await page.context().newCDPSession(page);
    const start = performance.now();
    await page.goto('/#overview');
    await page.waitForSelector('.weekly-metric, .weekly-steady');
    const startupMs = performance.now() - start;
    await page.waitForLoadState('networkidle');
    const apiReads = [...reads.values()].reduce((sum, count) => sum + count, 0);
    await session.send('HeapProfiler.collectGarbage');
    const { usedSize } = await session.send('Runtime.getHeapUsage');
    const nodes = await page.evaluate(() => document.querySelectorAll('*').length);
    const resizeMs = await page.evaluate(() => {
      const start = performance.now();
      for (let i = 0; i < 5; i++) window.dispatchEvent(new Event('resize'));
      return (performance.now() - start) / 5;
    });
    const navigation = performance.now();
    await page.click('#sidebar [data-view=commands]');
    await page.waitForSelector('#cmdMaster');
    const navigationMs = performance.now() - navigation;
    const overviewTimers = await page.evaluate(() => SwiftBotLifecycle.activeTimerCount('overview'));
    if (run) samples.push({ startupMs, apiReads, nodes, heapBytes: usedSize, resizeMs, navigationMs, overviewTimers });
    await page.close();
  }
  const median = key => samples.map(sample => sample[key]).sort((a, b) => a - b)[2];
  t.diagnostic(JSON.stringify(Object.fromEntries(Object.keys(samples[0]).map(key => [key, median(key)]))));
});
