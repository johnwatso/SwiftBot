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
