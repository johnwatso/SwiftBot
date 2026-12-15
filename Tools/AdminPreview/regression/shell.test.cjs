const test = require('node:test');
const assert = require('node:assert/strict');
const { fixture, webkit } = require('./fixture.cjs');

for (const engine of [undefined, webkit]) {
  const name = engine ? 'WebKit' : 'Chromium';
  test('Retired bookmarks fall back to Overview with live activity and diagnostics ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    for (const route of ['diagnostics', 'section']) {
      await p.goto('about:blank');
      await p.goto('/#' + route);
      await p.waitForSelector('#sidebar [data-view=overview][aria-current=page]', { state: 'attached' });
      assert.equal(new URL(p.url()).hash, '');
      assert.deepEqual(await p.locator('.content > .view:visible').evaluateAll(nodes => nodes.map(n => n.id)), ['overviewView']);
      await p.waitForSelector('#opsActivity > *');
      await p.locator('#opsDiagnostics summary').click();
      await p.waitForSelector('#opsDiagnostics[open] .ops-diag-label:has-text("Hide details")');
    }
    await p.goto('/#swiftmesh');
    await p.locator('#swiftmeshView .ub-group-head').first().waitFor();
    assert.equal(p.writes.length, 0);
  });

  test('Automation simulation can retry a refusal without losing the rule or sample ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    await p.goto('/#automations');
    await p.locator('#automationsRules .ub-item-main').first().click();
    await p.fill('#autoName', 'Draft rule');
    await p.click('#automationEditorSimulate');
    await p.fill('#simUsername', 'Taylor');
    const calls = [];
    await p.route('**/api/automations/simulate', route => {
      const body = route.request().postDataJSON();
      calls.push(body);
      return route.fulfill(calls.length === 1 ? { status: 503, json: { error: 'Simulation unavailable' } }
        : { json: { input: body.input, result: { triggerMatched: true, filtersMatched: true, filterTraces: [], stepTraces: [] } } });
    });
    await p.click('#simRun');
    await p.waitForSelector('#simResult:has-text("Simulation unavailable")');
    await p.click('#simRun');
    await p.waitForSelector('#simResult:has-text("Would run")');
    assert.equal(calls.length, 2);
    assert.equal(calls[0].rule.name, 'Draft rule');
    assert.equal(calls[0].input.username, 'Taylor');
    assert.deepEqual(calls[1], calls[0]);
    await p.keyboard.press('Escape');
    assert.equal(p.writes.length, 0);
  });

  test('SwiftMesh and Moderation polling belongs to the current route ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open();
    const count = view => p.evaluate(key => SwiftBotLifecycle.activeTimerCount(key), view);
    await p.goto('/#swiftmesh');
    await p.locator('#swiftmeshView .ub-group-head').first().waitFor();
    assert.equal(await count('swiftmesh'), 2);
    await p.goto('/#moderation');
    await p.locator('#moderationTop > *').first().waitFor();
    assert.equal(await count('swiftmesh'), 0);
    assert.equal(await count('moderation'), 1);
    await p.click('#moderationRefresh');
    await p.waitForSelector('#moderationRefresh:enabled');
    assert.equal(await count('moderation'), 1);
    await p.click('#hub-all');
    await p.waitForSelector('#autoAllSearch');
    assert.equal(await count('moderation'), 0);
    await p.goBack();
    await p.waitForSelector('#hub-moderation[aria-selected=true]');
    assert.equal(await count('moderation'), 1);
    await p.goto('/#swiftmesh');
    await p.waitForSelector('#swiftmeshView:visible');
    assert.equal(await count('moderation'), 0);
    assert.equal(await count('swiftmesh'), 2);
    assert.equal(p.writes.length, 0);
    await p.click('#sidebarLogout');
    await p.waitForSelector('#authScreen:visible');
    assert.equal(await count('swiftmesh'), 0);
    assert.equal(await p.evaluate(() => SwiftBotLifecycle.getActiveView()), null);
  });

  test('Settings access and personality keep a refused draft retryable ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open();
    await p.goto('/#settings');
    await p.waitForSelector('#setEditAccess');
    await p.waitForLoadState('networkidle');
    await p.click('#setEditAccess');
    await p.route('**/api/access/update', route => route.fulfill({ status: 503, json: { error: 'update_failed' } }), { times: 1 });
    await p.click('#accessSave');
    await p.waitForSelector('#editorError:has-text("SwiftMesh primary")');
    await p.waitForSelector('#accessSave:enabled');
    await p.route('**/api/access', route => route.fulfill({ status: 503, json: { error: 'Offline' } }), { times: 1 });
    await p.click('#accessSave');
    await p.click('#settingsPanelsReadNotice button');
    await p.waitForSelector('#settingsPanelsReadNotice', { state: 'detached' });
    assert.equal(p.writes.length, 1);
    assert.equal(p.writes[0].postDataJSON().restrictToListedUsers, false);
    await p.click('#setAIPersonality');
    await p.fill('#aiPromptInput', 'Retain this personality');
    p.writeStatus = 503;
    await p.click('#aiPromptSave');
    await p.waitForSelector('#editorError:visible');
    assert.equal(await p.inputValue('#aiPromptInput'), 'Retain this personality');
    assert.ok(await p.isEnabled('#aiPromptSave'));
    await p.keyboard.press('Escape');
  });

  test('Commands search and music settings survive refusal and cancel ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    await p.goto('/#commands');
    await p.waitForSelector('#cmdMaster');
    await p.fill('#commandsSearch', 'music');
    await p.locator('.music-watch-link:visible').first().click();
    p.writeStatus = 503;
    await p.click('#musicWatchSave');
    await p.waitForSelector('#editorError:visible');
    assert.ok(await p.isEnabled('#musicWatchSave'));
    assert.equal(p.writes.length, 1);
    await p.keyboard.press('Escape');
    assert.equal(await p.inputValue('#commandsSearch'), 'music');
    const master = p.locator('#cmdMaster');
    const before = await master.isChecked();
    await master.focus();
    await p.keyboard.press('Space');
    await p.waitForFunction(() => document.querySelector('#saveStatusPill').textContent.includes('Fixture refused'));
    assert.equal(await master.isChecked(), before);
    assert.equal(p.writes.length, 2);
  });
}
