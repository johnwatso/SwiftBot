const test = require('node:test');
const assert = require('node:assert/strict');
const { fixture } = require('./fixture.cjs');

// Overview's clock and polling timers belong to Overview: they stop when another view opens and
// are not duplicated when Overview is chosen again.
test('Overview timers follow the Overview lifecycle', async t => {
  const { open } = await fixture(t);
  const p = await open(1440);
  await p.goto('/#overview');
  await p.locator('#overviewFreshness').waitFor();
  const count = () => p.evaluate(() => SwiftBotLifecycle.activeTimerCount('overview'));
  await p.waitForFunction(() => SwiftBotLifecycle.getActiveView() === 'overview');
  assert.equal(await count(), 3);
  await p.evaluate(() => selectView('overview'));
  assert.equal(await count(), 3);
  await p.evaluate(() => selectView('activity'));
  assert.equal(await count(), 0);
  await p.evaluate(() => selectView('overview'));
  assert.equal(await count(), 3);
  // The freshness line is current the moment Overview shows, without waiting a tick.
  assert.match(await p.innerText('#overviewFreshness'), /Updated|Reconnecting|Offline/);
});
