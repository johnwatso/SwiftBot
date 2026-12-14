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
    ['wikibridge','#wikiEnabled'], ['settings','#setAutoStart'], ['userprefs','#prefsStartPage'],
    ['patchy','#patchyMonitoring','[data-patchy-edit]'], ['announcer','#announcerView .ub-item-main',true],
    ['sweep','#sweepView .ub-item-main',true], ['automations','#automationsRulesPanel .ub-item-main',true],
    ['events','[data-event-announce]',true], ['welcome','#welcomeView .ub-item-main',true],
    ['expressions','[data-menu-toggle]',true]
  ]) {
    await p.goto('about:blank');
    await p.goto('/#' + view);
    await p.locator(ready).first().waitFor();
    await p.addScriptTag({ path: require.resolve('axe-core/axe.min.js') });
    const check = async selector => {
      const issues = await p.evaluate(async selector => {
        const result = await axe.run(document.querySelector(selector), { runOnly: { type: 'rule', values: ['button-name','select-name','label','aria-input-field-name','link-name','aria-toggle-field-name','aria-valid-attr-value'] } });
        return result.violations.flatMap(v => v.nodes.map(n => [v.id,n.target]));
      }, selector);
      if (issues.length) failures.push([view,selector,issues]);
    };
    await check('#appShell');
    if (edit) {
      await p.locator(edit === true ? ready : edit).first().click();
      const scope = view === 'expressions' ? '.action-popover:popover-open' : '#modalOverlay.active';
      await p.waitForSelector(scope);
      await check(scope);
    }
  }
  assert.deepEqual(failures, []);
});
