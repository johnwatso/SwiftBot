const test = require('node:test');
const assert = require('node:assert/strict');
const { fixture } = require('./fixture.cjs');

test('H4 M11 reflow at 320 CSS pixels and sidebar width', async t => {
  const { open } = await fixture(t);
  const p = await open(320);
  const errors = [];
  for (const view of 'overview analytics patchy wikibridge rewind recordings expressions commands activity gametracker sweep settings userprefs automations events welcome moderation announcer swiftmesh'.split(' ')) {
    await p.goto('about:blank');
    await p.goto('/#' + view);
    await p.waitForSelector('#' + (view === 'userprefs' ? 'userPrefs' : view) + 'View:visible');
    await p.waitForLoadState('networkidle');
    for (const width of [320,390,1024]) {
      await p.setViewportSize({ width, height: 844 });
      const problem = await p.locator('.content').evaluate(e => {
        if (e.scrollWidth <= e.clientWidth + 1 && document.documentElement.scrollWidth <= innerWidth) return null;
        return [e.scrollWidth - e.clientWidth, [...e.querySelectorAll('*')].filter(x => x.getBoundingClientRect().right > innerWidth + 1 && x.clientWidth).slice(0,7).map(x => x.id || x.className.toString())];
      });
      if (problem) errors.push([view,width,problem]);
    }
  }
  assert.equal(JSON.stringify(errors), '[]');
});

test('M5 hub header keeps one height and first-region offset across all five tabs', async t => {
  const { open } = await fixture(t);
  const p = await open(390);
  await p.goto('/#automations');
  for (const width of [390, 1024, 1440]) {
    await p.setViewportSize({ width, height: 900 });
    const rows = [];
    for (const tab of ['all', 'rules', 'moderation', 'welcome', 'events']) {
      await p.click('[data-auto-tab=' + tab + ']');
      const panel = '#' + await p.getAttribute('#hub-' + tab, 'aria-controls');
      await p.locator(panel + ' .ub-status').first().waitFor();
      rows.push(await p.evaluate(panel => {
        const header = document.querySelector('#automationsView .auto-sticky-header').getBoundingClientRect();
        const summary = document.querySelector(panel + ' .ub-status').getBoundingClientRect();
        return [Math.round(header.height), Math.round(summary.top - header.bottom)];
      }, panel));
    }
    assert.equal(new Set(rows.map(String)).size, 1, width + ' ' + JSON.stringify(rows));
  }
});
