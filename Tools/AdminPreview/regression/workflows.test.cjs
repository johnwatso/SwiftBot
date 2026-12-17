const test = require('node:test');
const assert = require('node:assert/strict');
const { fixture, webkit } = require('./fixture.cjs');

// Augment only GETs on this fixture's own origin. Writes still go to its interceptor.
async function overrideRead(p, path, change) {
  await p.route(new URL(path, p.url()).href, async route => {
    if (route.request().method() !== 'GET') return route.fallback();
    const response = await route.fetch();
    const json = await response.json();
    change(json);
    await route.fulfill({ response, json });
  });
}

for (const engine of [undefined, webkit]) {
  const browser = engine ? 'WebKit' : 'Chromium';
  test('Patchy keeps the GitHub branch draft but only requires it for commits ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.goto('/#patchy');
    const row = p.locator('[data-patchy-id^="33333333"] [data-patchy-edit]').first();
    await row.waitFor();
    assert.match(await row.innerText(), /Releases only/);
    await row.click();
    const updates = p.getByRole('combobox', { name: 'Post', exact: true });
    assert.equal(await updates.inputValue(), 'releases');
    assert.equal(await p.locator('#peGithubMode').count(), 0);
    await updates.focus();
    await updates.selectOption('commits');
    assert.equal(await p.locator('#peGithubUpdates:focus').count(), 1);
    await p.selectOption('#peGithubMode', 'specific');
    await p.waitForSelector('#patchyEditorSave:disabled');
    await updates.selectOption('releases');
    await p.waitForSelector('#patchyEditorSave:enabled');
    await updates.selectOption('commits');
    await p.locator('#peGithubBranch').pressSequentially('feature/example');
    await updates.selectOption('releases');
    assert.equal(await p.locator('#peGithubBranch').count(), 0);
    await updates.selectOption('commits');
    assert.equal(await p.inputValue('#peGithubBranch'), 'feature/example');
    assert.equal(p.writes.length, 0);
    await p.click('#patchyEditorSave');
    await p.waitForSelector('#patchyEditorSave', { state: 'hidden' });
    const writes = p.writes.filter(r => r.url().endsWith('/patchy/target/upsert'));
    assert.equal(writes.length, 1);
    const { target } = writes[0].postDataJSON();
    assert.equal(target.githubWatchAllCommits, true);
    assert.equal(target.githubBranchMode, 'specific');
    assert.equal(target.githubBranch, 'feature/example');
  });

  test('Lookup opts in only selected channels and previews both views ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    await p.goto('/#wikibridge');
    await p.click('#wikiChannels');
    assert.deepEqual(await p.locator('#wikiInlineChannels').evaluate(el => Array.from(el.selectedOptions)), []);
    await p.getByRole('combobox', { name: 'Inline wiki channels' }).click();
    await p.getByRole('option', { name: /#games/ }).click();
    await p.locator('#wikiInlineSave').focus();
    await p.click('#wikiInlineSave');
    await p.waitForSelector('#wikiInlineSave', { state: 'hidden' });
    const writes = p.writes.filter(r => r.url().endsWith('/wikibridge/state'));
    assert.deepEqual(writes.map(r => r.postDataJSON()), [{ inlineChannelIDs: ['101'] }]);
    const facts = [{ name: 'Location', value: 'Monaco' }, { name: 'Terrain', value: 'Urban' }];
    await p.route('**/api/wikibridge/source/preview', route => route.fulfill({
      json: {
        embed: { title: 'Monaco', fields: facts.slice(0, 1) },
        details: { title: 'Monaco', description: 'Map details', fields: facts },
        overviewCandidates: facts, fields: facts.map(f => ({ ...f, key: f.name.toLowerCase() }))
      }
    }));
    await p.locator('[data-wiki-edit]').first().click();
    await p.fill('#weTryQuery', 'Monaco');
    await p.click('#weTryRun');
    await p.click('#weCardView');
    await p.locator('.wiki-preview').getByText('Map details').waitFor();
    await p.click('#weCardView');
    assert.equal(await p.locator('.wiki-preview').getByText('Map details').count(), 0);
    await p.click('.wiki-advanced summary');
    await p.click('[data-field-key="location"]');
    assert.deepEqual(await p.locator('.wiki-preview .dc-field-name').allTextContents(), ['Terrain']);
    assert.equal(p.writes.filter(r => r.url().endsWith('/source/upsert')).length, 0);
  });

  test('Lookup adds a game from a pasted article and protects custom commands ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    await p.goto('/#wikibridge');
    await p.route('**/api/wikibridge/source/detect', async route => {
      const { baseURL } = route.request().postDataJSON();
      if (baseURL.includes('example')) return route.fulfill({ status: 404, json: { error: 'not_mediawiki' } });
      assert.equal(baseURL, 'https://callofduty.fandom.com');
      await route.fulfill({ json: { siteName: 'Call of Duty Wiki', apiPath: '/api.php' } });
    });
    await p.route('**/api/wikibridge/source/preview', route => route.fulfill({
      json: { embed: { title: 'Nuketown', description: 'Game map' }, fields: [] }
    }));
    await p.click('#wikiAddSource');
    await p.fill('#weBase', 'https://example.com');
    await p.press('#weBase', 'Tab');
    await p.getByText(/Could not connect\. Check the link/).waitFor();
    assert.ok(await p.isDisabled('#wikiEditorSave'));
    await p.fill('#weBase', 'https://callofduty.fandom.com/wiki/Nuketown?test=1');
    await p.press('#weBase', 'Tab');
    await p.getByText('Connected to Call of Duty Wiki.').waitFor();
    assert.equal(await p.inputValue('#weName'), 'Call of Duty');
    assert.equal(await p.inputValue('#weCommand'), '/cod');
    await p.fill('#weCommand', '/lookup');
    assert.ok(await p.isDisabled('#wikiEditorSave'));
    await p.fill('#weCommand', '/minecraft');
    assert.ok(await p.isDisabled('#wikiEditorSave'));
    await p.fill('#weCommand', '/warzone');
    await p.press('#weTryQuery', 'Enter');
    await p.locator('.wiki-preview').getByText('Nuketown').waitFor();
    assert.equal(await p.inputValue('#weCommand'), '/warzone');
    await p.click('#wikiEditorSave');
    await p.waitForSelector('#wikiEditorSave', { state: 'hidden' });
    const writes = p.writes.filter(r => r.url().endsWith('/source/upsert'));
    assert.equal(writes.length, 1);
    const { source } = writes[0].postDataJSON();
    assert.equal(source.baseURL, 'https://callofduty.fandom.com');
    assert.equal(source.commands[0].trigger, '/warzone');
    assert.ok(Object.keys(source).every(key => !key.startsWith('__')));
  });

  test('Lookup presets work without a network probe and a failed switch rolls back ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open();
    await p.goto('/#wikibridge');
    await p.click('#wikiAddSource');
    await p.locator('[data-wiki-starter]').filter({ hasText: 'Call of Duty' }).click();
    assert.equal(await p.inputValue('#weCommand'), '/cod');
    assert.equal(await p.inputValue('#weTryQuery'), 'Nuketown');
    assert.ok(await p.isEnabled('#wikiEditorSave'));
    await p.keyboard.press('Escape');
    assert.equal(p.writes.length, 0);
    p.writeStatus = 503;
    await p.locator('#wikiSources .switch').first().click();
    await p.waitForFunction(() => {
      const first = document.querySelector('.wiki-enabled');
      return first.checked && !first.disabled;
    });
    assert.equal(p.writes.filter(r => r.url().endsWith('/source/toggle')).length, 1);
    assert.ok(await p.locator('.wiki-enabled').first().isChecked());
  });

  test('Announcer previews the unsaved voice in this browser and releases audio ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.goto('/#announcer');
    const requests = [];
    let release, ready;
    const held = new Promise(resolve => { release = resolve; });
    const started = new Promise(resolve => { ready = resolve; });
    await p.route(new URL('/api/announcer/voice-preview', p.url()).href, async route => {
      requests.push(route.request());
      if (requests.length === 1) return route.fulfill({ status: 429, json: { error: 'busy' } });
      if (requests.length === 4) { ready(); await held; }
      return route.fulfill({ response: await route.fetch() });
    });
    const edit = p.locator('#announcerView .ub-item-main').first();
    await edit.click();
    await p.fill('#acName', 'Unsaved draft');
    const button = p.locator('#acPreviewVoice');
    const status = p.locator('#acPreviewStatus');
    const input = p.getByLabel('Preview text', { exact: true });
    await input.fill('   ');
    await button.click();
    await status.filter({ hasText: 'Try again' }).waitFor();
    assert.equal(requests.length, 1);
    assert.equal(requests[0].method(), 'POST');
    assert.equal(requests[0].headers()['x-admin-csrf'], 'preview-csrf-token');
    assert.deepEqual(requests[0].postDataJSON(), { voiceID: '' });
    await input.fill('');
    await input.pressSequentially('Welcome, Pat!');
    await input.press('Enter');
    await status.filter({ hasText: 'Playing' }).waitFor();
    assert.deepEqual(requests[1].postDataJSON(), { voiceID: '', text: 'Welcome, Pat!' });
    assert.equal(await button.innerText(), 'Stop');
    await p.selectOption('#acPreferredVoice', { index: 1 });
    assert.equal(await button.innerText(), 'Preview');
    await button.click();
    await status.filter({ hasText: 'Playing' }).waitFor();
    assert.deepEqual(requests[2].postDataJSON(), { voiceID: await p.inputValue('#acPreferredVoice'), text: 'Welcome, Pat!' });
    await button.click();
    assert.equal(await status.textContent(), '');
    assert.equal(await p.inputValue('#acName'), 'Unsaved draft');
    await button.click();
    await status.filter({ hasText: 'Preparing' }).waitFor();
    await started;
    await p.keyboard.press('Escape');
    await p.waitForSelector('#acPreviewVoice', { state: 'hidden' });
    assert.equal(await p.locator('#acPreviewText').inputValue(), '');
    release();
    await edit.click();
    assert.equal(await input.inputValue(), '');
    await button.click();
    await status.filter({ hasText: 'Playing' }).waitFor();
    await input.fill('Changed');
    assert.equal(await button.innerText(), 'Preview');
    await button.click();
    await status.filter({ hasText: 'Playing' }).waitFor();
    await p.goto('/#commands');
    await p.waitForSelector('#commandsView h1:visible');
    assert.equal(await p.evaluate(() => SwiftBotLifecycle.activeTimerCount('announcer')), 0);
    assert.deepEqual(p.writes, []);
  });

  test('Announcer keeps preview text private across edits and refused saves ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(320, 'dark');
    await p.goto('/#announcer');
    const edit = p.locator('#announcerView .ub-item-main').first();
    await edit.click();
    const input = p.locator('#acPreviewText');
    await input.fill('a'.repeat(121));
    assert.equal((await input.inputValue()).length, 120);
    const phrase = 'Kia ora, Tūī! <b>Test</b> & "friends"';
    await input.fill(phrase);
    await p.selectOption('#acConnectionMode', { index: 1 });
    assert.equal(await input.inputValue(), phrase);
    for (const selector of ['.ac-voice-picker', '#modalOverlay .modal-body']) {
      assert.ok(await p.locator(selector).evaluate(el => el.scrollWidth <= el.clientWidth), selector);
    }
    await p.route('**/api/announcer/voice-preview', route => route.fulfill({ status: 413, json: { error: 'preview_too_long' } }));
    await p.click('#acPreviewVoice');
    await p.locator('#acPreviewStatus').filter({ hasText: 'shorter phrase' }).waitFor();
    p.writeStatus = 503;
    await p.click('#announcerEditorSave');
    await p.waitForSelector('#editorError[role=alert]:visible');
    assert.equal(await input.inputValue(), phrase);
    p.writeStatus = 0;
    await p.click('#announcerEditorSave');
    await p.waitForSelector('#announcerEditorSave', { state: 'hidden' });
    assert.equal(await input.inputValue(), '');
    assert.equal(p.writes.length, 2);
    for (const write of p.writes) assert.ok(!write.postData().includes('Kia ora'));
    await edit.click();
    assert.equal(await input.inputValue(), '');
  });

  test('Announcer keeps per-channel Kokoro choices across unavailable nodes and refused writes ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    for (const installed of [true, false]) {
      const p = await open(installed ? 641 : 390, installed ? 'light' : 'dark');
      await p.goto('/#commands');
      await overrideRead(p, '/api/announcer', data => {
        data.preferredVoiceIdentifier = '';
        data.configs[0].preferredVoiceIdentifier = installed ? '' : 'kokoro:bm_george';
        if (installed) {
          data.automaticVoiceIdentifier = 'kokoro:af_heart';
          data.installedVoices.push({ id: 'kokoro:af_heart', name: 'Heart (Kokoro · US)' },
            { id: 'kokoro:bm_george', name: 'George (Kokoro · UK)' });
        }
      });
      await p.goto('/#announcer');
      await p.locator('#announcerView .ub-item-main').first().click();
      const picker = p.locator('#acPreferredVoice');
      if (installed) {
        assert.match(await picker.locator('option:checked').innerText(), /Auto.*Heart/);
        await picker.selectOption('kokoro:bm_george');
        assert.match(await p.innerText('#acVoiceNote'), /runs locally/);
      } else {
        assert.match(await p.innerText('#acVoiceNote'), /unavailable/);
        assert.ok(await p.isDisabled('#acPreviewVoice'));
      }
      p.writeStatus = 503;
      await p.click('#announcerEditorSave');
      await p.waitForSelector('#editorError[role=alert]:visible');
      assert.equal(await picker.inputValue(), 'kokoro:bm_george');
      p.writeStatus = 0;
      const refreshed = p.waitForResponse(response => new URL(response.url()).pathname === '/api/announcer');
      await p.click('#announcerEditorSave');
      await refreshed;
      await p.waitForSelector('#announcerEditorSave', { state: 'hidden' });
      assert.equal(p.writes.at(-1).postDataJSON().config.preferredVoiceIdentifier, 'kokoro:bm_george');
      await p.close();
    }
  });

  test('Healthy Overview keeps quiet-feed notes in diagnostics and shows stale data honestly ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(320, 'dark');
    await p.goto('/#commands');
    await overrideRead(p, '/api/overview', data => {
      data.activeVoice = [];
      data.health.state = 'healthy';
      data.health.attention = [{ id: 'event-flow-quiet', title: 'Runtime feed quiet', detail: 'No recent events.', severity: 'info' }];
    });
    await overrideRead(p, '/api/patchy', data => { data.targets = []; });
    await overrideRead(p, '/api/sweep', data => { data.recentReports = []; });
    await p.goto('/#overview');
    await p.reload({ waitUntil: 'networkidle' });
    await p.waitForSelector('#opsOverall[data-state=healthy]');
    assert.ok(await p.isHidden('#overviewAlerts'));
    assert.match(await p.innerText('#activeVoiceList'), /All quiet/);
    assert.match(await p.innerText('#opsConnection'), /Discord connected · 42 ms · Independent/);
    await p.click('#opsDiagnostics summary');
    assert.match(await p.innerText('#opsNotes'), /Runtime feed quiet/);
    await p.route('**/api/overview', route => route.fulfill({ status: 503, json: {} }));
    await p.evaluate(() => loadOverview().catch(() => {}));
    assert.ok(await p.isHidden('#opsConnection'));
    assert.match(await p.innerText('#opsOverallTitle'), /Status unverified/);
    assert.equal(p.writes.length, 0);
  });

  test('Overview prioritises issues, keeps weekly details open and confirms voice actions ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    await p.goto('/#overview');
    await p.waitForSelector('#opsAttentionInline [data-review-view=patchy]');
    await p.waitForSelector('#weeklyMetrics .weekly-spark');
    assert.deepEqual(await p.locator('#overviewView > :is(#overviewAlerts,#overviewLiveRow,#overviewTopRow,#opsPanel)').evaluateAll(nodes => nodes.map(n => n.id)),
      ['overviewAlerts', 'overviewLiveRow', 'overviewTopRow', 'opsPanel']);
    assert.equal(await p.locator('.ops-attention').first().getAttribute('data-state'), 'critical');
    assert.equal(await p.isVisible('#opsTiles'), false);
    assert.match(await p.innerText('#homeVitals'), /commands this session/);
    assert.match(await p.innerText('#homeVitals'), /recordings in 24h/);
    assert.equal(await p.locator('.weekly-spark').count(), 3);
    await p.click('#weeklyToggle');
    await overrideRead(p, '/api/analytics?period=7d', data => {
      data.period.buckets[0].recordings += 10;
      data.period.totals.previousRecordings = 0;
    });
    await p.focus('[data-weekly-view=recordings]');
    await p.evaluate(() => loadOverviewUsage());
    assert.equal(await p.locator('[data-weekly-view=recordings]:focus').count(), 1);
    assert.equal(await p.locator('#weeklyDaily tbody tr:visible').count(), 7);
    assert.equal(await p.innerText('[data-weekly-view=recordings] .weekly-value'), '20');
    assert.match(await p.innerText('[data-weekly-view=recordings] .weekly-detail'), /New this week/);
    assert.equal(await p.innerText('#weeklyDaily tbody tr:first-child td:last-child'), '11');
    await p.click('#weeklyToggle');
    assert.equal(await p.isVisible('#weeklyDaily'), false);
    await p.locator('.vc-member').first().click();
    await p.click('#voiceDisconnect');
    await p.waitForSelector('#modalFooter [data-action=hideModal]:focus');
    await p.keyboard.press('Enter');
    await p.waitForSelector('#modalOverlay.active', { state: 'hidden' });
    assert.equal(p.writes.length, 0);
    await p.click('#opsAttentionInline [data-review-view=activity]');
    await p.waitForSelector('#activityView .filter-chip[data-activity-filter=errors][aria-pressed=true]');
  });

  test('H01 rank resolutions explain consequences and require explicit approval ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.goto('/#commands');
    await overrideRead(p, '/api/gametracker', data => {
      data.pendingRankDeliveries = [{ nonce: 'fixture', channelID: 'fixture-channel', players: ['Test Player'], payload: '{}' }];
    });
    await p.goto('/#gametracker');
    for (const [resolution, wording] of [['discard', /re-evaluate/], ['missing', /duplicate/], ['delivered', /not be posted/]]) {
      await p.click('[data-rank-review]');
      const action = '[data-resolution=' + resolution + ']';
      for (const key of ['Escape', 'Enter']) {
        await p.click(action);
        await p.waitForSelector('#confirmOverlay.active');
        await p.waitForSelector('#confirmTitle:visible');
        assert.ok(await p.textContent('#confirmTitle'));
        assert.match(await p.innerText('#confirmMessage'), wording);
        assert.equal(await p.locator('#confirmCancel:focus').count(), 1);
        await p.keyboard.press(key);
        await p.waitForSelector('#confirmOverlay.active', { state: 'hidden' });
      }
      const writes = () => p.writes.filter(r => r.url().endsWith('/gametracker/update'));
      assert.equal(writes().length, ['discard','missing','delivered'].indexOf(resolution));
      const n = writes().length;
      await p.click(action);
      const refreshed = p.waitForResponse(r => r.url().endsWith('/api/gametracker'));
      await p.click('#confirmOK');
      await refreshed;
      await p.waitForSelector('#modalOverlay.active', { state: 'hidden' });
      assert.equal(writes().length, n + 1);
      assert.deepEqual(writes().at(-1).postDataJSON(), { action: 'resolveRankDelivery', deliveryNonce: 'fixture', deliveryResolution: resolution });
    }
  });

  test('H02 history dismisses a Vault action, draft and nested confirmation ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.goto('/#commands');
    await p.waitForSelector('#cmdMaster');
    for (const view of ['expressions', 'automations']) {
      await p.goto('/#' + view);
      if (view === 'expressions') {
        await p.click('[data-subtab=vault]');
        await p.click('#exprSelectAll');
        await p.click('[data-bulk=deleteVault]');
        await p.waitForSelector('#confirmDestructive');
      } else {
        await p.locator('#automationsRules .ub-item-main').first().click();
        await p.fill('#autoName', 'Unsaved');
        await p.click('#automationEditorDelete');
        await p.waitForSelector('#confirmOverlay.active');
      }
      await p.goBack();
      await p.waitForSelector('#commandsView h1:focus');
      assert.equal(await p.locator('.modal-overlay.active, #confirmDestructive, #autoName').count(), 0);
      await p.goForward();
      await p.waitForSelector('#' + view + 'View h1:visible');
      assert.equal(await p.locator('.modal-overlay.active').count(), 0);
      await p.goBack();
      await p.waitForSelector('#commandsView h1:focus');
    }
    assert.equal(p.writes.filter(r => /expressions\/action|automations\/delete/.test(r.url())).length, 0);
  });

  test('H03 refused deletes preserve each editor and allow a deliberate retry ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    p.writeStatus = 503;
    for (const [view, prefix, edit] of [
      ['automations', 'automation', '#automationsRules .ub-item-main'],
      ['patchy', 'patchy', '[data-patchy-edit]'], ['sweep', 'sweep'], ['announcer', 'announcer'],
      ['wikibridge', 'wiki'], ['gametracker', 'gt', '[data-player-edit]']
    ]) {
      await p.goto('/#' + view);
      await p.locator(edit || '#' + view + 'View .ub-item-main').first().click();
      const button = '#' + prefix + 'EditorDelete';
      const n = p.writes.length;
      await p.click(button);
      await p.click('#confirmOK');
      await p.waitForSelector('#editorError[role=alert]:visible');
      assert.match(await p.textContent('#editorError'), /Fixture refused/);
      assert.equal(p.writes.length, n + 1, view);
      assert.ok(await p.isEnabled(button));
      await p.keyboard.press('Escape');
    }
  });

  test('H02 H03 pending delete cannot repeat or close a newer editor ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open();
    await p.goto('/#gametracker');
    await p.waitForSelector('[data-player-edit]');
    await p.goto('/#automations');
    const gate = Promise.withResolvers();
    let count = 0;
    await p.route(new URL('/api/automations/delete', p.url()).href, async route => {
      count++;
      await gate.promise;
      await route.fulfill({ json: { ok: true } });
    });
    await p.locator('#automationsRules .ub-item-main').first().click();
    await p.click('#automationEditorDelete');
    await p.click('#confirmOK');
    await p.waitForSelector('#automationEditorDelete:disabled');
    await p.goBack();
    await p.locator('[data-player-edit]').first().click();
    const read = p.waitForResponse(r => r.url().includes('/api/automations?category=automation'));
    gate.resolve();
    await read;
    assert.equal(count, 1);
    assert.ok(await p.isVisible('#gtEditorSave'));
  });

  test('H03 accepted delete with a failed refresh retries only GET ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open();
    for (const [view, prefix, attribute, endpoint, host] of [
      ['automations', 'automation', 'rule', 'automations?category=automation', 'automationsRules'],
      ['gametracker', 'gt', 'player', 'gametracker', 'gametrackerPlayers'],
      ['announcer', 'announcer', 'config', 'announcer', 'announcerConfigsList'],
      ['sweep', 'sweep', 'policy', 'sweep', 'sweepRulesList'],
      ['patchy', 'patchy', 'patchy', 'patchy', 'patchyTargets'],
      ['wikibridge', 'wiki', 'wiki', 'wikibridge', 'wikiSources']
    ]) {
      await p.goto('/#' + view);
      const rows = p.locator('#' + host + ' [data-' + attribute + '-id]');
      await rows.first().locator('.ub-item-main').first().click();
      const count = await rows.count();
      const url = new URL('/api/' + endpoint, p.url()).href;
      await p.route(url, r => r.fulfill({ status: 503, json: {} }), { times: 1 });
      const before = p.writes.length;
      const button = '#' + prefix + 'EditorDelete';
      await p.click(button);
      await p.click('#confirmOK');
      const notice = '#' + host + 'ReadNotice';
      await p.waitForSelector(notice + ' button');
      await p.waitForSelector(button, { state: 'hidden' });
      assert.equal(await p.isVisible(button), false, view);
      assert.equal(await rows.count(), count - 1, view);
      await p.click(notice + ' button');
      await p.waitForSelector(notice, { state: 'detached' });
      assert.equal(p.writes.length, before + 1, view);
    }
  });

  test('H04 All reflects saved, created and deleted rules with filters intact ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open();
    await p.goto('/#automations');
    await p.waitForSelector('#automationsRules .ub-item-main');
    await p.click('#hub-all');
    await p.selectOption('#autoAllType', 'rules');
    await p.fill('#autoAllSearch', 'voice');
    await overrideRead(p, '/api/automations?category=automation', data => {
      const rules = new Map(data.rules.map(r => [r.id, r]));
      for (const req of p.writes) {
        const { rule, id } = req.postDataJSON();
        if (rule) rules.set(rule.id, rule);
        if (id) rules.delete(id);
      }
      data.rules = [...rules.values()];
    });
    const rows = p.locator('[data-auto-all-open]');
    const count = await rows.count();
    await rows.first().click();
    await p.fill('#autoName', 'Updated voice rule');
    await p.click('#automationEditorSave');
    const renamed = rows.filter({ hasText: 'Updated voice rule' });
    await renamed.waitFor();
    await p.waitForSelector('#automationsAllContentReadNotice', { state: 'detached' });
    await renamed.click();
    assert.equal(await p.inputValue('#autoName'), 'Updated voice rule');
    await p.keyboard.press('Escape');
    await p.click('#autoActionNewRule');
    await p.click('[data-blank-rule]');
    await p.fill('#autoName', 'Extra voice rule');
    await p.click('#automationEditorSave');
    const extra = rows.filter({ hasText: 'Extra voice rule' });
    await extra.waitFor();
    await p.waitForSelector('#automationsAllContentReadNotice', { state: 'detached' });
    assert.equal(await rows.count(), count + 1);
    await extra.click();
    await p.click('#automationEditorDelete');
    await p.click('#confirmOK');
    await extra.waitFor({ state: 'detached' });
    await p.waitForSelector('#automationsAllContentReadNotice', { state: 'detached' });
    assert.equal(await rows.count(), count);
    assert.equal(await p.inputValue('#autoAllSearch'), 'voice');
    assert.equal(await p.inputValue('#autoAllType'), 'rules');
  });

  test('H05 Analytics ignores a late response and retries a refused period ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open();
    await p.goto('/#analytics');
    await p.waitForSelector('#analyticsPulse .an-stat');
    await p.waitForLoadState('networkidle');
    const url = new URL('/api/analytics?period=30d', p.url()).href;
    const started = Promise.withResolvers(), gate = Promise.withResolvers();
    await p.route(url, async r => {
      const response = await r.fetch();
      started.resolve();
      await gate.promise;
      await r.fulfill({ response });
    }, { times: 1 });
    await p.click('[data-period="30d"]');
    await started.promise;
    await p.click('[data-period="365d"]');
    await p.waitForSelector('[data-period="365d"].active');
    gate.resolve();
    await p.waitForLoadState('networkidle');
    const check = async (period, label) => {
      assert.equal(await p.getAttribute('#analyticsPeriod [aria-pressed=true]', 'data-period'), period);
      assert.match(await p.locator('#analyticsPulse .an-stat-detail').first().innerText(), label);
      assert.equal(await p.evaluate(() => localStorage.getItem('swiftbot.analytics.period')), period);
      assert.equal(await p.evaluate(() => window.dashboardAnalytics.period.period), period);
      assert.ok(await p.isVisible('#analyticsBody .an-chart'));
    };
    await check('365d', /12 months/);
    await p.route(url, r => r.fulfill({ status: 503, json: {} }), { times: 1 });
    await p.click('[data-period="30d"]');
    await p.waitForSelector('#analyticsPulseReadNotice button');
    await check('365d', /12 months/);
    await p.click('#analyticsPulseReadNotice button');
    await p.waitForSelector('[data-period="30d"].active');
    await check('30d', /30 days/);
  });

  test('H06 Rewind and Replay settle on failure, empty history and navigation ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.goto('/#commands');
    await p.waitForSelector('#cmdMaster');
    let attempts = 0, archive = 0;
    await p.route(new URL('/api/rewind', p.url()).href, r => ++archive === 1
      ? r.fulfill({ status: 503, json: {} }) : r.fallback());
    await p.route(new URL('/api/rewind/replay', p.url()).href + '?*', r => {
      attempts++;
      return attempts === 1 ? r.fulfill({ status: 503, json: {} }) : r.fulfill({ status: 200, body: 'null' });
    });
    await p.goto('/#rewind');
    const retry = '#rewindBodyReadNotice button';
    await p.waitForSelector(retry);
    assert.doesNotMatch(await p.innerText('#rewindBody'), /Loading/);
    await p.click(retry);
    await p.waitForFunction(() => document.getElementById('rewindBodyReadNotice')?.textContent.includes('Replay'));
    await p.waitForLoadState('networkidle');
    assert.deepEqual([archive, attempts], [2, 1]);
    await p.click(retry);
    await p.getByText('No Replay available yet.').waitFor();
    await p.waitForLoadState('networkidle');
    assert.deepEqual([archive, attempts], [2, 2]);
    await p.goto('/#commands');
    const started = Promise.withResolvers(), gate = Promise.withResolvers();
    await p.route(new URL('/api/rewind/recaps', p.url()).href, async r => {
      started.resolve();
      await gate.promise;
      await r.fulfill({ json: { guilds: [{ id: 'test' }] } });
    });
    await p.goto('/#rewind');
    await started.promise;
    await p.goBack();
    await p.waitForSelector('#commandsView h1:visible');
    gate.resolve();
    await p.waitForLoadState('networkidle');
    assert.equal(attempts, 2);
  });

  test('Highlighter sits beside SwiftMiner and respects pairing in Settings ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    await p.goto('/#settings');
    await p.waitForSelector('#setHighlighterReplies');
    assert.equal(await p.isDisabled('#setHighlighterReplies'), true);
    assert.equal(await p.locator('#setSwiftMinerEnabled').count(), 1);
    await overrideRead(p, '/api/config', cfg => {
      cfg.highlighter = { paired: true, syncReplies: false, announcing: true, quotes: false };
    });
    await p.reload();
    await p.waitForSelector('#setHighlighterReplies:enabled');
    assert.match(await p.locator('#settingsView').innerText(), /Reel announcements/);
    const write = p.waitForRequest(req => req.method() === 'POST' && req.url().endsWith('/api/config'));
    const refreshed = p.waitForResponse(res => res.request().method() === 'GET' && res.url().endsWith('/api/config'));
    await p.locator('label:has(#setHighlighterReplies) .switch-track').click();
    assert.deepEqual((await write).postDataJSON(), { highlighterSyncReplies: true });
    await refreshed;
    await p.waitForLoadState('networkidle');
  });

  test('M01 sidebar, drawer, palette and history expose the destination title ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    for (const width of [1440, 390]) {
      const p = await open(width);
      await p.goto('/#settings');
      await p.waitForSelector('#setAutoStart');
      const scroll = () => p.evaluate(() => {
        const content = document.querySelector('.content');
        content.scrollTop = 1300;
        return content.scrollTop;
      });
      const top = async view => {
        await p.waitForSelector('#' + view + 'View h1:visible');
        assert.equal(await p.locator('.content > .view:not(.hidden)').count(), 1);
        assert.ok(await p.evaluate(() => {
          const rect = document.querySelector('.content > .view:not(.hidden) h1').getBoundingClientRect();
          return rect.top >= 0 && rect.bottom < innerHeight;
        }), view + ' at ' + width);
      };
      assert.ok(await scroll() > 0);
      if (width === 390) await p.click('#mobileMenu');
      await p.click('#sidebar [data-view=commands]');
      await top('commands');
      await p.goBack();
      await top('settings');
      await scroll();
      await p.keyboard.press('Control+k');
      await p.fill('#homePaletteInput', 'commands');
      await p.keyboard.press('Enter');
      await top('commands');
      await p.close();
    }
  });

  test('M02 hub tabs stay visible and All survives reload and history ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    for (const width of [320, 390]) {
      const p = await open(width);
      const check = async tab => {
        await p.waitForSelector('#hub-' + tab + '[aria-selected=true]');
        await p.waitForFunction(() => {
          const strip = document.querySelector('#automationsHubTabs');
          const bounds = strip.getBoundingClientRect();
          const active = strip.querySelector('.active').getBoundingClientRect();
          return active.right <= bounds.right + 1 && active.left >= bounds.left - 1;
        });
        assert.equal(await p.locator('.auto-tab-panel:visible').count(), 1);
      };
      await p.goto('/#events');
      await check('events');
      await p.reload();
      await check('events');
      await p.click('#hub-all');
      await check('all');
      assert.equal(new URL(p.url()).hash, '#automations/all');
      await p.reload();
      await check('all');
      await p.click('#hub-rules');
      await check('rules');
      await p.goBack();
      await check('all');
      await p.goBack();
      await check('events');
      await p.goForward();
      await check('all');
      await p.close();
    }
  });

  test('M03 editor choices and Activity chips preserve keyboard focus ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    for (const [view, edit, group] of [
      ['gametracker', '#gtStyleOpen', '[data-seg=layout]'],
      ['welcome', '[data-welcome-rule=publicGreeting] [data-welcome-edit]', '#wfFormat']
    ]) {
      await p.goto('/#' + view);
      if (view === 'gametracker') await p.click('[data-gt-mode=defaults]');
      await p.click(edit);
      const radios = p.locator(group + ' [role=radio]');
      assert.ok(await p.getAttribute(group, 'aria-label'));
      const selected = p.locator(group + ' [aria-checked=true]');
      await selected.waitFor({ state: 'visible' });
      await p.waitForLoadState('networkidle');
      await selected.focus();
      for (const key of ['ArrowRight', 'ArrowRight', 'Home', 'End']) {
        const prior = await selected.getAttribute('data-value');
        await p.keyboard.press(key);
        if (key === 'ArrowRight') assert.notEqual(await selected.getAttribute('data-value'), prior);
        assert.equal(await p.locator(group + ' [tabindex="0"]').count(), 1);
        assert.ok(await selected.evaluate(b => b === document.activeElement && b.tabIndex === 0));
      }
      await radios.first().click();
      assert.ok(await selected.evaluate(b => b === document.activeElement));
      await p.keyboard.press('Escape');
    }
    await p.goto('/#activity');
    const chip = p.locator('#activityFilters [data-activity-filter]').first();
    await chip.focus();
    const before = await chip.getAttribute('aria-pressed');
    await p.keyboard.press('Space');
    assert.notEqual(await chip.getAttribute('aria-pressed'), before);
    await p.evaluate(() => renderActivityView());
    assert.ok(await chip.evaluate(b => b === document.activeElement));
    await p.keyboard.press('Space');
    assert.equal(await chip.getAttribute('aria-pressed'), before);
  });

  test('M04 invalid inputs and refused saves retain the draft and explain recovery ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    const alerts = [];
    p.on('dialog', dialog => { alerts.push(dialog.message()); return dialog.dismiss(); });
    p.writeStatus = 503;
    for (const [view, edit, save, invalid] of [
      ['automations', '#automationsRules .ub-item-main', '#automationEditorSave', '#autoName'],
      ['gametracker', '[data-player-edit]', '#gtEditorSave', '#gtPlayerID'],
      ['wikibridge', '[data-wiki-edit]', '#wikiEditorSave', '#weName'],
      ['patchy', '[data-patchy-id^="33333333"] [data-patchy-edit]', '#patchyEditorSave', '#peGithubRepo'],
      ['sweep', '#sweepView .ub-item-main', '#sweepEditorSave', '#seInterval'],
      ['settings', '#setEditTimezones', '#tzSave', '.tz-zone'],
      ['announcer', '#announcerView .ub-item-main', '#announcerEditorSave'],
      ['welcome', '[data-welcome-rule=publicGreeting] [data-welcome-edit]', '#welcomeEditorSave']
    ]) {
      await p.goto('/#' + view);
      await p.locator(edit).first().click();
      await p.waitForSelector(save);
      if (invalid) {
        if (view === 'sweep' && !await p.isVisible(invalid)) {
          await p.locator('[name=seScheduleKind][value=interval] + span').click();
        }
        if (view === 'settings' && !await p.isVisible(invalid)) await p.click('#tzAdd');
        const field = p.locator(invalid).first();
        const value = await field.inputValue();
        const before = p.writes.length;
        await field.fill(view === 'sweep' ? '1' : view === 'settings' ? 'bad zone' : '');
        if (view === 'automations') {
          await p.click(save);
          await p.waitForSelector('#autoName[aria-invalid=true]:focus');
          assert.match(await p.innerText('#editorError'), /name/);
        } else {
          await p.waitForSelector(save + ':disabled');
          assert.ok(await p.innerText('#modalFooter [role=status]'), view);
        }
        assert.equal(p.writes.length, before);
        await field.fill(value);
      }
      await p.waitForSelector(save + ':enabled');
      const draft = () => p.locator('#modalBody input, #modalBody textarea').evaluateAll(nodes => nodes.map(n => n.value));
      const expected = await draft();
      const before = p.writes.length;
      await p.click(save);
      await p.waitForSelector('#editorError[role=alert]:visible');
      assert.match(await p.textContent('#editorError'), /Fixture refused/, view);
      assert.deepEqual(await draft(), expected, view);
      assert.equal(p.writes.length, before + 1, view);
      assert.ok(await p.isEnabled(save));
      await p.keyboard.press('Escape');
    }
    assert.deepEqual(alerts, []);
  });

  test('M04 gallery runs the production editor pending, refused and successful states ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open();
    await p.goto('/components');
    await p.click('#openEditor');
    await p.click('#sampleSave');
    await p.waitForSelector('#sampleSave:disabled[aria-busy=true]');
    assert.ok(await p.isDisabled('#sampleDelete'));
    await p.waitForSelector('#editorError');
    await p.click('#sampleSave');
    await p.waitForSelector('#modalOverlay.active', { state: 'hidden' });
    assert.equal(p.writes.length, 0);
  });

  test('M01 M02 every destination keeps one visible page and its sidebar group through Back ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.goto('/#commands');
    await p.waitForSelector('#cmdMaster');
    const routes = await p.evaluate(() => [...navigableViews()]);
    const check = async route => {
      const hub = ['automations/all', 'events', 'moderation', 'welcome'].includes(route);
      const page = hub ? 'automations' : route === 'userprefs' ? 'userPrefs' : route;
      await p.waitForFunction(route => currentRoute() === route, route);
      assert.deepEqual(await p.locator('.content > .view:not(.hidden)').evaluateAll(nodes => nodes.map(n => n.id)), [page + 'View'], route);
      if (route !== 'userprefs') {
        assert.equal(await p.getAttribute('#sidebar .nav-link[aria-current=page]', 'data-view'), page);
      }
      const title = p.locator('.content > .view:not(.hidden) h1:visible').first();
      await title.waitFor();
      assert.ok((await title.innerText()).trim(), route);
      assert.equal(await p.locator('.content').evaluate(node => node.scrollTop), 0, route);
    };
    for (const route of routes) {
      if (route === 'commands') continue;
      await p.goto('/#' + route);
      await check(route);
      await p.goBack();
      await check('commands');
    }
  });
}

