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

  test('Library failure preserves clips and Retry repeats only the selected read ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    const paths = [];
    await p.route('**/api/media/export-status', r => r.fulfill({ json: { installed: false } }));
    p.on('request', r => paths.push(new URL(r.url()).pathname));
    await p.goto('/#recordings');
    const clip = p.locator('[data-media-id]').first();
    const id = await clip.getAttribute('data-media-id');
    const reads = [];
    await p.route('**/api/media?*', r => {
      reads.push(new URL(r.request().url()).searchParams.get('dateRange'));
      return reads.length === 1 ? r.fulfill({ status: 503, json: {} }) : r.fallback();
    });
    await p.selectOption('#mediaDateFilter', '7d');
    await p.waitForSelector('#mediaControlsReadNotice[role=alert]');
    assert.equal(await clip.getAttribute('data-media-id'), id);
    assert.equal(await p.evaluate(() => mediaFilterState.dateRange), 'all');
    await p.click('#mediaControlsReadNotice button');
    await p.waitForFunction(() => mediaFilterState.dateRange === '7d');
    assert.equal(await p.locator('#mediaControlsReadNotice').count(), 0);
    assert.deepEqual(reads, ['7d', '7d']);
    await p.waitForSelector('.media-footer:has-text("Exports need ffmpeg")');
    assert.deepEqual(paths.filter(path => path.startsWith('/api/media/export')), ['/api/media/export-status']);
    assert.equal(p.writes.length, 0);
  });

  test('Recording comments preserve permissions, draft and retry identity ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open();
    const writes = [];
    let reads = 0;
    await p.route('**/api/media/comments?*', r => {
      const req = r.request();
      if (req.method() === 'GET') return ++reads === 1
        ? r.fulfill({ status: 401, json: { error: 'reauth_required' } })
        : r.fulfill({ json: { canComment: true, comments: [] } });
      writes.push(req.postDataJSON());
      return writes.length === 1 ? r.fulfill({ status: 403, json: {} })
        : r.fulfill({ json: { ...writes[1], authorName: 'Fixture' } });
    });
    await p.goto('/#recordings');
    await p.locator('[data-media-id]').first().click();
    await p.waitForSelector('.recording-comments-status:has-text("Sign in again")');
    await p.click('[data-comments-refresh]');
    const input = p.locator('.recording-comments textarea');
    await input.fill('Try once');
    const post = p.locator('.recording-comments form button');
    await post.click();
    await p.waitForSelector('.recording-comments-status:has-text("permission")');
    assert.equal(await input.inputValue(), 'Try once');
    assert.equal(writes.length, 1);
    await post.click();
    await p.waitForSelector('.recording-comment:has-text("Try once")');
    assert.equal(writes.length, 2);
    assert.ok(writes[0].id);
    assert.deepEqual(writes[0], writes[1]);
    assert.equal(await input.inputValue(), '');
  });

  test('Overview defers media and the palette shares the first library read ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open();
    const media = [];
    p.on('request', r => {
      const path = new URL(r.url()).pathname;
      if (path.startsWith('/api/media')) media.push(path);
    });
    await p.goto('/#overview', { waitUntil: 'networkidle' });
    assert.deepEqual(media, []);
    let release;
    const held = new Promise(resolve => { release = resolve; });
    await p.route('**/api/media?*', async r => { await held; await r.fallback(); });
    const started = p.waitForRequest('**/api/media?*');
    await p.keyboard.press('Control+k');
    await started;
    await p.fill('#homePaletteInput', 'rec');
    await p.keyboard.press('Enter');
    await p.waitForSelector('#mediaPanels [role=status]');
    release();
    await p.locator('[data-media-id]').first().waitFor();
    assert.equal(media.filter(path => path === '/api/media').length, 1);
    assert.equal(await p.isVisible('#homePalette'), false);
    await p.keyboard.press('Control+k');
    await p.fill('#homePaletteInput', 'recordings');
    assert.match(await p.innerText('#homePaletteList .home-palette-hint'), /^11 clips$/);
    assert.equal(p.writes.length, 0);
  });

  test('A late clip count respects the palette query and keyboard selection ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    await p.goto('/#commands');
    await p.waitForSelector('#cmdMaster');
    let release;
    const held = new Promise(resolve => { release = resolve; });
    await p.route('**/api/media?*', async r => { await held; await r.fallback(); });
    const started = p.waitForRequest('**/api/media?*');
    await p.keyboard.press('Control+k');
    await started;
    await p.fill('#homePaletteInput', 're');
    await p.keyboard.press('ArrowDown');
    const active = p.locator('#homePaletteList [aria-selected=true] .home-palette-label');
    const label = await active.innerText();
    release();
    await p.waitForSelector('#homePaletteList .home-palette-hint:has-text("11 clips")');
    assert.equal(await active.innerText(), label);
    assert.equal(await p.inputValue('#homePaletteInput'), 're');
    assert.ok(await p.isVisible('#homePaletteInput:focus'));
    assert.equal(p.writes.length, 0);
  });

  test('A delayed filter cannot overwrite a more recent selection ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open();
    await p.goto('/#recordings');
    await p.waitForSelector('#mediaDateFilter');
    let release;
    const gate = new Promise(resolve => { release = resolve; });
    await p.route('**/api/media?*', async route => {
      if (new URL(route.request().url()).searchParams.get('dateRange') !== '7d') return route.fallback();
      await gate;
      await route.fulfill({ status: 503, json: {} });
    });
    const pending = p.waitForRequest('**/api/media?*');
    await p.selectOption('#mediaDateFilter', '7d');
    await pending;
    const first = await p.evaluateHandle(() => mediaLibraryRequest.signal);
    await p.selectOption('#mediaDateFilter', '30d');
    await p.waitForFunction(() => mediaFilterState.dateRange === '30d');
    release();
    await p.waitForLoadState('networkidle');
    assert.ok(await first.evaluate(signal => signal.aborted));
    assert.equal(await p.inputValue('#mediaDateFilter'), '30d');
    assert.equal(await p.locator('#mediaControlsReadNotice').count(), 0);
    assert.equal(p.writes.length, 0);
  });
}
