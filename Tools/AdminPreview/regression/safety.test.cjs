const test = require('node:test');
const assert = require('node:assert/strict');
const { fixture } = require('./fixture.cjs');
const actions = p => p.writes.filter(r => r.url().endsWith('/expressions/action')).map(r => r.postDataJSON());

test('C1 reviewed IDs, hidden selection, cancel, failure and scope changes', async t => {
  const { open } = await fixture(t);
  for (const [width, kind] of [[1440, 'emoji'], [390, 'sound']]) {
    const p = await open(width);
    await p.goto('/#expressions');
    await p.click('#exprSelectAll');
    await p.click('#exprCardVault');
    assert.equal(await p.locator('[data-bulk]').count(), 0);
    await p.click('#exprSelectAll');
    await p.click('[data-dest=soundboard]');
    assert.equal(await p.locator('[data-bulk]').count(), 0);
    if (kind === 'emoji') await p.click('[data-dest=emojis]');
    await p.click('#exprSelectAll');
    await p.click('[data-subtab=vault]');
    assert.equal(await p.locator('[data-bulk]').count(), 0);
    await p.click('#exprSelectAll');
    if (kind === 'emoji') {
      await p.fill('#exprSearch', 'crown');
      assert.match(await p.innerText('.expr-bulk-label'), /3 selected · 2 hidden/);
      await p.click('#exprVisibleOnly');
    }
    const ids = await p.locator('.expr-row-check:checked').evaluateAll(els => els.map(e => e.value));
    assert.equal(ids.length, kind === 'emoji' ? 1 : 2);
    const del = '[data-bulk=deleteVault]';
    await p.click(del);
    assert.match(await p.innerText('#modalBody'), /Preview server.*selected.*Live copies/s);
    assert.equal(await p.innerText(':focus'), 'Cancel');
    await p.keyboard.press('Escape');
    assert.equal(await p.locator(del + ':focus').count(), 1);
    await p.click(del);
    assert.deepEqual(actions(p), []);
    p.writeStatus = 503;
    await p.click('#confirmDestructive');
    await p.waitForSelector('#confirmHint:not(:empty)');
    assert.equal(actions(p).length, 1);
    assert.deepEqual(actions(p)[0].itemIDs.sort(), ids.sort());
    assert.equal(actions(p)[0].kind, kind);
    await p.keyboard.press('Escape');
    assert.equal(await p.locator('.expr-row-check:checked').count(), ids.length);
    p.writeStatus = 0;
    await p.click(del);
    await p.click('#confirmDestructive');
    await p.waitForSelector(del, { state: 'detached' });
    assert.deepEqual(actions(p), [actions(p)[0], actions(p)[0]]);
    await p.click('#exprSelectAll');
    await p.selectOption('#exprGuildSelect', { index: 1 });
    await p.waitForSelector('.expr-row');
    assert.equal(await p.locator('[data-bulk]').count(), 0);
  }
});

test('H9 explicit collection membership and removal, archived and hidden members', async t => {
  const { open } = await fixture(t);
  const p = await open();
  await p.goto('/#expressions');
  await p.click('#exprSelectAll');
  await p.click('[data-bulk=addToCollection]');
  assert.ok(await p.isDisabled('#exprSaveCols'));
  await p.check('#modalBody [value=col-memes]');
  assert.deepEqual(actions(p), []);
  await p.click('#exprSaveCols');
  await p.waitForSelector('[data-bulk]', { state: 'detached' });
  assert.deepEqual(actions(p)[0].collectionIDs, ['col-memes']);
  await p.click('[data-subtab=collections]');
  await p.click('[data-open-col=col-finals]');
  await p.click('#exprToggleBotManaged');
  assert.equal(await p.locator('.expr-row').count(), 2);
  await p.getByText('View archived', { exact: false }).click();
  assert.equal(await p.locator('.expr-row').count(), 1);
  await p.click('[data-subtab=collections]');
  await p.click('[data-del-col=col-finals]');
  assert.match(await p.innerText('#modalBody'), /THE FINALS.*assets stay/s);
  await p.keyboard.press('Enter');
  await p.click('[data-del-col=col-finals]');
  assert.equal(actions(p).length, 1);
  await p.click('#confirmDestructive');
  await p.waitForSelector('#modalOverlay.active', { state: 'hidden' });
  assert.deepEqual(actions(p).map(x => x.action), ['bulkAction', 'deleteCollection']);
  assert.equal(actions(p)[1].id, 'col-finals');
});
