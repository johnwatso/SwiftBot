const test = require('node:test');
const assert = require('node:assert/strict');
const { fixture, webkit } = require('./fixture.cjs');

for (const engine of [undefined, webkit]) {
  const name = engine ? 'WebKit' : 'Chromium';
  test('Hidden views, service notices, hub actions and sign-in respect visibility ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(1440);
    const checkHidden = async () => {
      const leaks = await p.locator('.hidden').evaluateAll(nodes =>
        nodes.filter(el => getComputedStyle(el).display !== 'none').map(el => el.id || el.className));
      assert.deepEqual(leaks, []);
    };
    await p.goto('/#gametracker');
    await p.waitForSelector('[data-player-edit]');
    await checkHidden();
    await p.goto('/#automations');
    await p.waitForSelector('#autoActionNewRule');
    for (const tab of ['events', 'moderation', 'welcome', 'rules']) {
      await p.click('[data-auto-tab=' + tab + ']');
      await checkHidden();
    }
    await p.setViewportSize({ width: 390, height: 844 });
    await checkHidden();
    // Reproduce the file-preview styling before bootstrap removes .hidden.
    await p.evaluate(() => { document.documentElement.dataset.staticAuth = 'true'; });
    assert.equal(await p.locator('#authScreen').evaluate(el => getComputedStyle(el).display), 'grid');
    assert.equal(await p.locator('#appShell').evaluate(el => getComputedStyle(el).display), 'none');
    assert.equal(p.writes.length, 0);
  });

  test('Preferences ignore legacy motion overrides and retain other settings ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    await p.goto('/#userprefs');
    await p.waitForSelector('#prefsStartPage');
    const key = await p.evaluate(() => prefsStorageKey());
    assert.ok(key);
    const saved = { theme: 'dark', wallpaper: 'aurora', accent: 'teal', compactMode: false, startPage: 'overview' };
    for (const motion of ['full', 'reduce']) {
      await p.emulateMedia({ reducedMotion: motion === 'full' ? 'reduce' : 'no-preference' });
      await p.evaluate(({ key, prefs }) => localStorage.setItem(key, JSON.stringify(prefs)), { key, prefs: { ...saved, motion } });
      await p.reload();
      await p.waitForSelector('#prefsStartPage');
      assert.equal(await p.locator('#prefsMotion').count(), 0);
      assert.equal(await p.getByText(/^(reduce )?motion$/i).count(), 0);
      assert.equal(await p.evaluate(() => prefersReducedMotion()), motion === 'full');
      assert.equal(await p.inputValue('#prefsStartPage'), saved.startPage);
      await p.getByRole('radio', { name: 'Comfortable' }).focus();
      await p.keyboard.press('ArrowRight');
      assert.ok(await p.locator('#prefsDensity [data-value=compact]:focus[aria-checked=true]').count());
      assert.deepEqual(await p.evaluate(key => JSON.parse(localStorage.getItem(key)), key), { ...saved, compactMode: true });
    }
    await p.click('#prefsReset');
    assert.equal(await p.evaluate(key => 'motion' in JSON.parse(localStorage.getItem(key)), key), false);
    assert.equal(p.writes.length, 0);
  });

  test('System reduced motion covers the palette, dialog switches and floating artwork ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(1440);
    await p.goto('/#userprefs');
    await p.waitForSelector('#prefsStartPage');
    assert.equal(await p.evaluate(() => prefersReducedMotion()), true);
    await p.emulateMedia({ reducedMotion: 'no-preference' });
    await p.waitForFunction(() => !prefersReducedMotion());
    await p.keyboard.press('Control+k');
    await p.waitForSelector('#homePaletteInput');
    assert.equal(await p.locator('.home-palette-panel').evaluate(el => getComputedStyle(el).animationName), 'home-pop');
    await p.keyboard.press('Escape');
    await p.locator('#prefsStartPage').focus();
    await p.emulateMedia({ reducedMotion: 'reduce' });
    await p.waitForFunction(() => prefersReducedMotion());
    assert.equal(await p.evaluate(() => document.activeElement.id), 'prefsStartPage');
    await p.keyboard.press('Control+k');
    await p.waitForSelector('#homePaletteInput');
    for (const selector of ['#homePalette', '.home-palette-panel']) {
      assert.equal(await p.locator(selector).evaluate(el => getComputedStyle(el).animationName), 'none');
    }
    await p.keyboard.press('Escape');
    await p.goto('/#announcer');
    await p.locator('[data-config-edit]').first().click();
    for (const part of ['.modal-header', '.modal-footer']) {
      assert.equal(await p.locator('#modalOverlay ' + part).first().evaluate(el => getComputedStyle(el).transitionDuration), '0s');
    }
    const switches = p.locator('#modalOverlay .ac-toggle > input[type="checkbox"]');
    assert.ok(await switches.count() > 0);
    assert.deepEqual(await switches.evaluateAll(nodes => [...new Set(nodes.map(el =>
      [el.offsetWidth, el.offsetHeight].join('x')))]), ['38x22']);
    for (const pseudo of [null, '::before']) {
      assert.equal(await p.locator('#acAutoJoin').evaluate((el, part) => getComputedStyle(el, part).transitionDuration, pseudo), '0s');
    }
    await p.keyboard.press('Escape');
    await p.route('**/api/me', route => route.fulfill({ status: 401, json: {} }));
    await p.goto('about:blank');
    await p.goto('/');
    const symbol = p.locator('#bgSymbols span').first();
    await symbol.waitFor({ state: 'attached' });
    assert.equal(await symbol.evaluate(el => getComputedStyle(el).animationName), 'none');
    assert.equal(p.writes.length, 0);
  });
}
