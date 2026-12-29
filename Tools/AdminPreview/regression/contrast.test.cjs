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

// axe files text over tints and gradients as "incomplete", so measure the
// rendered background behind accent text directly.
test('H8 accent text is readable with every accent in light and dark', async t => {
  const sharp = require('sharp');
  const lum = rgb => rgb.map(c => { c /= 255; return c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4; }).reduce((s, c, i) => s + c * [0.2126, 0.7152, 0.0722][i], 0);
  const ratio = (a, b) => { const [x, y] = [lum(a), lum(b)].sort((m, n) => n - m); return (x + 0.05) / (y + 0.05); };
  const accents = ['#2563eb', '#8b5cf6', '#ec4899', '#f97316', '#16a34a', '#0d9488', '#4b5563'];
  const { open } = await fixture(t);
  for (const theme of ['light', 'dark']) {
    const p = await open(1440, theme);
    for (const [view, selector] of [['overview', '.ops-review'], ['activity', '.filter-chip[aria-pressed="true"]'], ['expressions', '.tab-strip-btn[aria-selected="true"]']]) {
      await p.goto('about:blank');
      await p.goto('/#' + view);
      const el = p.locator(selector).first();
      await el.waitFor();
      await p.waitForTimeout(300);
      for (const accent of accents) {
        await p.evaluate(a => document.documentElement.style.setProperty('--accent', a), accent);
        // Resolve any colour syntax (oklch, color-mix) to sRGB through a canvas.
        const fg = await el.evaluate(e => {
          const ctx = Object.assign(document.createElement('canvas'), { width: 1, height: 1 }).getContext('2d');
          ctx.fillStyle = getComputedStyle(e).color;
          ctx.fillRect(0, 0, 1, 1);
          return [...ctx.getImageData(0, 0, 1, 1).data.slice(0, 3)];
        });
        await el.evaluate(e => { e.style.setProperty('color', 'transparent', 'important'); e.querySelectorAll('*').forEach(c => c.style.setProperty('visibility', 'hidden', 'important')); });
        const { data, info } = await sharp(await el.screenshot()).raw().toBuffer({ resolveWithObject: true });
        await el.evaluate(e => { e.style.removeProperty('color'); e.querySelectorAll('*').forEach(c => c.style.removeProperty('visibility')); });
        const sum = [0, 0, 0];
        for (let i = 0; i < data.length; i += info.channels) for (let c = 0; c < 3; c++) sum[c] += data[i + c];
        const bg = sum.map(v => v / (data.length / info.channels));
        const r = ratio(fg, bg);
        assert.ok(r >= 4.5, `${theme} ${view} ${selector} with ${accent}: ${r.toFixed(2)}:1`);
      }
    }
  }
});

// A failed command reads red in Activity; other errors and successful commands don't.
test('Failed commands read red in Activity in light and dark', async t => {
  const { open } = await fixture(t);
  for (const theme of ['light', 'dark']) {
    const p = await open(1440, theme);
    await p.goto('/#activity');
    await p.locator('.activity-row').first().waitFor();
    const rows = await p.evaluate(() => {
      const failed = getComputedStyle(document.body).getPropertyValue('--status-failed').trim();
      const ctx = Object.assign(document.createElement('canvas'), { width: 1, height: 1 }).getContext('2d');
      const rgb = c => { ctx.fillStyle = c; return ctx.fillStyle; };
      return [...document.querySelectorAll('.activity-row')].map(r => ({
        failed: r.classList.contains('is-failed'),
        error: r.classList.contains('is-error'),
        red: rgb(getComputedStyle(r.querySelector('.ub-item-title')).color) === rgb(failed)
      }));
    });
    assert.ok(rows.some(r => r.failed), `${theme}: fixture has a failed command`);
    assert.ok(rows.some(r => r.error && !r.failed), `${theme}: fixture has an error that is not a command`);
    for (const r of rows) assert.equal(r.red, r.failed, `${theme} ${JSON.stringify(r)}`);
    await p.close();
  }
});

