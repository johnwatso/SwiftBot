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
    automations: '#automationsRules .ub-item-main', activity: '#activityView .ub-group-head',
    patchy: '#patchyView .ub-item', swiftmesh: '#swiftmeshView .ub-group-head',
    recordings: '#recordingsView [data-media-id]', components: '#specimens',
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
    // Allow for cold editors and host contention during the full capture run.
    page.setDefaultTimeout(15000);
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
    // Exercise the transitions themselves. Use the same ready signals on the
    // base revision, where Rules may have no rows and the menu may be offscreen.
    await page.goto('about:blank');
    await page.goto('/#events');
    await page.click('#hub-all');
    await page.waitForSelector('#autoAllSearch');
    await page.click('#hub-rules');
    await page.waitForSelector('#automationsRulesPanel');
    await page.waitForLoadState('networkidle');
    await capture('rules-return');

    await page.goto('about:blank');
    const moderation = '**/api/automations?category=moderation';
    await page.route(moderation, r => r.fulfill({ status: 503, json: { error: 'Fixture' } }));
    await page.goto('/#automations');
    await page.waitForSelector('#automationsRules .ub-item-main');
    await page.click('#hub-all');
    await page.getByText(/Could not load all automations/).waitFor();
    await page.click('#hub-rules');
    await page.waitForSelector('#automationsRules .ub-item-main');
    await capture('rules-recovery');
    await page.unroute(moderation);

    await page.goto('about:blank');
    const viewport = page.viewportSize();
    await page.setViewportSize(width === 390 ? { width: 1440, height: 940 } : { width: 390, height: 844 });
    await page.goto('/#expressions');
    await page.locator('[data-menu-toggle]').first().click();
    await page.waitForSelector('.action-popover:popover-open');
    await page.setViewportSize(viewport);
    await capture('menu-resize');

    // Compare a filtered list, editor switches and the session-expiry destination.
    await page.goto('about:blank');
    await page.goto('/#commands', { waitUntil: 'networkidle' });
    await page.fill('#commandsSearch', 'music');
    await capture('commands-search');
    await page.locator('.music-watch-link:visible').first().click();
    await page.waitForSelector('#musicPreview > :not(.placeholder)');
    await capture('music-watch');
    await page.keyboard.press('Escape');
    await page.goto('/#automations');
    await page.waitForSelector('#automationsRules .ub-item-main');
    await page.evaluate(() => offerAnnouncerFollowUps({
      trigger: { kind: 'userJoinedVoice' }, steps: [{ kind: 'sendMessage' }]
    }, 'rules'));
    await page.waitForSelector('#followUpSweep');
    await capture('follow-up');
    await page.keyboard.press('Escape');
    await page.route('**/api/check/expired', r => r.fulfill({ status: 401, json: { error: 'unauthorized' } }), { times: 1 });
    await page.evaluate(() => SwiftBotAPI.getJSON('/api/check/expired').catch(() => {}));
    await page.waitForSelector('#authNotice:has-text("Your session ended")');
    await capture('expired');

    await page.goto('about:blank');
    await page.goto('/#recordings');
    await page.locator('[data-media-id]').first().waitFor();
    await page.route('**/api/media?*', r => r.fulfill({ status: 503, json: {} }), { times: 1 });
    await page.selectOption('#mediaDateFilter', '7d');
    await page.waitForSelector('#mediaControlsReadNotice[role=alert]');
    await capture('library-error');

    // Enable Check Now on the local fixture. All mutations stay intercepted.
    await page.goto('about:blank');
    await page.route('**/api/gametracker', async r => {
      if (r.request().method() !== 'GET') return r.fallback();
      const data = await (await r.fetch()).json();
      await r.fulfill({ json: { ...data, isPollingRuntime: true } });
    }, { times: 1 });
    await page.goto('/#gametracker');
    page.writeStatus = 503;
    await page.click('#gametrackerCheckNow:enabled');
    await page.waitForSelector('#message.error');
    await page.locator('.gt-player-enabled').first().press('Space');
    await page.waitForSelector('#saveStatusPill.is-visible[data-state=error]');
    await page.evaluate(() => document.activeElement.blur());
    await capture('game-refusal');
    page.writeStatus = 0;

    // A signed-in server member sees the member home, not the admin shell.
    await page.goto('/auth/discord/login?as=member');
    await page.locator('#memberContent button').first().waitFor();
    await capture('member');
    await page.goto('/auth/discord/login');
    await page.close();
  }
});
