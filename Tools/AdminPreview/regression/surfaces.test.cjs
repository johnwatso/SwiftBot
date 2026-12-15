const test = require('node:test');
const assert = require('node:assert/strict');
const { fixture, webkit } = require('./fixture.cjs');

for (const engine of [undefined, webkit]) {
  const name = engine ? 'WebKit' : 'Chromium';
  test('Overview retries only weekly data and labels cached results accurately ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    let weekly = 0, overview = 0;
    p.on('request', request => { if (new URL(request.url()).pathname === '/api/overview') overview++; });
    await p.route('**/api/analytics?period=7d', route => ++weekly % 2
      ? route.fulfill({ status: 503, json: {} }) : route.fallback());
    await p.goto('/');
    const retry = '#weeklyMetricsReadNotice button';
    await p.waitForSelector(retry);
    assert.doesNotMatch(await p.innerText('#weeklyPeriod'), /cached/);
    await p.click(retry);
    await p.waitForSelector('.weekly-metric');
    assert.equal(overview, 1);
    await p.evaluate(() => loadOverviewUsage());
    assert.match(await p.innerText('#weeklyPeriod'), /cached/);
    assert.ok(await p.isVisible('.weekly-metric'));
    await p.click(retry);
    await p.waitForSelector('#weeklyMetricsReadNotice', { state: 'detached' });
    assert.doesNotMatch(await p.innerText('#weeklyPeriod'), /cached/);
    assert.equal(weekly, 4);
    assert.equal(overview, 1);
    assert.equal(p.writes.length, 0);
  });

  test('Overview keeps service severity, keyboard focus and expanded details on refresh ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open();
    await p.route('**/api/overview', async route => {
      const data = await (await route.fetch()).json();
      data.health.state = 'healthy';
      data.health.attention = [];
      await route.fulfill({ json: data });
    });
    await p.goto('/');
    await p.waitForSelector('#opsAttentionInline [data-review-view=patchy]');
    await p.click('#opsDiagnostics summary');
    await p.focus('[data-activity-filter=all]');
    await p.keyboard.press('ArrowRight');
    await p.evaluate(() => loadOverview());
    assert.equal(await p.getAttribute('#opsOverall', 'data-state'), 'critical');
    assert.match(await p.innerText('#opsOverallTitle'), /Needs attention/);
    assert.equal(await p.locator('#opsDiagnostics[open]').count(), 1);
    assert.equal(await p.locator('[data-activity-filter=voice]:focus[aria-pressed=true]').count(), 1);
    assert.equal(await p.locator('#overviewActivityFilters [tabindex="0"]').count(), 1);
    assert.equal(await p.locator('#opsRow, #weeklyInsights').count(), 0);
    assert.equal(p.writes.length, 0);
  });
}
