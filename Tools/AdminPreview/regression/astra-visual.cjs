// Supplement visual.cjs with role-specific, tablet and inspector workflows.
// Copy this file alongside the same fixture.cjs on both revisions.
const { test } = require('node:test');
const { join } = require('node:path');
const { fixture } = require('./fixture.cjs');

test('Astra visual review', async t => {
  const { open } = await fixture(t);
  const standby = await fixture(t, { standby: true });
  for (const width of [1440,390,1580,1024,768,320]) for (const theme of ['light','dark']) {
    const page = await open(width, theme);
    const standard = width === 1440 || width === 390;
    if (width === 768) await page.setViewportSize({width,height:1024});
    if (width === 1024) await page.setViewportSize({width,height:768});
    page.setDefaultTimeout(15000);
    async function capture(name, p = page) {
      await p.evaluate(async () => {
        await document.fonts.ready;
        const visible = [...document.images].filter(image => {
          const rect = image.getBoundingClientRect();
          return rect.width && rect.bottom > 0 && rect.top < innerHeight;
        });
        await Promise.race([
          Promise.all(visible.map(image => image.decode().catch(() => {}))),
          new Promise(resolve => setTimeout(resolve, 3000))
        ]);
        await new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)));
      });
      await p.screenshot({path:join(process.env.CAPTURES, name + '-' + width + '-' + theme + '.png'), animations:'disabled'});
      console.log(width, theme, name);
    }
    if (standard) {
      const b = await standby.open(width,theme);
      await b.goto('/');
      await b.waitForSelector('#controlDescription:not(:empty)');
      await capture('standby',b);
      await b.route('**/live', r => r.fulfill({json:{isFailoverManagedNode:true,clusterMode:'Worker',primaryNodeName:'Studio'}}));
      await b.reload();
      await b.waitForSelector('#roleBadge:has-text("Worker")');
      await capture('worker',b);
      await b.close();
      await page.goto('/#integrations');
      await page.waitForSelector('#integrationsPanels .ub-row');
      await capture('integrations');
      if (width === 390) {
        await page.click('#mobileMenu');
        await capture('drawer');
        await page.keyboard.press('Escape');
      }
      await page.keyboard.press('Control+k');
      await page.waitForSelector('#homePaletteInput:focus');
      await capture('palette');
      await page.keyboard.press('Escape');
      await page.click('#configureHighlighter');
      await page.waitForSelector('#hlServer');
      await capture('highlighter');
      await page.keyboard.press('Escape');
      await page.goto('/#announcer');
      await page.click('#announcerDefaultVoice');
      await page.waitForSelector('#modalOverlay.active');
      await capture('voice');
      await page.keyboard.press('Escape');
      await page.goto('/#gametracker');
      for (const mode of ['games','defaults']) {
        await page.click('[data-gt-mode='+mode+']');
        await capture('tracker-'+mode);
      }
      await page.goto('/#recordings');
      await page.locator('[data-media-id]').first().click();
      await page.waitForSelector('#mediaPlayer');
      await page.waitForSelector('.media-playback-note');
      await capture('player-unavailable');
      await page.click('#mediaBackToLibrary');
      await page.route('**/api/media/playback?*', r => r.fulfill({json:{quality:'original'}}));
      await page.route('**/api/media/stream?*', r => r.fulfill({contentType:'video/mp4',path:join(__dirname,'stream.mp4')}));
      await page.locator('[data-media-id]').first().click();
      await page.waitForFunction(() => document.querySelector('#mediaPlayer')?.readyState >= 2);
      await page.locator('#mediaPlayer').evaluate(video => video.pause());
      await capture('player');
      await page.click('#mediaBackToLibrary');
      await page.click('[data-layout=games]');
      await page.waitForSelector('[data-layout=games].active');
      await capture('media-games');
      for (const [view, trigger] of [
        ['moderation','#moderationRules .ub-item-main'],
        ['events','[data-event-announce]'],
        ['userprefs','#prefsManagePasskeys'],
        ['expressions','#exprUpload'],
        ['automations','#automationsRules .ub-item-main']
      ]) {
        await page.goto('/#'+view);
        await page.locator(trigger).first().click();
        await page.waitForSelector('#modalOverlay.active');
        await capture(view+'-editor');
        if (view === 'automations') {
          await page.click('#automationEditorSimulate');
          await page.waitForSelector('#simRun');
          await capture('simulator');
        }
        await page.keyboard.press('Escape');
      }
      await page.goto('/#automations/all');
      await page.waitForSelector('#autoAllSearch');
      await capture('all');
    }
    await page.goto('/#sweep');
    await page.waitForSelector('[data-suggestion-review]');
    if (!standard) await capture('sweep');
    await page.click('[data-suggestion-review]');
    await page.waitForSelector('#seName');
    await capture('review');
    await page.keyboard.press('Escape');
    if (standard) for (const section of ['analysis','history']) {
      await page.click('[data-sweep-section='+section+']');
      await page.waitForSelector(section === 'analysis' ? '[data-observation]' : '[data-report-id]');
      await capture('sweep-'+section);
    }
    await page.goto('/#activity');
    await page.waitForSelector('.activity-row.is-failed');
    // The original feed had no drill-down. Capture that row in context.
    await page.locator('.activity-row.is-failed').first().scrollIntoViewIfNeeded();
    if (await page.locator('.activity-row.is-failed button').count()) await page.click('.activity-row.is-failed button');
    await capture('failure');
    await page.keyboard.press('Escape');
    await page.goto('/#automations');
    await page.waitForSelector('#automationHistory [data-run]');
    await page.locator('#automationHistory [data-run]').nth(1).click();
    await capture('run-details');
    if (standard) {
      await page.goto('/#expressions');
      await page.waitForSelector('.expr-row');
      for (const id of ['collections','submissions','discover','server']) {
        await page.click('[role=tab][data-subtab='+id+']');
        if (id !== 'server') await capture(id);
      }
      await page.click('[data-dest=soundboard]');
      await page.waitForSelector('#exprTracking:has-text("only")');
      await capture('soundboard');
      await page.goto('/components');
      await page.click('[data-theme-pick='+theme+']');
      const row = page.locator('#sampleRows .ub-item-main').first();
      await row.scrollIntoViewIfNeeded();
      await row.click();
      await capture('gallery-detail');
      await page.keyboard.press('Escape');
      await page.goto('/auth/discord/login?as=member');
      await page.click('[data-member-app=replay]');
      await page.waitForSelector('#memberPeriod');
      await capture('replay');
      await page.click('#memberBack');
      await page.click('[data-member-app=clips]');
      await page.waitForLoadState('networkidle');
      await page.click('[data-clip-layout=recent]');
      await page.waitForSelector('[data-clip-layout=recent].active');
      await capture('clips');
      await page.click('[data-clip-layout=games]');
      await page.waitForSelector('[data-clip-layout=games].active');
      await capture('clips-games');
      await page.click('#memberBack');
      await page.click('[data-member-app=expressions]');
      await page.waitForLoadState('networkidle');
      await capture('member-expressions');
      await page.click('[data-submit=emoji]');
      await page.waitForSelector('#modalOverlay.active');
      await capture('member-submit');
      await page.keyboard.press('Escape');
      await page.click('#memberLogout');
      await page.waitForSelector('#authScreen');
      await capture('signin');
      await page.goto('/auth/discord/login');
    }
    await page.close();
  }
});
