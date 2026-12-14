const test = require('node:test');
const assert = require('node:assert/strict');
const { fixture } = require('./fixture.cjs');

test('M6 gallery mirrors shipping controls, keyboard states, nested dialogs and geometry', async t => {
  const { open } = await fixture(t);
  for (const width of [1440,390]) {
    const p = await open(width);
    await p.goto('/components');
    await p.addScriptTag({ path: require.resolve('axe-core/axe.min.js') });
    for (const theme of ['light','dark','']) {
      await p.click('[data-theme-pick="' + theme + '"]');
      assert.equal(await p.evaluate(() => document.documentElement.dataset.theme || ''), theme);
      const title = p.locator('.section-sticky h1');
      assert.equal(await title.evaluate(el => getComputedStyle(el).fontSize), width > 880 ? '21px' : '19px');
      for (const btn of await p.locator('#sampleRows .icon-btn').all()) {
        await btn.click();
        const rect = await p.locator('.action-popover:popover-open').boundingBox();
        assert.ok(rect.x >= 0 && rect.x + rect.width <= width);
        await p.keyboard.press('Escape');
      }
    }
    const violations = await p.evaluate(async () => (await axe.run(document, { runOnly: { type: 'rule', values: ['aria-required-children','aria-allowed-attr','aria-valid-attr-value','select-name','label','button-name'] } })).violations.map(v => [v.id,v.nodes.map(n => n.target)]));
    assert.deepEqual(violations, []);
    await p.click('#openEditor');
    await p.fill('#sampleName', 'Unchanged');
    await p.click('#sampleDelete');
    await p.waitForSelector('#confirmCancel:focus');
    await p.keyboard.press('Escape');
    assert.equal(await p.inputValue('#sampleName'), 'Unchanged');
    await p.keyboard.press('Escape');
    await p.waitForSelector('#openEditor:focus');
    // Shared switch rows take their name and description from the visible text.
    assert.equal(await p.locator('#sampleSwitchOn').evaluate(el => el.labels.length + ':' + el.getAttribute('aria-labelledby')), '1:sampleSwitchOn-label');
    assert.ok(await p.getByRole('checkbox', { name: 'Commands' }).isChecked());
    // A refused standalone confirmation stays open with its error, Cancel focused first.
    await p.click('#openStandalone');
    assert.equal(await p.innerText(':focus'), 'Cancel');
    await p.click('#confirmDestructive');
    await p.waitForSelector('#confirmHint:has-text("nothing was deleted")');
    assert.ok(await p.isEnabled('#confirmDestructive'));
    await p.keyboard.press('Escape');
    await p.waitForSelector('#modalOverlay.active', { state: 'hidden' });
    await p.close();
  }
});

test('L1 Standby is read only in both appearances', async t => {
  const { open } = await fixture(t, { standby: true });
  for (const [width, theme] of [[390,'dark'],[1440,'light']]) {
    const p = await open(width, theme);
    await p.goto('/');
    await p.getByText(/Standby/i).first().waitFor({ state: 'attached' });
    assert.equal(await p.locator('#appShell, #sidebar, form').count(), 0);
    assert.equal(p.writes.length, 0);
    assert.ok(await p.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
  }
});
