const test = require('node:test');
const assert = require('node:assert/strict');
const { fixture, webkit } = require('./fixture.cjs');

// Silent PCM gives the real media element a seekable source without a live library.
function silence() {
  const wav = Buffer.alloc(44 + 8000 * 10, 128);
  wav.write('RIFF');
  wav.writeUInt32LE(wav.length - 8, 4);
  wav.write('WAVEfmt ', 8);
  wav.writeUInt32LE(16, 16);
  wav.writeUInt16LE(1, 20);
  wav.writeUInt16LE(1, 22);
  wav.writeUInt32LE(8000, 24);
  wav.writeUInt32LE(8000, 28);
  wav.writeUInt16LE(1, 32);
  wav.writeUInt16LE(8, 34);
  wav.write('data', 36);
  wav.writeUInt32LE(wav.length - 44, 40);
  return wav;
}

for (const engine of [undefined, webkit]) {
  const name = engine ? 'WebKit' : 'Chromium';
  test('Recordings restores playable media and controls after leaving the player ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(1440);
    const wav = silence();
    await p.route('**/api/media/playback?*', route => route.fulfill({ json: { quality: 'original' } }));
    await p.route('**/api/media/stream?*', route => {
      const range = route.request().headers().range?.match(/bytes=(\d+)-(\d*)/);
      const start = Number(range?.[1] || 0);
      const end = Math.min(Number(range?.[2] || wav.length - 1), wav.length - 1);
      return route.fulfill({ status: range ? 206 : 200, contentType: 'audio/wav',
        headers: { 'accept-ranges': 'bytes', ...(range && { 'content-range': 'bytes ' + start + '-' + end + '/' + wav.length }) },
        body: wav.subarray(start, end + 1) });
    });
    await p.goto('/#recordings');
    await p.locator('[data-media-id]').first().click();
    const player = p.locator('#mediaPlayer');
    const play = async () => {
      await p.waitForFunction(() => document.querySelector('#mediaPlayer')?.readyState >= 1);
      await p.click('[data-player-toggle]');
      await p.waitForFunction(() => document.querySelector('#mediaPlayer')?.currentTime > 0);
    };
    await play();
    const first = await player.elementHandle();
    const id = await player.evaluate(el => el.dataset.itemID);
    await p.click('#sidebar [data-view=commands]');
    assert.ok(await first.evaluate(v => v.paused && !v.hasAttribute('src')));
    await p.goBack();
    await p.waitForSelector('#mediaPlayer');
    assert.ok(id);
    assert.equal(await player.evaluate(el => el.dataset.itemID), id);
    await play();
    await p.click('#mediaBackToLibrary');
    await p.locator('[data-media-id]').first().waitFor();
    assert.equal(await player.count(), 0);
  });

  test('Fix Match discards a late search after clearing the field ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    await p.goto('/#recordings');
    await p.click('[data-layout=games]');
    await p.locator('[data-game-open]').first().click();
    await p.click('#mediaFixGameMatch');
    const input = p.locator('#fixMatchSearch');
    let release;
    const gate = new Promise(resolve => { release = resolve; });
    await p.route('**/api/media/game-search?*', async route => {
      await gate;
      await route.fulfill({ json: [{ name: 'Late result' }] });
    });
    const requested = p.waitForRequest('**/api/media/game-search?*');
    await input.fill('Late');
    const pending = await requested;
    const finished = pending.response();
    await input.clear();
    release();
    await finished;
    await p.waitForLoadState('networkidle');
    assert.equal(await p.locator('[data-fix-name="Late result"]').count(), 0);
    const first = p.locator('[data-fix-name]').first();
    await first.click();
    assert.equal(await first.getAttribute('aria-pressed'), 'true');
    assert.ok(await p.isEnabled('#fixMatchSave'));
    await p.keyboard.press('Escape');
    assert.equal(p.writes.length, 0);
  });
}
