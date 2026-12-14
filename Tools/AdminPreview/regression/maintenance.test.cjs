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
}
