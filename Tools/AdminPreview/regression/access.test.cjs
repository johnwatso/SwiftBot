const test = require('node:test');
const assert = require('node:assert/strict');
const { fixture, webkit } = require('./fixture.cjs');

for (const engine of [undefined, webkit]) test('H2 H3 deep links, history, drawer, palette, typing ' + (engine ? 'WebKit' : 'Chrome'), async t => {
  const { open } = await fixture(t, { engine });
  const p = await open(390, 'dark');
  async function hub(tab) {
    await p.waitForSelector('#hub-' + tab + '[aria-selected=true]');
    // The view shell becomes visible after the route settles; wait for the
    // owning panel rather than sampling mid-transition.
    await p.locator('#' + await p.getAttribute('#hub-' + tab, 'aria-controls')).waitFor({ state: 'visible' });
    assert.equal(await p.locator('#sidebar [data-view=automations].active').count(), 1);
    assert.equal(await p.locator('.auto-tab-panel:visible').count(), 1);
    if (tab !== 'all' && tab !== 'rules') assert.match(await p.title(), new RegExp(tab, 'i'));
  }
  await p.goto('/#moderation');
  await hub('moderation');
  await p.click('#hub-events');
  await hub('events');
  await p.reload();
  await hub('events');
  await p.goBack();
  await hub('moderation');
  await p.goForward();
  await hub('events');
  assert.ok(await p.locator('#sidebar').evaluate(el => el.inert));
  await p.click('#mobileMenu');
  for (const key of ['Tab','Shift+Tab','Shift+Tab']) {
    await p.keyboard.press(key);
    assert.ok(await p.locator('#sidebar :focus').count());
  }
  await p.keyboard.press('Escape');
  assert.ok(await p.locator('#mobileMenu:focus').count());
  await p.keyboard.press('Control+k');
  await p.keyboard.press('Shift+Tab');
  assert.ok(await p.locator('#homePaletteInput:focus').count());
  await p.keyboard.press('Escape');
  assert.ok(await p.locator('#mobileMenu:focus').count());
  await p.keyboard.press('Control+k');
  await p.fill('#homePaletteInput','welcome flow');
  await p.keyboard.press('Enter');
  await hub('welcome');
  assert.ok(await p.locator('h1:focus').count());
  await p.click('#hub-all');
  await hub('all');
  for (const id of ['autoAllSearch','exprSearch']) {
    if (id === 'exprSearch') {
      await p.click('#mobileMenu');
      await p.click('#sidebar [data-view=expressions]');
    }
    const input = await p.waitForSelector('#' + id);
    await input.focus();
    await p.keyboard.type('prty', { delay: 85 });
    await input.evaluate(el => el.setSelectionRange(1,1));
    await p.keyboard.type('a');
    assert.deepEqual(await input.evaluate(el => [el === document.activeElement,el.selectionStart,el.value]), [true,2,'party']);
    if (id === 'exprSearch') await p.waitForSelector('.expr-row:has-text("party_parrot")');
    else await p.waitForSelector('#automationsAllPanel h2:has-text(" of ")');
  }
  await p.setViewportSize({ width: 881, height: 900 });
  await p.waitForFunction(() => !document.querySelector('#sidebar').inert);
});

test('H5 accessible names in landing views and open editors', async t => {
  const { open } = await fixture(t);
  const p = await open();
  const failures = [];
  for (const [view, ready, edit] of [
    ['commands','#cmdMaster'], ['gametracker','#gtDaily'], ['rewind','#rwDropMonthly'],
    ['integrations','#configureHighlighter',true],
    ['wikibridge','#wikiEnabled'], ['settings','#setAutoStart'], ['userprefs','#prefsStartPage'],
    ['patchy','#patchyMonitoring','[data-patchy-edit]'], ['announcer','#announcerView .ub-item-main',true],
    ['sweep','#sweepView .ub-item-main',true], ['automations','#automationsRulesPanel .ub-item-main',true],
    ['events','[data-event-announce]',true], ['welcome','#welcomeView .ub-item-main',true],
    ['expressions','[data-menu-toggle]',true]
  ]) {
    await p.goto('about:blank');
    await p.goto('/#' + view);
    if (view === 'gametracker') await p.click('[data-gt-mode=defaults]');
    await p.locator(ready).first().waitFor();
    await p.addScriptTag({ path: require.resolve('axe-core/axe.min.js') });
    const check = async selector => {
      const issues = await p.evaluate(async selector => {
        const result = await axe.run(document.querySelector(selector), { runOnly: { type: 'rule', values: ['button-name','select-name','label','aria-input-field-name','link-name','aria-toggle-field-name','aria-valid-attr-value','label-content-name-mismatch'] } });
        return result.violations.flatMap(v => v.nodes.map(n => [v.id,n.target]));
      }, selector);
      if (issues.length) failures.push([view,selector,issues]);
    };
    await check('#appShell');
    if (view === 'gametracker') {
      for (const mode of ['players', 'games']) {
        await p.click('[data-gt-mode=' + mode + ']');
        if (mode === 'games') await p.click('#gtClubTools summary');
        await check('#appShell');
      }
    }
    if (edit) {
      await p.locator(edit === true ? ready : edit).first().click();
      const scope = view === 'expressions' ? '.action-popover:popover-open' : '#modalOverlay.active';
      await p.waitForSelector(scope);
      await check(scope);
    }
  }
  assert.deepEqual(failures, []);
});