function testWave() {
  const pcm = Buffer.alloc(44 + 6 * 96000);
  pcm.write('RIFF', 0);
  pcm.writeUInt32LE(pcm.length - 8, 4);
  pcm.write('WAVEfmt ', 8);
  pcm.writeUInt32LE(16, 16);
  pcm.writeUInt16LE(1, 20);
  pcm.writeUInt16LE(1, 22);
  pcm.writeUInt32LE(48000, 24);
  pcm.writeUInt32LE(96000, 28);
  pcm.writeUInt16LE(2, 32);
  pcm.writeUInt16LE(16, 34);
  pcm.write('data', 36);
  pcm.writeUInt32LE(pcm.length - 44, 40);
  for (let i = 44; i < pcm.length; i += 2) pcm.writeInt16LE(5000 * Math.sin(i / 30), i);
  return { name: 'door-bell.wav', mimeType: 'audio/wav', buffer: pcm };
}

for (const engine of [undefined, webkit]) {
  const browser = engine ? 'WebKit' : 'Chromium';
  test('Soundboard previews play, switch and stop locally ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    const wav = testWave().buffer;
    wav.fill(0, 44);
    await p.route('**/fixture-preview.wav', route => route.fulfill({ contentType: 'audio/wav', body: wav }));
    await p.route('**/api/expressions{,?*}', async route => {
      const response = await route.fetch();
      const json = await response.json();
      for (const sound of json.sounds) sound.audioURL = '/fixture-preview.wav';
      await route.fulfill({ response, json });
    });
    await p.addInitScript(() => {
      window.previews = [];
      window.Audio = class extends Audio {
        constructor(url) {
          super(url);
          window.previews.push(this);
        }
      };
    });
    await p.goto('/#expressions');
    await p.click('#expr-soundboard');
    const buttons = p.locator('#exprResults [data-expr-play]');
    for (const index of [0, 1]) {
      await buttons.nth(index).click();
      await p.waitForFunction(i => window.previews[i]?.currentTime > 0, index);
      assert.equal(await buttons.nth(index).getAttribute('aria-label'), 'Stop preview');
    }
    assert.equal(await p.evaluate(() => window.previews[0].paused), true);
    await buttons.nth(1).click();
    assert.equal(await p.evaluate(() => window.previews.every(item => item.paused)), true);
    assert.equal(await p.locator('[data-expr-play].is-playing').count(), 0);
    assert.equal(p.writes.length, 0);
  });

  test('Expressions trim, preview, refused import and explicit publish ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.goto('/#expressions');
    await p.click('#expr-soundboard');
    await p.click('#exprUpload');
    await p.setInputFiles('#exprImportFile', testWave());
    await p.waitForSelector('#exprWave');
    assert.match(await p.innerText('#exprTime'), /5\.20s/);
    await p.click('#exprListen');
    await p.click('#exprFade');
    await p.fill('#exprImportName', 'Doorbell');
    p.writeStatus = 409;
    await p.click('#exprPublish');
    await p.waitForSelector('#editorError');
    assert.equal(await p.inputValue('#exprImportName'), 'Doorbell');
    assert.equal(await p.isEnabled('#exprPublish'), true);
    const payload = p.writes[0].postDataJSON();
    assert.equal(payload.kind, 'sound');
    assert.equal(Buffer.from(payload.mediaBase64, 'base64').length, 499200);
    assert.equal(p.writes.length, 1);
    p.writeStatus = 0;
    await p.route('**/api/expressions/import', route => route.fulfill({ json: { savedID: 'sound-id' } }));
    await p.click('#exprPublish');
    await p.waitForSelector('#modalOverlay.active', { state: 'detached' });
    assert.equal(p.writes.length, 2);
    assert.deepEqual(p.writes.at(-1).postDataJSON(), { action: 'restoreVaultItem', guildID: payload.guildID, id: 'sound-id' });
  });

  test('Expressions emoji editor, submissions, review and packs ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.goto('/#expressions');
    await p.click('#exprUpload');
    const file = { name: 'bell.png', mimeType: 'image/png', buffer: Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=', 'base64') };
    await p.setInputFiles('#exprImportFile', [file, file]);
    await p.waitForSelector('#exprCrop');
    await p.click('#exprSkip');
    await p.waitForSelector('#exprTiny');
    await p.click('#exprImportSave');
    await p.waitForSelector('#expr-vault[aria-selected=true]');
    assert.match(p.writes[0].postDataJSON().mediaBase64, /^iVBOR/);
    await p.click('#expr-collections');
    await p.click('[data-pack="col-finals"]');
    await p.fill('#exprWhen', '2027-12-01T12:00');
    await p.click('#exprSendPack');
    await p.click('#confirmCancel');
    assert.equal(p.writes.length, 1);
    await p.keyboard.press('Escape');
    await p.click('#expr-submissions');
    await p.click('#exprPolicy');
    await p.fill('#exprLimit', '5');
    await p.click('#exprPolicySave');
    await p.waitForSelector('#modalOverlay.active', { state: 'detached' });
    assert.equal(p.writes.at(-1).postDataJSON().policy.dailyLimit, 5);
    await p.click('[data-reject]');
    await p.click('#modalFooter [data-action=hideModal]');
    await p.click('[data-review]');
    await p.waitForSelector('#exprTiny');
    await p.fill('#exprImportName', 'edited_bell');
    await p.click('#exprImportSave');
    await p.waitForSelector('#modalOverlay.active', { state: 'detached' });
    assert.equal(p.writes.at(-1).postDataJSON().action, 'approve');
    assert.equal(p.writes.length, 3);
    await p.goto('/auth/discord/login?as=member');
    await p.click('[data-member-app=expressions]');
    await p.click('[data-vote]');
    await p.click('[data-submit=emoji]');
    await p.setInputFiles('#exprImportFile', file);
    await p.waitForSelector('#exprTiny');
    await p.click('#exprImportSave');
    await p.waitForSelector('#modalOverlay.active', { state: 'detached' });
    assert.deepEqual(p.writes.slice(-2).map(r => r.postDataJSON().action), ['vote', 'submit']);
    assert.ok(p.writes.slice(-2).every(r => r.url().endsWith('/api/member/expressions')));
  });
}

