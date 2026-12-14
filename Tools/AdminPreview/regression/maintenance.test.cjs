const test = require('node:test');
const assert = require('node:assert/strict');
const { fixture, webkit } = require('./fixture.cjs');

for (const engine of [undefined, webkit]) {
  const browser = engine ? 'WebKit' : 'Chromium';

  test('Dashboard skips hidden artwork and logout restores the sign-in background ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(1440);
    await p.goto('/#commands');
    await p.waitForSelector('#cmdMaster');
    const artwork = p.locator('#bgStream, #bgSymbols > *');
    assert.equal(await artwork.count(), 0);
    await p.setViewportSize({ width: 390, height: 844 });
    await p.waitForSelector('#mobileLogout:visible');
    assert.equal(await artwork.count(), 0);
    await p.click('#mobileLogout');
    await p.waitForSelector('#authScreen:not(.hidden) #bgSymbols svg');
    const count = await artwork.count();
    assert.ok(count > 0);
    await p.setViewportSize({ width: 1440, height: 940 });
    await p.waitForSelector('#authBotName:visible');
    assert.equal(await artwork.count(), count);
    assert.equal(p.writes.length, 1);
    assert.equal(new URL(p.writes[0].url()).pathname, '/auth/logout');
  });

  test('Editor radio choices keep focus, draft values and one tab stop ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    const exercise = async selector => {
      const group = p.locator(selector);
      const entry = group.locator('[tabindex="0"]');
      assert.equal(await entry.count(), 1);
      await entry.focus();
      await p.keyboard.press('End');
      await p.keyboard.press('ArrowRight');
      const first = group.getByRole('radio').first();
      assert.ok(await first.evaluate(el => el === document.activeElement && el.getAttribute('aria-checked') === 'true'));
      assert.equal(await entry.count(), 1);
      assert.equal(await group.locator('[aria-checked=true]').count(), 1);
      assert.ok(await group.evaluate(el => el.scrollWidth <= el.clientWidth + 1));
      assert.ok(await first.evaluate(el => {
        const style = getComputedStyle(el);
        return style.outlineStyle !== 'none' && parseFloat(style.outlineWidth) >= 2;
      }), selector + ' keyboard focus ring');
      const rect = await first.boundingBox();
      assert.ok(rect.width >= 24 && rect.height >= 24);
    };
    await p.goto('/#announcer');
    await p.locator('[data-config-edit]').first().click();
    await p.fill('#acName', 'Unsaved name');
    await exercise('#acSymbols');
    await exercise('#acColours');
    assert.equal(await p.inputValue('#acName'), 'Unsaved name');
    assert.equal(await p.inputValue('#acSymbol'), await p.getAttribute('#acSymbols [aria-checked=true]', 'data-symbol'));
    assert.equal(await p.inputValue('#acTint'), 'purple');
    await p.keyboard.press('Escape');
    await p.goto('/#patchy');
    await p.locator('[data-patchy-edit]').first().click();
    await p.click('#peColours [data-color=""]');
    await exercise('#peColours');
    await p.click('[data-color="#2563EB"]');
    assert.equal(await p.inputValue('#peAccentCustom'), '#2563eb');
    assert.ok(await p.locator('#peColours [aria-checked=true]:focus').count());
    await p.locator('#peAccentCustom').evaluate(el => {
      el.value = '#123456';
      el.dispatchEvent(new Event('input', { bubbles: true }));
    });
    assert.equal(await p.locator('#peColours [aria-checked=true]').count(), 0);
    assert.equal(await p.locator('#peColours [tabindex="0"]').count(), 1);
    const save = p.waitForRequest('**/api/patchy/target/upsert');
    await p.click('#patchyEditorSave');
    assert.equal((await save).postDataJSON().target.embedColorHex, '#123456');
    await p.goto('/components');
    await exercise('#sampleColours');
  });

  test('Bootstrap reads each needed endpoint once and refreshes on re-entry ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    for (const route of ['overview', 'analytics', 'commands', 'announcer', 'login']) {
      const p = await open(1440);
      const reads = [];
      p.on('request', r => { if (r.method() === 'GET') reads.push(new URL(r.url()).pathname); });
      const count = path => reads.filter(url => url === '/api/' + path).length;
      if (route === 'login') await p.route('**/api/me', r => r.fulfill({ status: 401, json: {} }));
      if (route === 'overview') {
        // Deliver feature failures after the faster dashboard response.
        for (const service of ['patchy', 'sweep']) {
          await p.route('**/api/' + service, async request => {
            await p.waitForSelector('#opsAttentionInline [data-review-view=activity]');
            await request.fallback();
          }, { times: 1 });
        }
      }
      await p.goto('/#' + route, { waitUntil: 'networkidle' });
      if (route === 'overview') {
        for (const service of ['patchy', 'sweep']) {
          assert.ok(await p.isVisible('#opsAttentionInline [data-review-view=' + service + ']'), service + ' failure');
        }
      }
      assert.equal(count('auth/options'), 1, route + ' sign-in options');
      assert.equal(count('overview'), route === 'login' ? 0 : 1, route + ' overview');
      assert.equal(count('analytics'), ['overview', 'analytics'].includes(route) ? 1 : 0, route + ' analytics');
      if (route === 'announcer' || route === 'overview') {
        assert.equal(count(route), 1);
        await p.click('#sidebar [data-view=commands]');
        await p.waitForSelector('#cmdMaster');
        await Promise.all([p.waitForRequest('**/api/' + route), p.click('#sidebar [data-view=' + route + ']')]);
        assert.equal(count(route), 2);
      }
      assert.equal(p.writes.length, 0);
      await p.close();
    }
  });

  test('Announcer actions recover after failure and reconnect stops on navigation ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(1440);
    await p.goto('/#announcer', { waitUntil: 'networkidle' });
    p.writeStatus = 503;
    for (const id of ['announcerReconnect', 'announcerTest']) {
      await p.click('#' + id);
      await p.waitForSelector('#' + id + ':enabled');
    }
    p.writeStatus = 0;
    await p.click('#announcerTest');
    await p.waitForSelector('#announcerTest:enabled');
    await p.click('#announcerReconnect');
    await p.waitForFunction(() => SwiftBotLifecycle.activeTimerCount('announcer') === 1);
    await p.click('#sidebar [data-view=commands]');
    await p.waitForSelector('#cmdMaster');
    assert.equal(await p.evaluate(() => SwiftBotLifecycle.activeTimerCount('announcer')), 0);
    assert.equal(p.writes.length, 4);
  });

  test('Welcome invite refresh retains the draft and allows retry ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    await p.goto('/#welcome');
    await p.click('[data-welcome-rule=inviteRoles] [data-welcome-edit]');
    await p.click('#wfInviteAdd');
    const invite = p.locator('.wf-invite-code').last();
    await invite.fill('unfinished');
    p.writeStatus = 503;
    await p.click('#wfInviteRefresh');
    await p.waitForSelector('#wfInviteRefresh:enabled');
    assert.match(await p.textContent('#wfInviteHint'), /invite|refused/i);
    assert.equal(await invite.inputValue(), 'unfinished');
    p.writeStatus = 0;
    await p.click('#wfInviteRefresh');
    await p.waitForSelector('#wfInviteRefresh:enabled');
    assert.equal(await invite.inputValue(), 'unfinished');
    assert.equal(p.writes.length, 2);
  });
}
