// Run with node --test performance.cjs. Timings are observations, never CI gates.
// Use the same Chromium, machine and preview setup on both revisions.
const test = require('node:test');
const assert = require('node:assert/strict');
const { fixture } = require('./fixture.cjs');

test('Overview startup, retained JS heap, resize and navigation', async t => {
  const { open } = await fixture(t);
  const samples = [];
  for (let run = 0; run < 6; run++) {
    const page = await open(1440);
    const scripts = [];
    const reads = new Map();
    page.on('request', request => {
      if (request.resourceType() === 'script') scripts.push(request);
      const { pathname, search } = new URL(request.url());
      if (request.method() !== 'GET' || !pathname.startsWith('/api/')) return;
      const key = pathname + search;
      reads.set(key, (reads.get(key) || 0) + 1);
    });
    const session = await page.context().newCDPSession(page);
    const start = performance.now();
    await page.goto('/#overview');
    await page.locator('.weekly-metric, .weekly-steady').first().waitFor();
    const startupMs = performance.now() - start;
    await page.waitForLoadState('networkidle');
    const apiReads = [...reads.values()].reduce((sum, count) => sum + count, 0);
    assert.deepEqual([...reads].filter(([, count]) => count > 1), [], 'Duplicate cold-start API reads');
    assert.ok(apiReads <= 14, `Overview started ${apiReads} reads. Review the request budget.`);
    assert.ok(scripts.length <= 30, 'Review new startup scripts before increasing the budget');
    await session.send('HeapProfiler.collectGarbage');
    const { usedSize } = await session.send('Runtime.getHeapUsage');
    const sizes = await Promise.all(scripts.map(async request => (await (await request.response()).body()).length));
    const scriptBytes = sizes.reduce((sum, bytes) => sum + bytes, 0);
    const nodes = await page.evaluate(() => document.querySelectorAll('*').length);
    const resizeMs = await page.evaluate(() => {
      const start = performance.now();
      for (let i = 0; i < 5; i++) window.dispatchEvent(new Event('resize'));
      return (performance.now() - start) / 5;
    });
    const navigation = performance.now();
    await page.click('#sidebar [data-view=commands]');
    await page.locator('#cmdMaster').waitFor();
    const navigationMs = performance.now() - navigation;
    const overviewTimers = await page.evaluate(() => SwiftBotLifecycle.activeTimerCount('overview'));
    assert.equal(overviewTimers, 0);
    // Compare the same settled destination after one warm-up round trip and four more.
    async function retained() {
      await session.send('HeapProfiler.collectGarbage');
      const { jsEventListeners, nodes } = await session.send('Memory.getDOMCounters');
      const { usedSize } = await session.send('Runtime.getHeapUsage');
      return { jsEventListeners, nodes, usedSize };
    }
    async function roundTrip() {
      await page.click('#sidebar [data-view=overview]');
      await page.locator('.weekly-metric, .weekly-steady').first().waitFor();
      await page.click('#sidebar [data-view=commands]');
      await page.locator('#cmdMaster').waitFor();
    }
    await roundTrip();
    const warm = await retained();
    for (let i = 0; i < 4; i++) await roundTrip();
    const final = await retained();
    if (run) samples.push({ startupMs, apiReads, scripts: scripts.length, scriptBytes, nodes, heapBytes: usedSize,
      resizeMs, navigationMs, overviewTimers, retainedHeapDelta: final.usedSize - warm.usedSize,
      retainedNodeDelta: final.nodes - warm.nodes, listenerDelta: final.jsEventListeners - warm.jsEventListeners });
    await page.close();
  }
  const median = key => samples.map(sample => sample[key]).sort((a, b) => a - b)[2];
  const report = Object.fromEntries(Object.keys(samples[0]).map(key => [key, median(key)]));
  t.diagnostic(JSON.stringify(report));
  // Median deltas filter occasional GC noise. No elapsed-time or heap threshold.
  assert.ok(report.listenerDelta <= 0, 'Repeated navigation retained event listeners');
  assert.ok(report.retainedNodeDelta <= 0, 'Repeated navigation retained DOM nodes');
});