test('Expression batch never repeats accepted files after a refusal', async t => {
  const { open } = await fixture(t);
  const p = await open(390);
  const writes = [];
  await p.route('**/api/expressions/import', route => {
    writes.push(route.request().postDataJSON().name);
    return writes.length === 2 ? route.fulfill({ status: 409, json: { error: 'Second file refused' } }) : route.fulfill({ json: { savedID: 'accepted' } });
  });
  await p.goto('/#expressions');
  await p.click('#exprUpload');
  const files = ['first', 'second'].map(name => ({
    name: name + '.png', mimeType: 'image/png',
    buffer: Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=', 'base64')
  }));
  await p.setInputFiles('#exprImportFile', files);
  await p.click('#exprBatch');
  await p.click('#confirmOK');
  await p.waitForSelector('#editorError');
  assert.equal(await p.inputValue('#exprImportName'), 'second');
  await p.click('#exprImportSave');
  await p.waitForSelector('#expr-vault[aria-selected=true]');
  assert.deepEqual(writes, ['first', 'second', 'second']);
  assert.equal(p.writes.length, 0);
});

for (const engine of [undefined, webkit]) {
  const browser = engine ? 'WebKit' : 'Chromium';
  test('Discovery isolates errors, filters, previews and keeps provider imports in the Vault ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    let fails = true;
    await p.route('**/api/expressions/discover?*', route => {
      if (fails && route.request().url().includes('provider=freesound')) {
        fails = false;
        return route.fulfill({ status: 429, json: { error: 'Rate limited' } });
      }
      return route.fallback();
    });
    await p.goto('/#expressions');
    await p.click('#expr-discover');
    await p.click('#expr-all');
    await p.waitForSelector('#exprDiscoverResults .expr-bulk-actions:has-text("Rate limited")');
    await p.waitForSelector('text=happy_bell');
    await p.getByRole('button', { name: 'Retry', exact: true }).click();
    await p.waitForSelector('#exprDiscoverResults [data-expr-play]');
    await p.selectOption('#exprProvider', 'freesound');
    await p.selectOption('#exprCategory', 'Applause');
    await p.click('#exprPopular');
    await p.focus('#exprDiscoverQuery');
    const queried = p.waitForRequest(r => r.url().includes('q=party') && r.url().includes('sort=popular'));
    await p.keyboard.type('party');
    await queried;
    assert.equal(await p.locator('#exprDiscoverQuery:focus').count(), 1);
    await p.getByRole('button', { name: 'Load more', exact: true }).click();
    await p.waitForSelector('.expr-discovery-list > div:nth-child(2)');
    assert.ok(await p.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1));
    await p.locator('#exprDiscoverResults [data-expr-play]').first().click();
    await p.waitForSelector('#exprDiscoverResults .is-playing');
    await p.locator('[data-discover-import]').first().click();
    await p.waitForSelector('#exprWave');
    assert.equal(await p.inputValue('#exprImportEmoji'), '👏');
    await p.click('#exprImportSave');
    await p.waitForSelector('#editorError');
    assert.equal(p.writes.length, 0);
    await p.check('#exprRights');
    await p.click('#exprImportSave');
    await p.waitForSelector('#expr-vault[aria-selected=true]');
    assert.equal(p.writes.length, 1);
    const payload = p.writes[0].postDataJSON();
    assert.equal(payload.discoveryID, 'sound');
    assert.equal(payload.rightsConfirmed, true);
    assert.equal(payload.source, undefined);
    assert.equal(Buffer.from(payload.mediaBase64, 'base64').length, 499200);
  });

  test('Discovery and local replacements stop for explicit swap confirmation ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    let saved;
    await p.route('**/api/expressions/import', route => {
      saved = route.request().postDataJSON();
      return route.fulfill({ json: { savedID: 'v-0001' } });
    });
    await p.goto('/#expressions');
    const swap = '[data-quick-swap-out="100000000000000004"]';
    await p.click(swap);
    await p.click('#exprSwapUpload');
    await p.waitForSelector('#exprImportFile');
    assert.equal(await p.locator('#exprPublish').count(), 0);
    await p.keyboard.press('Escape');
    await p.click(swap);
    await p.click('#exprSwapDiscover');
    assert.equal(await p.inputValue('#exprDiscoverQuery'), 'image 20261214');
    await p.click('[data-discover-import]');
    await p.waitForSelector('#exprCrop');
    await p.check('#exprRights');
    await p.click('#exprImportSave');
    await p.waitForSelector('#exprSwapConfirm');
    assert.equal(saved.discoveryID, 'bell');
    assert.equal(p.writes.length, 0);
    assert.equal(await p.inputValue('[name=exprSwapChoice]:checked'), 'v-0001');
    const confirmed = p.waitForRequest(r => r.url().endsWith('/api/expressions/action'));
    await p.click('#exprSwapConfirm');
    await confirmed;
    assert.equal(p.writes.length, 1);
    assert.equal(p.writes[0].postDataJSON().action, 'swapExpressions');
  });
}

