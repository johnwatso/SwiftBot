const test = require('node:test');
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const { fixture } = require('./fixture.cjs');

test('Repeated navigation, dialog, playback and local session cleanup', async t => {
  const { open } = await fixture(t);
  const p = await open();
  const cdp = await p.context().newCDPSession(p);
  await cdp.send('DOM.enable');
  const clip = readFileSync(join(__dirname, 'stream.mp4'));
  await p.route('**/api/auth/options', r => r.fulfill({ json: { localEnabled: true } }));
  await p.route('**/api/media/playback?*', r => r.fulfill({ json: { quality: 'original' } }));
  await p.route('**/api/media/stream?*', r => r.fulfill({ contentType: 'video/mp4', body: clip }));
  const go = view => p.click('#sidebar [data-view=' + view + ']');
  async function measure() {
    await cdp.send('HeapProfiler.collectGarbage');
    const { nodes, jsEventListeners, documents } = await cdp.send('Memory.getDOMCounters');
    const { usedSize } = await cdp.send('Runtime.getHeapUsage');
    return { nodes, jsEventListeners, documents, usedSize };
  }
  // Do not keep ElementHandles to draft fields alive across iterations.
  await p.goto('/#commands');
  await p.locator('#cmdMaster').waitFor();
  const cycles = Number(process.env.SESSION_CYCLES || 4);
  for (let i = 1; i <= cycles; i++) {
    await go('overview');
    await p.locator('.weekly-metric, .weekly-steady').first().waitFor();
    await go('announcer');
    await p.locator('[data-config-edit]').first().click();
    await p.locator('#acName').waitFor();
    await p.keyboard.press('Escape');
    await go('recordings');
    await p.locator('[data-media-id]').first().click();
    await (await p.waitForFunction(() => document.querySelector('#mediaPlayer')?.readyState >= 2)).dispose();
    await p.click('[data-player-toggle]');
    await (await p.waitForFunction(() => document.querySelector('#mediaPlayer').currentTime > 0)).dispose();
    await go('commands');
    await p.click('#sidebarLogout');
    await p.locator('#localAuthUsername').waitFor();
    const state = await p.evaluate(() => ({
      timers: ['overview', 'announcer', 'recordings', 'commands'].map(v => SwiftBotLifecycle.activeTimerCount(v)),
      playing: !!activeMediaHls || [...document.querySelectorAll('video')].some(v => !v.paused),
      media: !!mediaLibraryData || !!mediaAccessToken,
      open: document.querySelectorAll('.modal-overlay.active').length
    }));
    assert.deepEqual(state, { timers: [0, 0, 0, 0], playing: false, media: false, open: 0 });
    await p.fill('#localAuthUsername', 'preview');
    await p.fill('#localAuthPassword', 'fixture');
    await p.click('#localAuthSubmit');
    await p.locator('#cmdMaster').waitFor();
    if (i === 1 || i % 4 === 0 || i === cycles) {
      await p.waitForLoadState('networkidle');
      t.diagnostic(JSON.stringify({ cycle: i, ...await measure() }));
    }
  }
  // A second collection releases detached media pending asynchronous browser cleanup.
  const settled = await measure();
  const { detachedNodes } = await cdp.send('DOM.getDetachedDomNodes');
  const retained = detachedNodes.filter(({ treeNode }) => treeNode.attributes?.includes('announcerEditorBody'));
  t.diagnostic(JSON.stringify({ settled, detachedEditors: retained.length }));
  assert.equal(retained.length, 0, 'Closed Announcer drafts remain reachable');
  assert.equal(p.writes.filter(r => new URL(r.url()).pathname === '/auth/logout').length, cycles);
  assert.equal(p.writes.filter(r => new URL(r.url()).pathname === '/auth/local/login').length, cycles);
});
