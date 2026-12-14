// Run once per revision with the same Node, OS and Playwright versions.
const { test } = require('node:test');
const { fixture } = require('./fixture.cjs');
const path = require('node:path');
const fs = require('node:fs');
const out = process.env.CAPTURES || fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'swiftbot-'));
console.log('Writing preview captures to', out);
test('visual review', async t => {
  const { open } = await fixture(t);
  const views = {
    commands: '#commandsView .ub-item, #commandsView .ub-list, #commandsView .ub-group-head',
    expressions: '.expr-row', welcome: '#welcomeView .ub-item', events: '#eventsView .ub-item', moderation: '#moderationView .ub-item',
    automations: '#automationsView .ub-item', activity: '#activityView .ub-group-head',
    patchy: '#patchyView .ub-item', swiftmesh: '#swiftmeshView .ub-group-head',
    recordings: '#recordingsView .section-mini-title', components: '#specimens',
    overview: '.weekly-metric, .weekly-steady', analytics: '#analyticsBody .an-chart-card',
    settings: '#settingsPanels .ub-row', userprefs: '#userPrefsPanels .ub-row',
    sweep: '#sweepView .ub-item', wikibridge: '#wikibridgeView .ub-item', gametracker: '#gametrackerView .ub-item',
    announcer: '#announcerView .ub-item', rewind: '#rewindView .ub-group-head'
  };
  // Feature editors open from the first row of their page.
  const editors = {
    patchy: '#patchyView .ub-item-main', sweep: '#sweepView .ub-item-main', wikibridge: '#wikibridgeView .ub-item-main',
    gametracker: '#gametrackerView .ub-item-main', announcer: '#announcerView .ub-item-main', welcome: '#welcomeView .ub-item-main'
  };
  for (const width of [1440, 390]) for (const theme of ['light','dark']) {
    const page = await open(width, theme);
    async function capture(name) {
      await page.evaluate(async () => {
        await document.fonts.ready;
        // Images on screen decode at different speeds; wait (at most 3s) so captures compare like with like.
        const visible = [...document.images].filter(img => { const r = img.getBoundingClientRect(); return r.width && r.bottom > 0 && r.top < innerHeight; });
        await Promise.race([Promise.all(visible.map(img => img.decode().catch(() => {}))), new Promise(resolve => setTimeout(resolve, 3000))]);
        await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
      });
      await page.screenshot({ path: path.join(out, name + '-' + width + '-' + theme + '.png'), animations: 'disabled', timeout: 15000 });
    }
    for (const [view, ready] of Object.entries(views)) {
      await page.goto('about:blank');
      await page.goto(view === 'components' ? '/components' : '/#' + (['events','welcome','moderation'].includes(view) ? 'automations' : view));
      if (view === 'components') await page.click('[data-theme-pick=' + theme + ']');
      if (['events','welcome','moderation'].includes(view)) await page.click('[data-auto-tab=' + view + ']');
      console.log(width, theme, view);
      await page.locator(ready).first().waitFor();
      await capture(view);
      if (editors[view]) {
        await page.locator(editors[view]).first().click();
        await page.locator('#modalOverlay .modal-body, #modalOverlay [role=dialog]').first().waitFor();
        await capture(view + '-editor');
        await page.keyboard.press('Escape');
      }
      if (view === 'automations') {
        await page.locator('#automationsRules .ub-item-main').first().click();
        await page.click('#automationEditorValidate');
        await page.waitForSelector('#automationValidationFeedback .inline-result');
        await capture('validate');
        await page.keyboard.press('Escape');
      }
      if (view === 'expressions') {
        await page.locator('[data-menu-toggle]').first().click();
        await page.waitForSelector('.action-popover:popover-open');
        await capture('disclosure');
        await page.keyboard.press('Escape');
        await page.click('[data-subtab=vault]');
        if (await page.isVisible('#exprSelectAll')) await page.click('#exprSelectAll');
        await page.fill('#exprSearch', 'crown');
        await capture('vault');
      }
    }
    // A signed-in server member sees the member home, not the admin shell.
    await page.goto('/auth/discord/login?as=member');
    await page.locator('#memberContent button').first().waitFor();
    await capture('member');
    await page.goto('/auth/discord/login');
    await page.close();
  }
});
