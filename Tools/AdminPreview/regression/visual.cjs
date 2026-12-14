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
    settings: '#settingsPanels .ub-row', userprefs: '#userPrefsPanels .ub-row'
  };
  for (const width of [1440, 390]) for (const theme of ['light','dark']) {
    const page = await open(width, theme);
    async function capture(name) {
      await page.evaluate(async () => { await document.fonts.ready; await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))); });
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
    await page.close();
  }
});
