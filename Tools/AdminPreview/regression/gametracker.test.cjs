const test = require('node:test');
const assert = require('node:assert/strict');
const { fixture, webkit } = require('./fixture.cjs');

for (const engine of [undefined, webkit]) {
  const name = engine ? 'WebKit' : 'Chromium';
  test('Game Tracker post style retains its draft and retries a refused save once ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    await p.goto('/#gametracker');
    await p.click('[data-gt-mode=defaults]');
    await p.click('#gtStyleOpen');
    await p.click('[data-seg=layout] [data-value=compact]');
    if (await p.isVisible('#gtStyleBody details:not([open]) summary')) await p.click('#gtStyleBody details summary');
    const input = p.locator('#gtStyleBody [data-text]').first();
    const key = await input.getAttribute('data-text');
    await input.fill('Retained draft');
    const update = '**/api/gametracker/update';
    await p.route(update, r => r.fulfill({ status: 503, json: { message: 'Style refused' } }), { times: 1 });
    await p.click('#gtStyleSave');
    await p.waitForSelector('#gtStyleSave:enabled');
    assert.equal(await input.inputValue(), 'Retained draft');
    assert.ok(await p.getByText('Style refused', { exact: false }).first().isVisible());
    const accepted = p.waitForRequest(update);
    await p.click('#gtStyleSave');
    const payload = (await accepted).postDataJSON();
    assert.equal(payload.action, 'updateStyle');
    assert.equal(payload.style.layout, 'compact');
    assert.equal(payload.style[key], 'Retained draft');
    await p.waitForSelector('#modalOverlay.active', { state: 'detached' });
    assert.equal(p.writes.filter(r => r.url().endsWith('/api/gametracker/update')).length, 1);
  });

  test('Game Tracker key removal permits cancel and recovery after refusal ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(1440);
    await p.goto('/#gametracker');
    await p.click('[data-gt-mode=games]');
    const remove = p.locator('[data-conn-remove]').first();
    await remove.click();
    await p.keyboard.press('Escape');
    assert.equal(p.writes.length, 0);
    p.writeStatus = 503;
    await remove.click();
    await p.click('#gtKeyRemove');
    await p.waitForSelector('#gtKeyRemove:enabled');
    assert.ok((await p.textContent('#gtKeyHint')).length > 0);
    assert.equal(p.writes.length, 1);
    assert.equal(p.writes[0].postDataJSON().remove, true);
    await p.keyboard.press('Escape');
    assert.ok(await remove.isVisible());
  });
}
