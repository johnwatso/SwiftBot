const test = require('node:test');
const assert = require('node:assert/strict');
const { fixture, webkit } = require('./fixture.cjs');

for (const engine of [undefined, webkit]) {
  const name = engine ? 'WebKit' : 'Chromium';
  test('Retired bookmarks fall back to Overview with live activity and diagnostics ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    for (const route of ['diagnostics', 'section']) {
      await p.goto('about:blank');
      await p.goto('/#' + route);
      await p.waitForSelector('#sidebar [data-view=overview][aria-current=page]', { state: 'attached' });
      assert.equal(new URL(p.url()).hash, '');
      assert.deepEqual(await p.locator('.content > .view:visible').evaluateAll(nodes => nodes.map(n => n.id)), ['overviewView']);
      await p.waitForSelector('#opsActivity > *');
      await p.locator('#opsDiagnostics summary').click();
      await p.waitForSelector('#opsDiagnostics[open] .ops-diag-label:has-text("Hide details")');
    }
    await p.goto('/#swiftmesh');
    await p.locator('#swiftmeshView .ub-group-head').first().waitFor();
    assert.equal(p.writes.length, 0);
  });
}
