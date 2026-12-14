const test = require('node:test');
const assert = require('node:assert/strict');
const { fixture, webkit } = require('./fixture.cjs');

for (const engine of [undefined, webkit]) {
  const browser = engine ? 'WebKit' : 'Chromium';

  test('Dashboard skips hidden artwork and logout restores the sign-in background ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(1440);
    await p.goto('/#commands');
    await p.waitForSelector('#cmdMaster');
    const artwork = p.locator('#bgStream, #bgSymbols > *');
    assert.equal(await artwork.count(), 0);
    await p.setViewportSize({ width: 390, height: 844 });
    await p.waitForSelector('#mobileLogout:visible');
    assert.equal(await artwork.count(), 0);
    await p.click('#mobileLogout');
    await p.waitForSelector('#authScreen:not(.hidden) #bgSymbols svg');
    const count = await artwork.count();
    assert.ok(count > 0);
    await p.setViewportSize({ width: 1440, height: 940 });
    await p.waitForSelector('#authBotName:visible');
    assert.equal(await artwork.count(), count);
    assert.equal(p.writes.length, 1);
    assert.equal(new URL(p.writes[0].url()).pathname, '/auth/logout');
  });
}