test('Discovery stays optional and a full server still accepts a private import', async t => {
  const { open } = await fixture(t);
  const p = await open(390, 'dark');
  await p.goto('/#commands');
  let enabled = false;
  await p.route('**/api/expressions{,?*}', async route => {
    const response = await route.fetch();
    const json = await response.json();
    if (!enabled) json.providers = [];
    json.emojiCapacity.staticUsed = json.emojiCapacity.staticLimit;
    await route.fulfill({ response, json });
  });
  await p.goto('/#expressions');
  await p.click('#expr-discover');
  await p.waitForSelector('#exprResults .ub-empty');
  assert.match(await p.innerText('#exprResults'), /No providers enabled/);
  assert.equal(await p.isEnabled('#exprUpload'), true);
  enabled = true;
  await p.click('#exprRefreshBtn');
  await p.click('[data-discover-import]');
  await p.waitForSelector('#exprCrop');
  assert.equal(await p.isDisabled('#exprPublish'), true);
  await p.check('#exprRights');
  await p.click('#exprImportSave');
  await p.waitForSelector('#expr-vault[aria-selected=true]');
  assert.deepEqual(p.writes.map(r => r.postDataJSON().action), ['import']);
});

// This catalog exists only inside the intercepted Game Tracker response.
function orbitLeague(data, { empty = false, solo = false, sessionsOnly = false } = {}) {
  const game = { id: 'orbit', displayName: 'Orbit League', scoreUnit: 'MMR' };
  const provider = {
    id: 'orbitStats', displayName: 'Orbit Stats', supportedGames: ['orbit'], playerIDHint: 'Numeric racer ID',
    isConfigured: !empty && !sessionsOnly, hasCredential: !empty && !sessionsOnly,
    capabilities: sessionsOnly ? [] : ['rankedScore'],
    metrics: sessionsOnly ? [] : [{ id: 'rankedScore', displayName: 'Rating', canTrigger: true },
      { id: 'wins', displayName: 'Races won', canTrigger: false }]
  };
  const profile = { ...data.players[0], id: 'o1', game: game.id, gameDisplayName: game.displayName,
    provider: provider.id, playerID: '90213478', score: sessionsOnly ? null : 1640, rankName: null, season: null };
  if (solo) {
    data.catalog = { games: [], providers: [] };
    data.players = [];
    data.history = [];
    delete data.clubSync;
    delete data.clubRecap;
  }
  data.catalog.games.push(game);
  data.catalog.providers.push(provider);
  if (!empty) data.players.push(profile);
}