test('M7 bright fills and adaptive status ink in Settings, Expressions, Overview and Patchy', async t => {
  const { open } = await fixture(t);
  const sharp = require('sharp');
  for (const [width, theme] of [[1440, 'light'], [390, 'dark'], [390, 'light'], [1440, 'dark']]) {
    const p = await open(width, theme);
    await p.goto('/#settings');
    const badge = p.locator('#settingsPanels .op-status-badge[data-op-status=healthy]').filter({ hasText: /^Ready$/ });
    await badge.waitFor();
    await p.waitForLoadState('networkidle');
    async function checkInk(indicator, backgroundX = 4, backgroundY) {
      const fg = await indicator.evaluate(el => getComputedStyle(el).color.match(/\d+/g).map(Number));
      const png = await indicator.screenshot({ animations: 'disabled' });
      const { data, info } = await sharp(png).removeAlpha().raw().toBuffer({ resolveWithObject: true });
      const offset = ((backgroundY ?? Math.floor(info.height / 2)) * info.width + backgroundX) * 3;
      const bg = Array.from(data.subarray(offset, offset + 3));
      const contrast = [fg, bg].map(rgb => rgb.map(n => n / 255).map(c => c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4)
        .reduce((sum, c, i) => sum + c * [0.2126, 0.7152, 0.0722][i], 0.05)).sort((a, b) => b - a);
      assert.ok(contrast[0] / contrast[1] >= 4.5, JSON.stringify({ width, theme, fg, bg }));
    }
    await checkInk(badge);
    const track = p.locator('#settingsPanels .switch input:checked + .switch-track').first();
    assert.deepEqual(await track.evaluate(el => [el.offsetWidth, el.offsetHeight, getComputedStyle(el).backgroundColor]),
      [42, 25, 'rgb(48, 209, 88)']);
    await p.goto('/#expressions');
    await p.waitForSelector('.expr-row');
    assert.equal(await p.locator('.expr-bar-fill.is-static').first().evaluate(el => getComputedStyle(el).backgroundColor), 'rgb(48, 209, 88)');
    const patchy = new URL('/api/patchy', p.url()).href;
    await p.goto('about:blank');
    await p.route(patchy, async route => {
      if (route.request().method() !== 'GET') return route.fallback();
      const response = await route.fetch();
      const json = await response.json();
      const target = json.targets.find(row => row.source === 'NVIDIA');
      json.targets.push({ ...target, id: 'fixture-duplicate' });
      await route.fulfill({ response, json });
    });
    await p.goto('/#patchy');
    const duplicate = p.locator('#patchyView .badge.is-danger').filter({ hasText: 'Duplicate' });
    await duplicate.first().waitFor();
    assert.equal(await duplicate.count(), 2);
    await checkInk(duplicate.first());
    if (width === 1440) {
      const headings = await p.locator('#sidebar .nav-heading').evaluateAll(els => els.map(el => parseFloat(getComputedStyle(el).fontSize)));
      assert.ok(headings.length && headings.every(size => size >= 11));
      // The top of the primary gradient is brightest. Sample clear of the border and icon.
      const action = p.locator('#patchyAddTarget');
      const accents = await p.evaluate(() => Object.values(PREF_ACCENTS).map(a => a.color));
      for (const accent of accents) {
        await p.evaluate(a => document.documentElement.style.setProperty('--accent', a), accent);
        await p.mouse.move(0, 0);
        await checkInk(action, 14, 2);
        await action.hover();
        await checkInk(action, 14, 2);
      }
      await p.evaluate(() => applyUserPrefs());
    }
    await p.goto('/#overview');
    const health = p.locator('#opsOverall[data-state=critical]');
    await health.waitFor();
    // Sample the glass in the gap between the 8px pulse and the text.
    await checkInk(health, 12);
    await p.close();
  }
});
