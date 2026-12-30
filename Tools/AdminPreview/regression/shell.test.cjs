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

  test('Settings access and private test chat keep a refused request retryable ' + name, async t => {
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
    assert.equal(await p.locator('#setAIPersonality').count(), 0);
    await p.click('#setAITry');
    await p.waitForSelector('#aiTryInput:focus');
    assert.equal(await p.locator('#aiPromptInput, #aiPromptSave, [data-preset]').count(), 0);
    await p.keyboard.type('When does Gabe get on?');
    p.writeStatus = 503;
    await p.click('#aiTrySend');
    await p.waitForSelector('#aiTryError:visible');
    assert.equal(await p.inputValue('#aiTryInput'), 'When does Gabe get on?');
    assert.ok(await p.isEnabled('#aiTrySend'));
    assert.equal(await p.isVisible('#aiTryOutput'), false);
    assert.deepEqual(p.writes.at(-1).postDataJSON(), {message: 'When does Gabe get on?', history: []});
    const calls = [];
    await p.route('**/api/aibots/try', route => {
      calls.push(route.request().postDataJSON());
      return route.fulfill({ json: { reply: 'Around 8 pm', activityContext: 'Three sessions <verified>' } });
    });
    await p.click('#aiTrySend');
    await p.waitForSelector('.ai-try-context');
    await p.click('.ai-try-context summary');
    assert.equal(await p.innerText('.ai-try-context pre'), 'Three sessions <verified>');
    await p.fill('#aiTryInput', 'What about Max?');
    await p.press('#aiTryInput', 'Enter');
    await p.waitForSelector('#aiTryClear:enabled');
    assert.deepEqual(calls[1], {message:'What about Max?', history:[
      {role:'user', content:'When does Gabe get on?'}, {role:'assistant', content:'Around 8 pm'}
    ]});
    await p.click('#aiTryClear');
    assert.equal(await p.isVisible('#aiTryOutput'), false);
    assert.equal(p.writes.length, 2, 'Only access save and the refused local chat reached the fixture');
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

  test('Obsolete dashboard data cannot block live Overview or override account preferences ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    const reads = [];
    p.on('request', request => reads.push(new URL(request.url()).pathname));
    await p.goto('/');
    await p.waitForSelector('#opsActivity > *');
    const legacyKey = await p.evaluate(() => {
      const id = JSON.parse(localStorage.getItem('swiftbot.webui.lastUser')).id;
      const key = 'swiftbot.webui.overview.layout.' + id;
      localStorage.setItem(key, '{"cardsOrder":"obsolete"}');
      localStorage.setItem('swiftbot.webui.prefs', JSON.stringify({ theme: 'light' }));
      localStorage.setItem('swiftbot.webui.prefs.' + id, JSON.stringify({ theme: 'dark', startPage: 'overview' }));
      return key;
    });
    await p.reload();
    await p.waitForSelector('#opsActivity > *');
    await p.waitForSelector('#weeklyMetrics > .weekly-metric, .weekly-steady');
    assert.equal(await p.locator('html').getAttribute('data-theme'), 'dark');
    assert.equal(await p.evaluate(key => localStorage.getItem(key), legacyKey), '{"cardsOrder":"obsolete"}');
    assert.equal(await p.locator('#overviewPanels, .stat-card, [data-countup]').count(), 0);
    assert.equal(reads.includes('/api/settings'), false);
    assert.equal(p.writes.length, 0);
  });

  test('Page sections and route handlers exactly cover the available destinations ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(1440);
    await p.goto('/#automations/all');
    await p.waitForSelector('#autoAllSearch');
    const contract = await p.evaluate(() => {
      const sidebar = [...document.querySelectorAll('#sidebar .nav-link')].map(link => link.dataset.view);
      const tabs = [...document.querySelectorAll('#automationsHubTabs [data-view]')].map(tab => tab.dataset.view);
      const views = [...new Set([...sidebar, ...tabs, 'userprefs'])];
      const pages = [...document.querySelectorAll('.content > .view')].map(node => node.id);
      const assigned = views.map(key => {
        const route = viewRoutes[key];
        return (route?.page || route?.nav || key) + 'View';
      });
      return {
        views: views.sort(), registered: Object.keys(viewRoutes).sort(),
        routes: [...navigableViews()].sort(), pages: pages.sort(), assigned: [...new Set(assigned)].sort(),
        incomplete: views.filter(key => !viewRoutes[key]?.title ||
          typeof (viewRoutes[key].enter || viewRoutes[key].render) !== 'function')
      };
    });
    assert.deepEqual(contract.registered, contract.views);
    assert.deepEqual(contract.routes, [...contract.views, 'automations/all'].sort());
    assert.deepEqual(contract.pages, contract.assigned);
    assert.deepEqual(contract.incomplete, []);
    assert.equal(p.writes.length, 0);
  });

  test('Sweep preview and Replay post survive refusal and run only on explicit retry ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    await p.goto('/#sweep');
    await p.locator('#sweepView .ub-item-main').first().click();
    p.writeStatus = 503;
    await p.click('#sweepEditorTry');
    await p.waitForSelector('#editorError[role=alert]');
    assert.ok(await p.isEnabled('#sweepEditorTry'));
    assert.ok(await p.isEnabled('#sweepEditorSave'));
    assert.equal(p.writes.length, 1);
    await p.route('**/api/sweep/draft/preview', route => {
      assert.deepEqual(route.request().postDataJSON(), p.writes[0].postDataJSON());
      return route.fulfill({ json: { dryRun: true, policyName: 'Preview', scanned: 1, matched: 0 } });
    }, { times: 1 });
    await p.click('#sweepEditorTry');
    await p.click('#sweepReportBack');
    await p.waitForSelector('#sweepEditorTry:enabled');
    await p.keyboard.press('Escape');
    await p.goto('/#rewind');
    await p.click('#rwPost');
    await p.click('#rwPostConfirm');
    await p.waitForSelector('#editorError[role=alert]');
    assert.ok(await p.isEnabled('#rwPostConfirm'));
    assert.equal(p.writes.length, 2);
    p.writeStatus = 0;
    await p.click('#rwPostConfirm');
    await p.waitForSelector('#modalOverlay.active', { state: 'hidden' });
    assert.deepEqual(p.writes.map(r => new URL(r.url()).pathname),
      ['/api/sweep/draft/preview', '/api/rewind/recaps/post', '/api/rewind/recaps/post']);
    assert.deepEqual(p.writes[1].postDataJSON(), p.writes[2].postDataJSON());
  });

  test('Operator and Ruru requests preserve choices after refusal ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open();
    const meshRead = () => p.waitForResponse(r => new URL(r.url()).pathname === '/api/swiftmesh');
    const initial = meshRead();
    await p.goto('/#swiftmesh');
    const mesh = await (await initial).json();
    await p.locator('[data-mesh-operator]').first().click();
    await p.selectOption('#nodeOperatorSelect', { index: 1 });
    const chosen = await p.inputValue('#nodeOperatorSelect');
    p.writeStatus = 503;
    await p.click('#nodeOperatorSave');
    await p.waitForSelector('#editorError[role=alert]');
    assert.ok(await p.isEnabled('#nodeOperatorSave'));
    assert.equal(await p.inputValue('#nodeOperatorSelect'), chosen);
    p.writeStatus = 0;
    const updated = meshRead();
    await p.click('#nodeOperatorSave');
    await (await updated).finished();
    await p.waitForSelector('#modalOverlay.active', { state: 'hidden' });
    await p.route('**/api/swiftmesh', async route => {
      if (route.request().method() !== 'GET') return route.fallback();
      await route.fulfill({ json: { ...mesh, configuredMode: 'Standalone', runtimeMode: 'Standalone', witness: null } });
    });
    await p.reload();
    await p.click('#meshRuruConnect');
    await p.fill('#meshRuruCode', 'preview.invalid TEST-CODE');
    p.writeStatus = 503;
    await p.click('#meshRuruRequest');
    await p.waitForSelector('#editorError[role=alert]');
    assert.ok(await p.isEnabled('#meshRuruRequest'));
    assert.equal(await p.inputValue('#meshRuruCode'), 'preview.invalid TEST-CODE');
    p.writeStatus = 0;
    const paired = meshRead();
    await p.click('#meshRuruRequest');
    await (await paired).finished();
    await p.waitForSelector('#modalOverlay.active', { state: 'hidden' });
    assert.deepEqual(p.writes.map(r => new URL(r.url()).pathname),
      ['/api/operators', '/api/operators', '/api/swiftmesh/action', '/api/swiftmesh/action']);
    assert.deepEqual(p.writes[0].postDataJSON(), p.writes[1].postDataJSON());
    assert.deepEqual(p.writes[2].postDataJSON(), p.writes[3].postDataJSON());
  });
}

