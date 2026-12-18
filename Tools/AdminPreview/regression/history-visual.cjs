// CAPTURES=/tmp/... node --test history-visual.cjs on both revisions, then compare.cjs.
const { test } = require('node:test');
const { fixture, webkit } = require('./fixture.cjs');
const { join } = require('node:path');
const assert = require('node:assert/strict');

test('Execution history review', async t => {
  const { open } = await fixture(t, { engine: webkit });
  for (const [width,height] of [[834,1194],[1194,834],[390,844],[1440,940]]) {
    for (const theme of ['light','dark']) {
      const p = await open(width,theme);
      await p.setViewportSize({width,height});
      const capture = async name => {
        assert.equal(await p.evaluate(() => document.querySelector('.content').scrollWidth > document.querySelector('.content').clientWidth), false);
        await p.screenshot({path:join(process.env.CAPTURES, name + '-' + width + '-' + theme + '.png'), animations:'disabled'});
      };
      await p.goto('/#automations');
      const row = p.locator('#automationHistory summary, #automationHistory [data-run]').nth(1);
      await row.waitFor();
      await capture('rules');
      await row.click();
      await row.evaluate(el => el.scrollIntoView({block:'start'}));
      await capture('inspector');
      await p.goto('/#sweep');
      await p.click('[data-sweep-section=history]');
      await p.waitForSelector('[data-report-id]:visible');
      await capture('sweep-history');
      await p.close();
    }
  }
});
