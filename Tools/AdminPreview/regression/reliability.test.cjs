const test = require('node:test');
const assert = require('node:assert/strict');
const { fixture, webkit } = require('./fixture.cjs');

for (const engine of [undefined, webkit]) {
  const name = engine ? 'WebKit' : 'Chromium';
  test('Only the current session expires on an explicit API refusal ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open();
    await p.addInitScript(() => { window.originalTransport = window.fetch; });
    await p.goto('/#commands');
    await p.waitForSelector('#cmdMaster');
    await p.route('**/api/check/*', route => route.fulfill({
      status: 401, json: { error: route.request().url().split('/').pop() }
    }));
    await p.route('**/auth/check', r => r.fulfill({ status: 401, json: { error: 'unauthorized' } }));
    assert.deepEqual(await p.evaluate(async () => [
      window.fetch === originalTransport,
      await SwiftBotAPI.getJSON('/api/check/reauth_required').catch(e => e.code),
      (await (await SwiftBotAPI.request('/auth/check')).json()).error
    ]), [true, 'reauth_required', 'unauthorized']);
    let release;
    const gate = new Promise(resolve => { release = resolve; });
    await p.route('**/api/check/old', async route => {
      await gate;
      await route.fulfill({ status: 401, json: { error: 'unauthorized' } });
    });
    const started = p.waitForRequest('**/api/check/old');
    const old = p.evaluate(() => SwiftBotAPI.getJSON('/api/check/old').catch(e => e.status));
    await started;
    await p.evaluate(() => loadMe());
    release();
    assert.equal(await old, 401);
    assert.ok(await p.isVisible('#appShell.active'));
    assert.ok(await p.evaluate(() => !!currentUser));
    let refreshes = 0;
    await p.route('**/api/auth/options', r => { refreshes++; return r.fallback(); });
    assert.deepEqual(await p.evaluate(() => Promise.all([
      SwiftBotAPI.request('/api/check/unauthorized').then(r => r.json()).then(data => data.error),
      SwiftBotAPI.getJSON('/api/check/unauthorized').catch(e => e.code)
    ])), ['unauthorized', 'unauthorized']);
    await p.waitForSelector('#authNotice:has-text("Your session ended")');
    assert.equal(refreshes, 1);
    assert.equal(p.writes.length, 0);
  });

  test('Commands keeps one switch and a pending save through search and navigation ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open();
    await p.goto('/#commands');
    const toggle = p.locator('#cmdMaster');
    const first = await toggle.elementHandle();
    const initial = await toggle.isChecked();
    let release, writes = 0;
    const gate = new Promise(resolve => { release = resolve; });
    await p.route('**/api/config', async route => {
      if (route.request().method() === 'GET') return route.fallback();
      writes++;
      await gate;
      return route.fulfill({ status: 503, json: { error: 'Fixture' } });
    });
    await toggle.focus();
    await p.keyboard.press('Space');
    await p.waitForSelector('#cmdMaster:disabled', { state: 'attached' });
    await p.locator('#commandsSearch').pressSequentially('music');
    await p.click('#sidebar [data-view=overview]');
    await p.click('#sidebar [data-view=commands]');
    assert.ok(await first.evaluate(el => el === document.getElementById('cmdMaster')));
    assert.equal(await toggle.isDisabled(), true);
    release();
    await p.waitForSelector('#cmdMaster:enabled', { state: 'attached' });
    assert.equal(await toggle.isChecked(), initial);
    assert.equal(writes, 1);
  });

  test('Dialog rows follow the same breakpoint in the gallery and production editors ' + name, async t => {
    const { open } = await fixture(t, { engine });
    for (const [url, trigger] of [['/components', '#openEditor'], ['/#announcer', '[data-config-edit]'], ['/#wikibridge', '[data-wiki-edit]']]) {
      const p = await open(1440, 'dark');
      await p.goto(url);
      await p.locator(trigger).first().click();
      const row = p.locator('#modalOverlay.active .automation-editor-row:visible').first();
      for (const width of [1440, 641, 640, 390]) {
        await p.setViewportSize({ width, height: 844 });
        const geometry = await row.evaluate(el => {
          const dialog = el.closest('.modal');
          const rect = dialog.getBoundingClientRect();
          const style = getComputedStyle(el);
          return [getComputedStyle(dialog.parentElement).position, style.flexDirection, style.gap,
            rect.left >= 0 && rect.right <= innerWidth && el.scrollWidth <= el.clientWidth + 1];
        });
        assert.deepEqual(geometry, ['fixed', width > 640 ? 'row' : 'column', width > 640 ? '16px' : '6px', true], url + ' ' + width);
      }
      await p.keyboard.press('Escape');
      await p.waitForSelector('#modalOverlay.active', { state: 'hidden' });
      assert.equal(p.writes.length, 0);
      await p.close();
    }
  });

  test('Lookup and Announcer rebuild dependent fields once and retain drafts ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    await p.goto('/#wikibridge');
    await p.locator('[data-wiki-edit]').first().click();
    await p.fill('#weName', 'My source');
    const aliases = p.locator('[data-remove-alias]');
    const before = await aliases.count();
    for (let i = 1; i <= 2; i++) {
      await p.click('#weAddAlias');
      assert.equal(await aliases.count(), before + i);
      assert.equal(await p.inputValue('#weName'), 'My source');
    }
    await p.keyboard.press('Escape');
    await p.goto('/#announcer');
    await p.locator('[data-config-edit]').first().click();
    await p.fill('#acName', 'My channel');
    for (const checked of [true, false, true]) {
      await p.locator('#acAutoJoinOnStream').setChecked(checked);
      assert.equal(await p.locator('#acIntroduceOnStreamJoin').count(), Number(checked));
      assert.equal(await p.inputValue('#acName'), 'My channel');
    }
    assert.equal(p.writes.length, 0);
  });

  test('Music and Sweep follow-up switches keep keyboard and Cancel behaviour ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    await p.goto('/#commands');
    await p.fill('#commandsSearch', 'music');
    await p.locator('.music-watch-link:visible').first().click();
    const watch = p.getByRole('checkbox', { name: /Watch for music links/ });
    const initial = await watch.isChecked();
    await watch.press('Space');
    assert.equal(await watch.isChecked(), !initial);
    assert.equal(await p.locator('#musicWatchChannels.is-dimmed').count(), Number(initial));
    await p.keyboard.press('Escape');

    // Open the production follow-up without creating a rule.
    await p.goto('/#automations');
    await p.waitForSelector('#automationsRules .ub-item-main');
    await p.evaluate(() => offerAnnouncerFollowUps({
      trigger: { kind: 'userJoinedVoice' }, steps: [{ kind: 'sendMessage' }]
    }, 'rules'));
    const sweep = p.getByRole('checkbox', { name: /Set up a Sweep rule/ });
    assert.ok(await sweep.isChecked());
    await sweep.press('Space');
    assert.equal(await sweep.isChecked(), false);
    assert.doesNotMatch(await p.textContent('#followUpAccept'), /Sweep/);
    await p.keyboard.press('Escape');
    await p.waitForSelector('#modalOverlay.active', { state: 'hidden' });
    assert.equal(p.writes.length, 0);
  });

  test('Game Tracker refuses each action once and restores its controls ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    await p.route('**/api/gametracker', async r => {
      const data = await (await r.fetch()).json();
      await r.fulfill({ json: { ...data, isPollingRuntime: true, clubRecap: { destinationChannelID: 'fixture' } } });
    });
    await p.goto('/#gametracker');
    p.writeStatus = 503;
    await p.click('[data-gt-mode=games]');
    await p.click('#gtClubTools summary');
    for (const id of ['gametrackerCheckNow', 'gtRecapNow']) {
      await p.click('#' + id);
      await p.waitForSelector('#' + id + ':enabled');
    }
    for (const selector of ['.gt-player-enabled', '#gtDaily', '#gtSessions', '#gtClubLeaderboard']) {
      if (selector === '.gt-player-enabled') await p.click('[data-gt-mode=players]');
      if (selector === '#gtDaily') await p.click('[data-gt-mode=defaults]');
      if (selector === '#gtClubLeaderboard') {
        await p.click('[data-gt-mode=games]');
        await p.click('#gtClubTools summary');
      }
      const input = p.locator(selector).first();
      const before = await input.isChecked();
      const done = p.waitForResponse('**/api/gametracker/update');
      await input.focus();
      await p.keyboard.press('Space');
      await done;
      await p.waitForFunction(([selector, before]) => {
        const el = document.querySelector(selector);
        return !el.disabled && el.checked === before;
      }, [selector, before]);
    }
    assert.equal(await p.textContent('#message'), '');
    assert.ok(await p.isVisible('#saveStatusPill.is-visible'));
    await p.click('#gametrackerCheckNow');
    await p.waitForSelector('#gametrackerCheckNow:enabled');
    await p.waitForSelector('#message.error');
    assert.equal(await p.locator('#saveStatusPill.is-visible').count(), 0);
    assert.equal(p.writes.length, 7);
    assert.deepEqual(p.writes.slice(1, 6).map(r => r.postDataJSON().action),
      ['postClubRecap', 'setPlayerEnabled', 'updateSettings', 'updateSettings', 'updateSettings']);
  });
}