for (const engine of [undefined, webkit]) {
  const name = engine ? 'WebKit' : 'Chromium';
  test('Managed standby evidence expires independently of the local topology ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1280, engine ? 'dark' : 'light');
    const read = p.waitForResponse(r => new URL(r.url()).pathname === '/api/swiftmesh');
    await p.goto('/#swiftmesh');
    const mesh = await (await read).json();
    const managed = { ...mesh, configuredMode: 'Standby', runtimeMode: 'Standby', ruruManaged: true,
      nodes: [{ ...mesh.nodes[0], role: 'standby', isThisNode: true }],
      readyStandbys: 1, automaticFailover: true, evidenceSeconds: 2,
      gatewayProgress: 'Reconnecting for 91s', reportDiagnostics: 'HTTP 503 <untrusted>',
      serviceEvents: ['Lease held <fixture>'],
      witness: { host: 'ruru.example.test', health: 'ready', leaseHeld: false } };
    await p.route('**/api/swiftmesh', route => route.fulfill({ json: managed }));
    await p.reload();
    await p.waitForSelector('[data-standby-expiry]:has-text("1 ready")');
    assert.equal(await p.locator('#meshTopologyMap .leader').count(), 0);
    assert.match(await p.innerText('#meshTopologyMap'), /Primary absent/);
    assert.match(await p.innerText('#swiftmeshPanels'), /HTTP 503 <untrusted>/);
    assert.equal(await p.locator('#swiftmeshPanels untrusted, #swiftmeshPanels fixture').count(), 0);
    await p.waitForSelector('[data-standby-expiry]:has-text("Unverified")', { timeout: 5500 });
    assert.equal(p.writes.length, 0);
  });

  test('Activity surfaces current reconnect and uncertain results despite quiet history ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1280);
    await p.route('**/api/status', async route => {
      const response = await route.fetch();
      const status = await response.json();
      await route.fulfill({ json: { ...status, botStatus: 'reconnecting', uncertainWrites: 1,
        gatewayProgress: 'Reconnecting for 161s · last ACK 211s ago' } });
    });
    await p.goto('/#activity');
    await p.waitForSelector('#logsTop:has-text("Reconnecting for 161s")', { timeout: 6500 });
    assert.match(await p.innerText('#logsTop'), /check Discord before retry/i);
    assert.doesNotMatch(await p.innerText('#logsTop'), /No problems today/);
  });

  test('Managed Primary pairs a backup without exposing a token ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1280, engine ? 'dark' : 'light');
    const read = p.waitForResponse(r => new URL(r.url()).pathname === '/api/swiftmesh');
    await p.goto('/#swiftmesh');
    const mesh = await (await read).json();
    const managed = { ...mesh, configuredMode: 'Standby', runtimeMode: 'Leader', ruruManaged: true,
      canPairBackup: true, syncStatus: 'Active · No approved standby', gatewayState: 'reconnecting', gatewayProgress: 'Reconnecting for 80s',
      witness: { host: 'ruru.example.test', health: 'ready', leaseHeld: true } };
    await p.route('**/api/swiftmesh', route => route.fulfill({ json: managed }));
    let started = 0, closed = 0;
    await p.route('**/api/swiftmesh/backup', route => {
      const data = route.request().postDataJSON();
      if (data.operation === 'start') {
        assert.equal(data.request, 'SBJ1.test');
        started++;
        return route.fulfill({ json: started === 1 ? { state: 'failed', message: 'Check the request' }
          : { state: 'waiting', verification: 'CAFE1234' } });
      }
      if (data.operation === 'close') {
        closed++;
        return route.fulfill({ json: { state: 'closed' } });
      }
      return route.fulfill({ json: started < 2 ? { state: 'idle' }
        : { state: 'approved', reply: 'SBR1.' + 'X'.repeat(512), check: 'AABBCC1234' } });
    });
    await p.reload();
    await p.waitForSelector('#meshAddBackup');
    assert.equal(await p.locator('#meshRuruUnreachablePolicy, #meshPromote, #meshHeaderPromote').count(), 0);
    assert.match(await p.innerText('#swiftmeshPanels'), /Pause at lease expiry/);
    assert.match(await p.innerText('#swiftmeshView'), /No current Discord session/);
    await p.click('#meshAddBackup');
    assert.equal(await p.isVisible('#meshJoinReply'), false);
    await p.fill('#meshJoinRequest', 'SBJ1.test');
    await p.fill('#meshJoinCheck', '0011223344');
    await p.fill('#meshJoinCode', '7KQ4-M2XP');
    await p.click('#meshJoinSubmit');
    await p.waitForSelector('#editorError:has-text("Check the request")');
    assert.equal(await p.inputValue('#meshJoinRequest'), 'SBJ1.test');
    await p.click('#meshJoinSubmit');
    await p.waitForSelector('#meshJoinStatus:has-text("CAFE1234")');
    await p.waitForSelector('#meshJoinStatus:has-text("AABBCC1234")');
    assert.equal(await p.isVisible('#meshJoinRequest'), false);
    assert.ok(await p.isVisible('#meshJoinReply'));
    assert.ok(await p.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    await p.click('#meshJoinCancel');
    await p.waitForSelector('#modalOverlay.active', { state: 'hidden' });
    assert.equal(started, 2);
    assert.equal(closed, 1);
  });
}