for (const engine of [undefined, webkit]) {
  const name = engine ? 'WebKit' : 'Chromium';
  test('Game Tracker creates profiles from the header and a game, retains refused drafts and retries only reads ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.goto('/#commands');
    await overrideRead(p, '/api/gametracker', data => orbitLeague(data, { empty: true }));
    await p.goto('/#gametracker');
    await p.click('#gametrackerAddPlayer');
    await p.fill('#gtPlayerID', 'Nova#1234');
    const channel = p.locator('#gtEditorBody [role=combobox]');
    await channel.fill('general');
    await p.locator('#gtEditorBody [role=option]').first().click();
    p.writeStatus = 503;
    await p.click('#gtEditorSave');
    await p.waitForSelector('#editorError');
    assert.equal(await p.inputValue('#gtPlayerID'), 'Nova#1234');
    p.writeStatus = 0;
    await p.route('**/api/gametracker', r => r.fulfill({ status: 503, json: {} }), { times: 1 });
    await p.click('#gtEditorSave');
    await p.click('#gametrackerPlayersReadNotice button');
    await p.waitForSelector('#gametrackerPlayersReadNotice', { state: 'detached' });
    assert.equal(p.writes.length, 2);
    assert.equal(p.writes[1].postDataJSON().player.game, 'theFinals');
    assert.equal(p.writes[1].postDataJSON().player.id, null);
    await p.focus('[data-gt-mode=players]');
    await p.keyboard.press('ArrowRight');
    await p.waitForSelector('[data-gt-mode=games]:focus');
    assert.equal(await p.locator('#gtModes [tabindex="0"]').count(), 1);
    await p.click('[data-add-game=orbit]');
    assert.equal(await p.inputValue('#gtProvider'), 'orbitStats');
    assert.equal(await p.getAttribute('#gtPlayerID', 'placeholder'), 'Numeric racer ID');
    await p.fill('#gtPlayerID', '90213478');
    await p.click('#gtConnectDraft');
    await p.keyboard.press('Escape');
    assert.equal(await p.inputValue('#gtPlayerID'), '90213478');
    await channel.fill('general');
    await p.locator('#gtEditorBody [role=option]').first().click();
    const refreshed = p.waitForResponse('**/api/gametracker');
    await p.click('#gtEditorSave');
    await p.waitForSelector('#modalOverlay.active', { state: 'detached' });
    assert.ok((await refreshed).ok());
    const update = p.writes[2].postDataJSON();
    assert.equal(update.action, 'upsertPlayer');
    assert.equal(update.player.game, 'orbit');
    assert.equal(update.player.provider, 'orbitStats');
    assert.equal(update.player.playerID, '90213478');
  });

  test('Game Tracker keeps game units, search, style stats and test destinations separate ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440, 'dark');
    await p.goto('/#commands');
    await overrideRead(p, '/api/gametracker', orbitLeague);
    await p.goto('/#gametracker');
    await p.waitForSelector('[data-game=orbit]');
    assert.match(await p.innerText('[data-game=orbit]'), /1,640 MMR/);
    await p.locator('#gtSearch').pressSequentially('9021');
    assert.equal(await p.locator('[data-player-edit]').count(), 1);
    assert.ok(await p.isVisible('#gtSearch:focus'));
    await p.fill('#gtSearch', '');
    await p.selectOption('#gtGameFilter', 'orbit');
    assert.equal(await p.locator('[data-player-edit]').count(), 1);
    await p.click('[data-gt-mode=games]');
    assert.equal(await p.locator('[data-game=orbit] :is(#gtClubTools,#gtEmojiServer)').count(), 0);
    await p.click('[data-gt-posts=orbitStats]');
    assert.deepEqual(await p.locator('[data-stat-list=sharedStats]').evaluateAll(xs => xs.map(x => x.value)), ['rankedScore', 'wins']);
    assert.equal(await p.locator('[data-insert="{rank}"]').count(), 0);
    assert.match(await p.innerText('#gtTestDestination'), /Swift Lounge.*general/);
    await p.click('#gtSendTest');
    await p.waitForSelector('#confirmOverlay.active');
    assert.match(await p.innerText('#confirmOverlay'), /Orbit League.*90213478.*Swift Lounge.*general/);
    await p.keyboard.press('Escape');
    const refreshed = p.waitForResponse('**/api/gametracker');
    await p.click('#gtStyleSave');
    await p.waitForSelector('#modalOverlay.active', { state: 'detached' });
    assert.ok((await refreshed).ok());
    const updates = p.writes.filter(r => r.url().endsWith('/update')).map(r => r.postDataJSON());
    assert.equal(updates.length, 1);
    assert.equal(updates[0].styleGame, 'orbit');
    assert.equal(updates[0].styleProvider, 'orbitStats');
    assert.deepEqual(updates[0].style.announceOn, ['rankedScore']);
    await p.click('[data-gt-posts=orbitStats]');
    await p.click('#gtSendTest');
    await p.click('#confirmOK');
    await p.waitForSelector('#gtStyleHint:text("Test posts sent")');
    const sent = p.writes.filter(r => r.url().endsWith('/update')).at(-1).postDataJSON();
    assert.equal(sent.action, 'sendTest');
    assert.equal(sent.playerID, 'o1');
    assert.equal(sent.testChannelID, 't100');
    await p.keyboard.press('Escape');
    await p.click('[data-gt-mode=players]');
    assert.equal(await p.inputValue('#gtGameFilter'), 'orbit');
  });

  test('Game Tracker resumes a connected draft and restores only the chosen game’s defaults ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.goto('/#commands');
    await overrideRead(p, '/api/gametracker', data => {
      orbitLeague(data, { empty: true });
      if (p.writes.some(r => r.url().endsWith('/credential'))) {
        Object.assign(data.catalog.providers.at(-1), { isConfigured: true, hasCredential: true });
      }
      if (!p.writes.some(r => r.postDataJSON().resetStyle)) {
        data.postStyles = { 'orbit/orbitStats': { ...data.announcementStyle, layout: 'compact' } };
      }
    });
    await p.goto('/#gametracker');
    await p.click('[data-gt-mode=games]');
    await p.click('[data-add-game=orbit]');
    await p.fill('#gtName', 'Nova');
    await p.fill('#gtPlayerID', '4312');
    await p.locator('#gtEditorBody [role=combobox]').fill('general');
    await p.locator('#gtEditorBody [role=option]').first().click();
    const channel = await p.inputValue('#gtChannel');
    await p.click('#gtConnectDraft');
    await p.fill('#gtKeyInput', 'fixture-only');
    await p.click('#gtKeySave');
    await p.waitForSelector('#gtEditorSave:enabled');
    assert.equal(p.writes[0].postDataJSON().provider, 'orbitStats');
    assert.ok(await p.isHidden('#gtConnectDraft'));
    assert.equal(await p.inputValue('#gtPlayerID'), '4312');
    assert.equal(await p.inputValue('#gtName'), 'Nova');
    assert.equal(await p.inputValue('#gtChannel'), channel);
    await p.keyboard.press('Escape');
    await p.click('[data-gt-posts=orbitStats]');
    assert.ok(await p.isDisabled('#gtSendTest'));
    await p.click('#gtResetStyle');
    await p.click('#confirmCancel');
    assert.equal(p.writes.length, 1);
    await p.click('#gtResetStyle');
    const refreshed = p.waitForResponse('**/api/gametracker');
    await p.click('#confirmOK');
    assert.ok((await refreshed).ok());
    await p.waitForSelector('[data-game=orbit] .ub-row-desc:text("Using defaults")');
    assert.deepEqual(p.writes[1].postDataJSON(), { action: 'updateStyle', styleGame: 'orbit', styleProvider: 'orbitStats', resetStyle: true });
  });

  test('Game Tracker supports presence-only catalogs and preserves unavailable profiles ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.goto('/#commands');
    await overrideRead(p, '/api/gametracker', data => {
      const old = data.players[0];
      orbitLeague(data, { solo: true, sessionsOnly: true });
      data.players.push(old);
    });
    await p.goto('/#gametracker');
    await p.click('[data-game=theFinals] [data-player-edit]');
    assert.equal(await p.inputValue('#gtGame'), 'theFinals');
    assert.equal(await p.inputValue('#gtProvider'), 'finalsID');
    assert.ok(await p.isDisabled('#gtEditorSave'));
    await p.selectOption('#gtGame', 'orbit');
    await p.click('#gtEditorSave');
    await p.waitForSelector('#confirmOverlay.active');
    assert.match(await p.innerText('#confirmOverlay'), /baseline/);
    await p.keyboard.press('Escape');
    await p.keyboard.press('Escape');
    assert.equal(p.writes.length, 0);
    await p.click('[data-gt-mode=games]');
    assert.doesNotMatch(await p.innerText('#gametrackerView'), /finals\.id|THE FINALS|rank badges|club sync/i);
    await p.click('[data-gt-posts=orbitStats]');
    assert.ok(await p.isHidden('[data-seg=sample]'));
    assert.ok(await p.isEnabled('#gtStyleSave'));
    await p.keyboard.press('Escape');
    await p.click('[data-gt-mode=defaults]');
    assert.ok(await p.isHidden('#gtDaily'));
    assert.ok(await p.isVisible('#gtSessions'));
  });
}