test('M8 Expressions tabs stay mounted and keep focus', async t => {
  const { open } = await fixture(t);
  const p = await open();
  await p.goto('/#expressions');
  const vault = p.locator('#expr-vault');
  await vault.waitFor();
  await p.evaluate(() => { window.__vaultTab = document.getElementById('expr-vault'); });
  await vault.focus();
  await p.keyboard.press('Enter');
  await p.waitForSelector('#expr-vault[aria-selected=true]');
  assert.ok(await p.evaluate(() => document.getElementById('expr-vault') === window.__vaultTab), 'tab node was replaced');
  assert.equal(await p.evaluate(() => document.activeElement?.id), 'expr-vault');
  await p.keyboard.press('ArrowRight');
  assert.equal(await p.evaluate(() => document.activeElement?.id), 'expr-collections');
  await p.evaluate(() => { window.__kindTab = document.getElementById('expr-soundboard'); });
  await p.click('#expr-soundboard');
  await p.waitForSelector('#expr-soundboard[aria-selected=true]');
  assert.ok(await p.evaluate(() => document.getElementById('expr-soundboard') === window.__kindTab));
  assert.equal(await p.getAttribute('#expr-server', 'aria-selected'), 'true');
});

test('M9 visible labels are part of every accessible name', async t => {
  const { open } = await fixture(t);
  for (const width of [1440, 390]) {
    const p = await open(width);
    await p.goto('/');
    await p.locator('#sidebar .nav-link[data-view]').first().waitFor({ state: 'attached' });
    const views = await p.evaluate(() => [...document.querySelectorAll('#sidebar .nav-link[data-view]')].map(l => l.dataset.view).concat('userprefs', 'moderation', 'welcome', 'events'));
    for (const view of views) {
      await p.goto('/#' + view);
      await p.waitForTimeout(300);
      await p.addScriptTag({ path: require.resolve('axe-core/axe.min.js') });
      const flagged = await p.evaluate(async () => (await axe.run(document, { runOnly: ['label-content-name-mismatch'] })).violations.flatMap(v => v.nodes.map(n => n.html.slice(0, 120))));
      assert.deepEqual(flagged, [], `${view} at ${width}px`);
    }
    // The launcher's label is visually hidden on phones but still names it.
    await p.goto('/#overview');
    assert.equal(await p.getByRole('button', { name: 'Jump to a section', exact: true }).count(), 1, `launcher name at ${width}px`);
  }
});

test('L2 L3 one Lucide glyph per destination and no text-glyph controls', async t => {
  const { open } = await fixture(t);
  const p = await open(1440);
  await p.goto('/');
  await p.locator('#sidebar .nav-link[data-view] svg.lucide').first().waitFor({ state: 'attached' });
  const nav = await p.evaluate(() => [...document.querySelectorAll('#sidebar .nav-link[data-view]')].map(l => [l.dataset.view, [...(l.querySelector('svg.lucide')?.classList || [])].find(c => c.startsWith('lucide-'))]));
  for (const [view, glyph] of nav) {
    assert.ok(glyph, `${view} sidebar icon`);
    await p.goto('/#' + view);
    // Overview's title is visually replaced by its greeting but stays in the DOM.
    const title = p.locator('.view:not(.hidden) h1.section-mini-title').first();
    await title.waitFor({ state: 'attached' });
    assert.ok(await title.locator('svg.' + glyph).count(), `${view} title uses ${glyph}`);
  }
  await p.goto('/#overview');
  await p.waitForTimeout(300);
  const glyphControls = await p.evaluate(() => [...document.querySelectorAll('button, a[href]')].filter(e => /^[☰↑↓×✕⋯]$|[→↗]\s*$/.test(e.textContent.trim())).map(e => e.outerHTML.slice(0, 80)));
  assert.deepEqual(glyphControls, []);
  assert.equal(await p.evaluate(() => !!document.querySelector('script[src*="tabler"], [data-tabler]')), false);
});
