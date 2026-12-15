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

  test('A refused logout keeps the active surface usable until sign-out succeeds ' + name, async t => {
    const { open } = await fixture(t, { engine });
    for (const member of [false, true]) {
      const p = await open(member ? 390 : 1440);
      const logout = member ? '#memberLogout' : '#sidebarLogout';
      const content = member ? '#memberPeriod' : '#cmdMaster';
      await p.goto(member ? '/auth/discord/login?as=member' : '/#commands');
      if (member) await p.click('[data-member-app=replay]');
      await p.waitForSelector(content);
      p.writeStatus = 503;
      await p.click(logout);
      await p.waitForSelector('#message:has-text("confirm sign-out")');
      assert.ok(await p.isVisible(content));
      assert.ok(await p.isEnabled(logout));
      assert.equal(await p.isVisible('#authScreen'), false);
      assert.equal(p.writes.length, 1);
      p.writeStatus = 0;
      await p.click(logout);
      await p.waitForSelector('#authScreen:visible');
      assert.equal(await p.locator('#memberContent > *').count(), 0);
      assert.equal(await p.locator('#appShell.active, #memberHome:visible').count(), 0);
      assert.deepEqual(p.writes.map(r => new URL(r.url()).pathname), ['/auth/logout', '/auth/logout']);
      assert.equal(await p.evaluate(() => SwiftBotLifecycle.getActiveView()), null);
      await p.close();
    }
  });

  test('Sign-in options recover locally without writing or changing the requested page ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    let attempts = 0;
    await p.route('**/api/me', r => r.fulfill({ status: 401, json: { error: 'unauthorized' } }));
    await p.route('**/api/auth/options', r => r.fulfill(++attempts === 1
      ? { status: 503, json: {} } : { json: { discordEnabled: true, localEnabled: true } }));
    await p.goto('/#activity');
    await p.click('#authFeedbackReadNotice button');
    await p.click('#authShowPassword');
    assert.ok(await p.isVisible('#localAuthForm'));
    assert.equal(await p.evaluate(() => document.activeElement.id), 'localAuthUsername');
    assert.equal(await p.locator('#authFeedbackReadNotice').count(), 0);
    await p.click('#localAuthSubmit');
    assert.match(await p.innerText('#authFeedback'), /Enter the username/);
    assert.equal(new URL(p.url()).hash, '#activity');
    assert.equal(attempts, 2);
    assert.equal(p.writes.length, 0);
  });

  test('Removing a fixture passkey names it, defaults to Cancel and permits a deliberate retry ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    let removed = false;
    await p.route('**/auth/passkeys/list', r => r.fulfill({ json: { credentials: removed ? [] :
      [{ id: 'fixture', name: 'Preview Mac', createdAt: '2026-12-01T00:00:00Z' }] } }));
    await p.goto('/#userprefs');
    await p.click('#prefsManagePasskeys');
    const remove = '[data-remove-passkey]';
    await p.click(remove);
    await p.waitForSelector('#confirmCancel:focus');
    assert.match(await p.innerText('#confirmMessage'), /Preview Mac/);
    await p.keyboard.press('Escape');
    await p.waitForSelector('#confirmOverlay:not(.active)', { state: 'attached' });
    assert.equal(p.writes.length, 0);
    p.writeStatus = 503;
    await p.click(remove);
    await p.click('#confirmOK');
    await p.waitForSelector('#prefsPasskeyFeedback:has-text("503")');
    assert.ok(await p.isEnabled(remove));
    assert.equal(p.writes.length, 1);
    p.writeStatus = 0;
    removed = true;
    await p.click(remove);
    await p.click('#confirmOK');
    await p.waitForSelector('#prefsPasskeys .prefs-chip:has-text("Not set up")');
    assert.equal(await p.locator(remove).count(), 0);
    assert.deepEqual(p.writes.map(r => new URL(r.url()).pathname), ['/auth/passkeys/remove', '/auth/passkeys/remove']);
    assert.deepEqual(p.writes[0].postDataJSON(), { id: 'fixture' });
  });
}
