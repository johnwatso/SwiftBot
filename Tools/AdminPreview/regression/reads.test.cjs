const test = require('node:test');
const assert = require('node:assert/strict');
const { fixture } = require('./fixture.cjs');

test('H6 delayed reads, 503 recovery, simulation and lifecycle', async t => {
  const { open } = await fixture(t);
  const p = await open();
  for (const [view, ready] of [['commands','#cmdMaster'], ['automations','#automationsRules .ub-item'], ['expressions','.expr-row'], ['activity','#logsPanels .ub-item']]) {
    let release;
    const gate = new Promise(resolve => { release = resolve; });
    const match = '**/api/' + view + '*';
    await p.route(match, async route => {
      await gate;
      await route.fulfill({ status: 503, json: { error: 'Fixture unavailable' } });
    });
    await p.goto('about:blank');
    await p.goto('/#' + view);
    await p.waitForSelector('[id$=ReadNotice][role=status]:visible');
    release();
    const retry = p.locator('[id$=ReadNotice][role=alert] button:visible');
    await retry.waitFor();
    assert.equal(await p.locator(ready).count(), 0);
    await p.unroute(match);
    await retry.click();
    await p.locator(ready).first().waitFor();
    assert.equal(await retry.count(), 0);
  }
  assert.equal(await p.evaluate(() => SwiftBotLifecycle.activeTimerCount('activity')), 1);
  await p.click('#sidebar [data-view=automations]');
  assert.equal(await p.evaluate(() => SwiftBotLifecycle.activeTimerCount('activity')), 0);
  await p.route('**/api/automations/simulate', r => r.fulfill({ json: {
    input: r.request().postDataJSON().input,
    result: { triggerMatched: true, filtersMatched: true, filterTraces: [], stepTraces: [] }
  }}));
  await p.locator('#automationsRules .ub-item-main').first().click();
  await p.click('#automationEditorSimulate');
  await p.click('#simRun');
  await p.waitForSelector('#simResult:has-text("Would run") svg');
  assert.ok(await p.isEnabled('#simRun'));
  // M7: validation outcome uses the shared token-driven .inline-result, not literal colours.
  await p.click('#automationEditorValidate');
  const ok = p.locator('#automationValidationFeedback .inline-result.is-ok');
  await ok.waitFor();
  assert.equal(await ok.innerText(), 'Valid');
  assert.equal(await ok.evaluate(el => el.getAttribute('style')), null);
});

test('H4 member games and recent stay inside memberHome', async t => {
  const { open } = await fixture(t);
  const p = await open(390);
  await p.goto('/auth/discord/login?as=member');
  await p.click('[data-member-app=clips]');
  for (const width of [390,320,1024,1440]) {
    await p.setViewportSize({ width, height: 844 });
    for (const layout of ['games','recent']) {
      const button = p.locator('[data-clip-layout=' + layout + ']');
      await button.click();
      await p.waitForSelector('[data-clip-layout=' + layout + '].active');
      assert.ok(await p.locator('#memberHome').evaluate(e => e.scrollWidth <= e.clientWidth + 1), width + layout);
      assert.ok(await button.evaluate(e => e.getBoundingClientRect().right <= innerWidth));
    }
  }
});