for (const engine of [undefined, webkit]) {
  const browser = engine ? 'WebKit' : 'Chromium';
  test('Expressions full swap review, cancellation and reuse of a saved source ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    let imports = 0;
    await p.route('**/api/expressions{,?*}', async route => {
      const response = await route.fetch();
      const json = await response.json();
      json.emojiCapacity.staticUsed = json.emojiCapacity.staticLimit;
      const template = json.vault.find(v => v.id === 'v-0001');
      for (const name of ['alpha', 'bravo', 'charlie', 'zebra']) {
        json.vault.push({ ...template, id: name, name, totalUses: 0, isFavourite: false, collectionIDs: [] });
      }
      if (imports) {
        json.vault.find(v => v.id === 'v-0001').source = {
          itemID: '1', provider: 'Emoji.gg', title: 'happy_bell', author: 'Fixture artist',
          page: 'https://emoji.gg/emoji/fixture', license: 'Check item licence'
        };
      }
      await route.fulfill({ response, json });
    });
    await p.route('**/api/expressions/import', route => {
      imports++;
      return route.fulfill({ json: { savedID: 'v-0001' } });
    });
    await p.goto('/#expressions');
    await p.click('#expr-discover');
    await p.click('[data-discover-import]');
    await p.waitForSelector('#exprCrop');
    await p.check('#exprRights');
    await p.click('#exprSaveSwap');
    await p.waitForSelector('#exprSwapConfirm:enabled');
    await p.keyboard.press('Escape');
    assert.equal(imports, 1);
    assert.equal(p.writes.length, 0);
    await p.click('#expr-server');
    await p.click('[data-quick-swap-out="100000000000000004"]');
    await p.fill('#exprSwapSearch', 'zebra');
    await p.fill('#exprSwapSearch', '');
    assert.equal(await p.inputValue('[name=exprSwapChoice]:checked'), 'zebra');
    assert.match(await p.innerText('#exprSwapSummary'), /with zebra/);
    await p.focus('[name=exprSwapChoice]:checked');
    await p.keyboard.press('ArrowUp');
    assert.equal(await p.locator('[name=exprSwapChoice]:focus:checked').count(), 1);
    assert.doesNotMatch(await p.innerText('#exprSwapSummary'), /with zebra/);
    await p.click('#exprSwapDiscover');
    await p.click('[data-discover-saved]');
    assert.equal(await p.inputValue('[name=exprSwapChoice]:checked'), 'v-0001');
    const refreshed = p.waitForResponse(response => new URL(response.url()).pathname === '/api/expressions');
    await p.click('#exprSwapConfirm');
    await (await refreshed).finished();
    await p.waitForSelector('#modalOverlay.active', { state: 'detached' });
    assert.equal(imports, 1);
    assert.deepEqual(p.writes.map(r => r.postDataJSON().action), ['swapExpressions']);
    assert.equal(p.writes[0].postDataJSON().targetVaultID, 'v-0001');
  });

  test('Expressions duration, related terms and manual trim ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.goto('/#expressions');
    await p.click('#expr-soundboard');
    await p.click('#expr-discover');
    assert.equal(await p.inputValue('#exprDuration'), 'reaction');
    await p.locator('#exprRelated button').filter({ hasText: 'Laugh' }).click();
    assert.match(await p.innerText('#exprRelated'), /giggle/);
    await p.selectOption('#exprDuration', 'quick');
    await p.waitForSelector('#exprDiscoverResults .ub-help:has-text("2.0s")');
    await p.selectOption('#exprDuration', 'all');
    await p.waitForSelector('#exprDiscoverResults .ub-help:has-text("Trim required")');
    await p.click('[data-discover-import]');
    await p.waitForSelector('#exprWave');
    await p.locator('#exprTo').evaluate(el => { el.value = '96000'; el.dispatchEvent(new Event('input', { bubbles: true })); });
    await p.check('#exprRights');
    await p.click('#exprImportSave');
    await p.waitForSelector('#expr-vault[aria-selected=true]');
    assert.equal(Buffer.from(p.writes[0].postDataJSON().mediaBase64, 'base64').length, 192000);
    assert.equal(p.writes.length, 1);
  });
}

