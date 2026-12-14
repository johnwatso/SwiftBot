const test = require('node:test');
const assert = require('node:assert/strict');
const { fixture, webkit } = require('./fixture.cjs');

for (const engine of [undefined, webkit]) {
  const browser = engine ? 'WebKit' : 'Chromium';
  test('H2 Events → All → Rules renders the loaded rules ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.goto('/#events');
    await p.click('#hub-all');
    await p.waitForSelector('#autoAllSearch');
    await p.click('#hub-rules');
    await p.waitForSelector('#automationsRules .ub-item-main');
    assert.equal(await p.locator('#automationsRules .ub-item-main').count(), 2);
  });

  test('H6 All failure stays in its panel and recovers ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open();
    const endpoint = '**/api/automations?category=moderation';
    await p.route(endpoint, r => r.fulfill({ status: 503, json: { error: 'Fixture' } }));
    await p.goto('/#automations');
    await p.waitForSelector('#automationsRules .ub-item-main');
    await p.click('#hub-all');
    const failure = p.getByText(/Could not load all automations/);
    await failure.waitFor();
    await p.click('#hub-rules');
    assert.equal(await failure.isVisible(), false);
    await p.click('#hub-all');
    await failure.waitFor();
    await p.unroute(endpoint);
    await failure.getByRole('button', { name: 'Retry' }).click();
    await p.waitForSelector('#autoAllSearch');
    assert.equal(await failure.count(), 0);
  });

  test('H1 open menu follows viewport changes ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open();
    await p.goto('/#expressions');
    const trigger = p.locator('[data-menu-toggle]').first();
    await trigger.click();
    for (const width of [390, 1440]) {
      await p.setViewportSize({ width, height: 844 });
      await p.waitForFunction(() => {
        const menu = document.querySelector('.action-popover:popover-open');
        const box = menu?.getBoundingClientRect();
        return box && box.left >= 0 && box.right <= innerWidth && box.top >= 0 &&
          box.bottom <= innerHeight && menu.contains(document.activeElement);
      });
    }
    await p.keyboard.press('Escape');
    assert.equal(await trigger.getAttribute('aria-expanded'), 'false');
    assert.ok(await trigger.evaluate(el => el === document.activeElement));
  });
}
