const test = require('node:test');
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const { fixture, webkit } = require('./fixture.cjs');

// A single synthetic, silent fragment. Regenerate with:
// ffmpeg -f lavfi -i color=c=0x254866:s=64x64:r=4:d=4 -an -c:v libx264 -profile:v baseline -level 3.0 -pix_fmt yuv420p -g 16 -movflags +frag_keyframe+empty_moov+default_base_moof stream.mp4
const clip = readFileSync(join(__dirname, 'stream.mp4'));
const split = clip.indexOf('moof') - 4;
assert.ok(split > 0);
const segment = '/api/media/hls-segment?id=local&seg=';
const master = '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=100000,CODECS="avc1.42c01e"\n';
const rendition = '#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-TARGETDURATION:4\n#EXT-X-MAP:URI="' +
  segment + 'init.mp4"\n#EXTINF:4,\n' + segment + 'chunk.m4s\n#EXT-X-ENDLIST\n';
function playlist(route, body) {
  return route.fulfill({ contentType: 'application/vnd.apple.mpegurl',
    headers: { 'X-SwiftBot-Duration': '60' }, body });
}
async function openStream(page, refuse = false, probe) {
  await page.route('**/api/media/playback?*', r => r.fulfill({ json: { quality: 'hls' } }));
  await page.route('**/api/media/hls?*', r => refuse ? r.fulfill({ status: 503 }) : playlist(r, master + segment + 'low.m3u8\n'));
  await page.route('**/api/media/stream?*', async r => { await probe; await r.fulfill({ contentType: 'video/mp4', body: clip }); });
  await page.route('**/api/media/hls-segment?*', r => {
    const name = new URL(r.request().url()).searchParams.get('seg');
    if (name.endsWith('-master.m3u8')) return playlist(r, master + segment + name.replace('master', 'low') + '\n');
    if (name.endsWith('low.m3u8')) return playlist(r, rendition);
    return r.fulfill({ contentType: 'video/mp4', body: name === 'init.mp4' ? clip.subarray(0, split) : clip.subarray(split) });
  });
  await page.goto('/#recordings');
  await page.locator('[data-media-id]').first().click();
}

for (const engine of [undefined, webkit]) {
  const name = engine ? 'WebKit' : 'Chromium';
  test('HLS seeks coalesce, wait for a busy encoder and honour pause ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open();
    // Exercise the bundled Hls.js path even on Macs with native HLS.
    await p.addInitScript(() => {
      const supports = HTMLMediaElement.prototype.canPlayType;
      HTMLMediaElement.prototype.canPlayType = function(type) {
        return type === 'application/vnd.apple.mpegurl' ? '' : supports.call(this, type);
      };
    });
    let release;
    const probe = new Promise(resolve => { release = resolve; });
    await openStream(p, false, probe);
    const ready = offset => p.waitForFunction(offset => {
      const v = document.querySelector('#mediaPlayer');
      return v?.readyState >= 2 && v._recordingOffset === offset && v._requestedPosition == null;
    }, offset);
    await ready(0);
    // A delayed metadata probe of the short original must not replace the full timeline.
    release();
    await p.waitForLoadState('networkidle');
    assert.equal(await p.getAttribute('[data-player-seek]', 'max'), '60');
    let probes = 0;
    const seekRequests = [];
    p.on('request', request => {
      const seg = new URL(request.url()).searchParams.get('seg');
      if (request.resourceType() === 'fetch' && seg?.endsWith('-master.m3u8')) seekRequests.push(seg);
    });
    await p.route('**/api/media/hls-segment?*seg=seek-20-low.m3u8*', r => {
      if (r.request().resourceType() !== 'fetch') return r.fallback();
      return ++probes === 1 ? r.fulfill({ status: 503 }) : r.fallback();
    });
    const busy = p.waitForResponse(r => r.status() === 503 && r.url().includes('seek-20-low'));
    await p.locator('[data-player-forward]').dblclick();
    await busy;
    await ready(20);
    assert.ok(probes >= 2);
    assert.deepEqual(seekRequests, ['seek-20-master.m3u8']);
    assert.equal(await p.getAttribute('[data-player-toggle]', 'aria-label'), 'Play');
    await p.click('[data-player-toggle]');
    await p.waitForFunction(() => document.querySelector('#mediaPlayer').currentTime > 0);
    await p.click('[data-player-toggle]');
    await p.route('**/api/media/hls-segment?*seg=seek-30-master*', r => r.fulfill({ status: 403 }), { times: 1 });
    await p.click('[data-player-forward]');
    await p.click('.media-playback-note button');
    await ready(30);
    assert.deepEqual(seekRequests.slice(1), ['seek-30-master.m3u8', 'seek-30-master.m3u8']);
    await p.click('#mediaBackToLibrary');
    assert.equal(await p.evaluate(() => activeMediaHls), null);
  });

  test('A refused HLS master falls back to a playable original ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open();
    await openStream(p, true);
    await p.waitForSelector('.media-playback-note:has-text("Playing the original")');
    await p.waitForFunction(() => document.querySelector('#mediaPlayer')?.readyState >= 2);
    await p.click('[data-player-toggle]');
    await p.waitForFunction(() => document.querySelector('#mediaPlayer').currentTime > 0);
    assert.match(await p.getAttribute('#mediaPlayer', 'src'), /quality=original/);
  });
}