test('Expressions expired editor and provider-free takeover preserve the Vault', async t => {
  const { open } = await fixture(t);
  const p = await open(390, 'dark');
  let disabled = false, attempts = 0;
  await p.route('**/api/expressions{,?*}', async route => {
    const response = await route.fetch();
    const json = await response.json();
    if (disabled) json.providers = [];
    await route.fulfill({ response, json });
  });
  await p.route('**/api/expressions/import', route => {
    disabled = true;
    attempts++;
    return route.fulfill({ status: 410, json: { error: 'discovery_expired', message: 'Result expired' } });
  });
  await p.goto('/#expressions');
  await p.click('#expr-discover');
  await p.click('[data-discover-import]');
  await p.waitForSelector('#exprCrop');
  await p.check('#exprRights');
  await p.fill('#exprImportName', 'my_edit');
  await p.click('#exprImportSave');
  await p.waitForSelector('#editorError');
  assert.equal(await p.inputValue('#exprImportName'), 'my_edit');
  await p.click('#exprDestination button');
  await p.waitForSelector('#exprResults .ub-empty');
  assert.match(await p.innerText('#exprResults'), /No providers enabled/);
  await p.click('#expr-vault');
  await p.fill('#exprSearch', 'crown');
  await p.waitForSelector('.expr-row');
  assert.equal(attempts, 1);
  assert.equal(p.writes.length, 0);
});

