const test = require('node:test');
const assert = require('node:assert/strict');
const { fixture } = require('./fixture.cjs');

test('H4 M11 reflow at 320 CSS pixels and sidebar width', async t => {
  const { open } = await fixture(t);
  const p = await open(320);
  const errors = [];
  for (const view of 'overview analytics patchy wikibridge rewind recordings expressions commands activity gametracker sweep integrations settings userprefs automations events welcome moderation announcer swiftmesh'.split(' ')) {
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

test('M1 M10 one search width and 24px targets in every view', async t => {
  const { open } = await fixture(t);
  for (const width of [1440, 390]) {
    const p = await open(width);
    await p.goto('/');
    await p.locator('#sidebar .nav-link[data-view]').first().waitFor({ state: 'attached' });
    const views = await p.evaluate(() => [...document.querySelectorAll('#sidebar .nav-link[data-view]')].map(l => l.dataset.view).concat('userprefs', 'moderation', 'welcome', 'events'));
    const searchWidths = new Set();
    for (const view of views) {
      await p.goto('/#' + view);
      await p.waitForFunction(v => document.querySelector('.view:not(.hidden)')?.id && !document.querySelector('.view:not(.hidden) .placeholder[role=status]'), view).catch(() => {});
      await p.waitForTimeout(250);
      const result = await p.evaluate(() => {
        const visible = e => e.offsetParent && !e.closest('#sidebar, .hidden, [inert], dialog:not([open])');
        const small = [];
        for (const e of document.querySelectorAll('button, a[href], input:not([type=hidden]), select, [role=tab], [role=button], summary, label.switch')) {
          if (!visible(e) || (e.matches('input[type=checkbox]') && e.closest('label.switch'))) continue;
          if (e.matches('a') && getComputedStyle(e).display === 'inline') continue; // inline prose links are excepted
          const b = e.getBoundingClientRect();
          if (b.width && (b.width < 23.5 || b.height < 23.5)) small.push(`${e.id || e.className} ${Math.round(b.width)}x${Math.round(b.height)}`);
        }
        // List filters only: a query composer with its own submit (Rewind's
        // phrase explorer) is not a filter and spans its card.
        const searches = [...document.querySelectorAll('.search-field')].filter(e => visible(e) && !e.closest('form')).map(e => Math.round(e.getBoundingClientRect().width));
        return { small, searches };
      });
      assert.deepEqual(result.small, [], `${view} at ${width}px`);
      result.searches.forEach(w => searchWidths.add(w));
    }
    assert.equal(searchWidths.size, 1, `search widths at ${width}px: ${[...searchWidths]}`);
  }
});

test('M5 one section rhythm: 16px after summary or filters, 20px between sections', async t => {
  const { open } = await fixture(t);
  for (const width of [1440, 390]) {
    const p = await open(width);
    for (const view of ['swiftmesh', 'wikibridge', 'sweep', 'gametracker', 'commands', 'activity', 'automations', 'moderation', 'welcome', 'events']) {
      await p.goto('/#' + view);
      await p.locator('.view:not(.hidden) .ub-group-head:visible').first().waitFor();
      await p.waitForTimeout(150);
      const gaps = await p.evaluate(() => {
        const view = document.querySelector('.view:not(.hidden)');
        const shown = e => e && e.offsetParent && e.getBoundingClientRect().height;
        const before = el => {
          for (let up = el; up && up !== view; up = up.parentElement) {
            let prev = up.previousElementSibling;
            while (prev && !shown(prev)) prev = prev.previousElementSibling;
            if (prev) return prev;
          }
          return null;
        };
        return [...view.querySelectorAll('.ub-group-head')].filter(shown).map(head => {
          const prev = before(head.closest('section, .ub-group') || head);
          if (!prev) return null;
          const lead = prev.matches('.ub-status, .page-filters, .page-filters-stack');
          return { lead, gap: Math.round(head.getBoundingClientRect().top - prev.getBoundingClientRect().bottom) };
        }).filter(Boolean);
      });
      assert.ok(gaps.length, view);
      for (const { lead, gap } of gaps) assert.equal(gap, lead ? 16 : 20, `${view} at ${width}px: ${JSON.stringify(gaps)}`);
    }
  }
});

test('M11 reduced motion: no running animations, no count-up, Replay waits for the reader', async t => {
  const { open } = await fixture(t);
  const p = await open(1440);
  // An installed clock lets runFor drive Replay's timer (setFixedTime alone doesn't).
  await p.clock.install({ time: Date.parse('2026-12-14T07:30:00Z') });
  await p.goto('/');
  await p.locator('#sidebar .nav-link[data-view]').first().waitFor({ state: 'attached' });
  const views = await p.evaluate(() => [...document.querySelectorAll('#sidebar .nav-link[data-view]')].map(l => l.dataset.view).concat('userprefs', 'moderation', 'welcome', 'events'));
  for (const view of views) {
    await p.goto('/#' + view);
    await p.waitForTimeout(300);
    assert.deepEqual(await p.evaluate(() => document.getAnimations().filter(a => a.playState === 'running' && a.effect.getTiming().duration > 1).map(a => a.animationName || a.transitionProperty)), [], view);
  }
  await p.goto('/#overview');
  assert.equal(await p.locator('[data-cv-animated="1"]').count(), 0, 'count-up ran under reduced motion');

  await p.goto('/#rewind');
  // Open by keyboard: a pointer resting over the overlay pauses it by design.
  await p.locator('#rwPlay').focus();
  await p.keyboard.press('Enter');
  const story = p.locator('.rs-overlay[role=dialog][aria-modal=true]');
  await story.waitFor();
  const first = await p.innerText('.rs-content');
  await p.clock.runFor(15000);
  assert.equal(await p.innerText('.rs-content'), first, 'Replay advanced on a timer');
  await p.keyboard.press('Enter');
  assert.notEqual(await p.innerText('.rs-content'), first);
  assert.ok(await p.evaluate(() => document.activeElement?.classList.contains('rs-next')), 'focus kept on Next');
  for (let i = 0; i < 6; i++) await p.keyboard.press('Tab');
  assert.ok(await p.evaluate(() => document.querySelector('.rs-overlay').contains(document.activeElement)), 'Tab escaped Replay');
  await p.keyboard.press('Escape');
  await story.waitFor({ state: 'detached' });
  assert.equal(await p.evaluate(() => document.activeElement?.id), 'rwPlay');
});
