const test = require('node:test');
const assert = require('node:assert/strict');
const { fixture, webkit } = require('./fixture.cjs');

for (const engine of [undefined, webkit]) test('H1 H4 H7 H8 disclosure bounds, rows and outcomes ' + (engine ? 'WebKit' : 'Chrome'), async t => {
  const { open } = await fixture(t, { engine });
  for (const theme of ['light','dark']) {
    const p = await open(1440, theme);
    await p.goto('/#expressions');
    const buttons = p.locator('[data-menu-toggle]');
    await buttons.first().waitFor();
    for (const width of engine ? [1440,390] : [1440,1081,1080,1024,881,880,821,820,390,320]) {
      await p.setViewportSize({ width, height: 800 });
      await p.waitForFunction(w => innerWidth === w, width);
      await p.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
      for (const button of [buttons.first(), buttons.last()]) {
        await button.click();
        await p.waitForFunction(() => {
          const el = document.querySelector(".action-popover:popover-open");
          return el && Math.abs(el.getBoundingClientRect().left - parseFloat(el.style.left)) < 1;
        });
        const menu = p.locator('.action-popover:popover-open');
        const box = await menu.boundingBox();
        assert.ok(box && box.x >= 0 && box.x + box.width <= width && box.y >= 0 && box.y + box.height <= 801, JSON.stringify({width,box}));
        assert.equal(await menu.evaluate(el => getComputedStyle(el).backgroundColor), theme === 'dark' ? 'rgb(29, 30, 35)' : 'rgb(252, 252, 253)');
        await p.keyboard.press('Escape');
        assert.ok(await button.evaluate(el => el === document.activeElement));
      }
      assert.ok(await p.locator('.content').first().evaluate(e => { e.scrollLeft = e.scrollWidth; const offset = e.scrollLeft; e.scrollLeft = 0; return offset <= 1; }), String(width));
    }
    await p.goto('/#automations');
    for (const tab of ['events','welcome']) {
      await p.click('[data-auto-tab=' + tab + ']');
      await p.waitForSelector('.auto-inline-action:visible');
      assert.ok(await p.locator('.ub-item:has(.auto-inline-action):visible').evaluateAll(rows => rows.every(row => {
        const a = row.querySelector('.badge').getBoundingClientRect();
        const b = row.querySelector('.auto-inline-action').getBoundingClientRect();
        return a.right <= b.left || a.bottom <= b.top;
      })));
    }
    for (const view of ['patchy','wikibridge']) {
      await p.goto('/#' + view);
      await p.waitForSelector('.ub-item-status-text:visible');
    }
    await p.close();
  }
});