test('Expressions animated Discover import keeps GIF frames and filter selection stays accessible', async t => {
  const { open } = await fixture(t);
  const p = await open(390);
  const gif = 'R0lGODlhAQABAIAAAP8AAAAA/yH5BAAKAAAALAAAAAABAAEAAAICRAEAIfkEAAoAAAAsAAAAAAEAAQAAAgJMAQA7';
  await p.route('**/api/expressions/discover/media?*', route => route.fulfill({ contentType: 'image/gif', body: Buffer.from(gif, 'base64') }));
  await p.route('**/api/expressions/discover?*', async route => {
    const response = await route.fetch();
    const json = await response.json();
    json.results[0].animated = true;
    await route.fulfill({ response, json });
  });
  await p.goto('/#expressions');
  await p.locator('.expr-row-check:enabled').first().focus();
  await p.keyboard.press('Space');
  await p.waitForSelector('.expr-row-check:checked:focus');
  assert.ok(await p.locator('#exprSelectAll').evaluate(el => el.indeterminate));
  await p.fill('#exprSearch', 'missing fixture');
  await p.click('#exprResetFilters');
  assert.equal(await p.locator('.expr-row-check:checked').count(), 1);
  await p.click('#expr-discover');
  await p.click('[data-discover-import]');
  await p.waitForSelector('#exprCrop');
  await p.check('#exprRights');
  await p.click('#exprImportSave');
  await p.waitForSelector('#expr-vault[aria-selected=true]');
  assert.equal(p.writes[0].postDataJSON().mediaBase64, gif);
});

for (const engine of [undefined, webkit]) {
  test('Density keeps controls full-size and commands reflow in reading order ' + (engine ? 'WebKit' : 'Chromium'), async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(1280);
    await p.setViewportSize({ width: 1280, height: 800 });
    await p.goto('/#commands');
    const rows = p.locator('#commandsCatalog .ub-item');
    const measure = async () => {
      const first = await rows.first().boundingBox();
      const second = await rows.nth(1).boundingBox();
      const track = await rows.first().locator('.switch-track').boundingBox();
      return { first, second, switchSize: [track.width, track.height] };
    };
    const normal = await measure();
    assert.equal(normal.first.y, normal.second.y);
    assert.ok(normal.first.x + normal.first.width < normal.second.x);
    assert.ok(normal.first.y < 260);
    await p.goto('/#userprefs');
    await p.getByRole('radio', { name: 'Comfortable' }).focus();
    await p.keyboard.press('ArrowRight');
    await p.goto('/#commands');
    await p.reload();
    const compact = await measure();
    assert.ok(compact.first.height < normal.first.height);
    assert.deepEqual(compact.switchSize, normal.switchSize);
    await p.setViewportSize({ width: 390, height: 844 });
    const phone = await measure();
    assert.equal(phone.first.x, phone.second.x);
    assert.ok(phone.first.y + phone.first.height <= phone.second.y);
    assert.deepEqual(phone.switchSize, normal.switchSize);
    await p.locator('#commandsSearch').pressSequentially('music');
    assert.ok(await p.locator('#commandsSearch:focus').count());
    assert.ok(await p.locator('.music-watch-link:visible').count());
    assert.equal(p.writes.length, 0);
  });
}

for (const engine of [undefined, webkit]) {
  const browser = engine ? 'WebKit' : 'Chromium';
  test('Expressions keep Vault editing available while soundboard capacity is unknown ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    let unavailable = true;
    await p.route('**/api/expressions{,?*}', async route => {
      const response = await route.fetch();
      const json = await response.json();
      json.soundboardCapacity = { used: 0, limit: 8, available: !unavailable };
      json.sounds = [];
      if (unavailable) json.providers = json.providers.filter(provider => provider.kind === 'sound');
      await route.fulfill({ response, json });
    });
    await p.goto('/#expressions');
    await p.click('#expr-soundboard');
    assert.match(await p.innerText('#exprResults'), /Could not read the soundboard/);
    assert.equal(await p.innerText('#expr-server'), 'On server');
    assert.equal(await p.locator('#exprSearch, #exprCardInsights').count(), 0);
    await p.click('#expr-vault');
    assert.equal(await p.locator('[data-add-live], [data-quick-swap-in]').count(), 0);
    await p.click('#expr-discover');
    await p.click('[data-discover-import]');
    await p.waitForSelector('#exprWave');
    assert.ok(await p.isDisabled('#exprPublish'));
    assert.ok(await p.isEnabled('#exprImportSave'));
    assert.match(await p.innerText('#exprDestination'), /capacity unavailable/);
    await p.keyboard.press('Escape');
    unavailable = false;
    await p.click('#exprRefreshBtn');
    await p.waitForSelector('#expr-all');
    await p.click('#expr-vault');
    await p.waitForSelector('[data-add-live]');
    assert.equal(p.writes.length, 0);
  });

  test('Discovery keeps the remaining source and cancels pending media on a new search ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    let reduced = false;
    await p.route('**/api/expressions{,?*}', async route => {
      const response = await route.fetch();
      const json = await response.json();
      if (reduced) json.providers = json.providers.filter(provider => provider.kind === 'sound');
      await route.fulfill({ response, json });
    });
    await p.goto('/#expressions');
    await p.click('#expr-discover');
    await p.click('#expr-all');
    await p.waitForSelector('[data-expr-play="sound"]');
    reduced = true;
    await p.click('#exprRefreshBtn');
    await p.waitForSelector('#expr-soundboard[aria-selected="true"]');
    await p.waitForSelector('#expr-all', { state: 'detached' });
    let release;
    const held = new Promise(resolve => { release = resolve; });
    await p.route('**/api/expressions/discover/media?*', async route => {
      await held;
      await route.fulfill({ status: 410, body: '' }).catch(() => {});
    });
    const loading = p.waitForRequest(r => r.url().includes('/discover/media?'));
    await p.click('[data-discover-import]');
    await loading;
    const aborted = p.waitForEvent('requestfailed', r => r.url().includes('/discover/media?'));
    await p.fill('#exprDiscoverQuery', 'laugh');
    release();
    await aborted;
    await p.waitForSelector('[data-discover-import]:enabled');
    assert.equal(await p.locator('#modalOverlay.active').count(), 0);
    assert.equal(p.writes.length, 0);
  });
}
