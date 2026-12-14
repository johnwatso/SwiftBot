const test = require('node:test');
const assert = require('node:assert/strict');
const { fixture } = require('./fixture.cjs');

// H8: text contrast for the samples the audit measured, in both appearances.
// Translucent glass can leave axe "incomplete"; those are reported, not failed,
// and still need a manual check over the real wallpaper.
test('H8 contrast for mesh roles, status pills and menus in light and dark', async t => {
  const { open } = await fixture(t);
  const failures = [];
  for (const theme of ['light', 'dark']) {
    const p = await open(1440, theme);
    const scan = async (name, selector) => {
      await p.addScriptTag({ path: require.resolve('axe-core/axe.min.js') });
      const result = await p.evaluate(async selector => {
        const r = await axe.run(selector, { runOnly: { type: 'rule', values: ['color-contrast'] } });
        return r.violations.flatMap(v => v.nodes.map(n => [n.target.join(' '), n.any[0]?.data?.contrastRatio]));
      }, selector);
      if (result.length) failures.push([theme, name, result]);
    };
    await p.goto('/#swiftmesh');
    await p.locator('.mesh-node').first().waitFor();
    await scan('swiftmesh map', '.mesh-map-layout');
    await p.goto('about:blank');
    await p.goto('/#patchy');
    await p.locator('[data-patchy-edit]').first().click();
    await p.waitForSelector('#modalOverlay.active');
    await scan('patchy editor', '#modalOverlay .modal');
    await p.goto('about:blank');
    await p.goto('/#expressions');
    await p.locator('[data-menu-toggle]').first().click();
    await p.waitForSelector('.action-popover:popover-open');
    await scan('expressions menu', '.action-popover:popover-open');
    await p.close();
  }
  assert.deepEqual(failures, []);
});
