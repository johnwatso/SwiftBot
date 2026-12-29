const test = require('node:test');
const assert = require('node:assert/strict');
const { fixture, webkit } = require('./fixture.cjs');

// Augment only GETs on this fixture's own origin. Writes still go to its interceptor.
async function overrideRead(p, path, change) {
  await p.route(new URL(path, p.url()).href, async route => {
    if (route.request().method() !== 'GET') return route.fallback();
    const response = await route.fetch();
    const json = await response.json();
    change(json);
    await route.fulfill({ response, json });
  });
}

for (const engine of [undefined, webkit]) {
  const browser = engine ? 'WebKit' : 'Chromium';
  test('Bot Profile previews the draft privately and saves personality independently ' + browser, async t => {
    const { open } = await fixture(t, {engine});
    const p = await open(390, 'light');
    await p.goto('/components');
    const profile = {tone:'custom',customTone:'Dry Kiwi wit',dynamicStatusEnabled:true};
    let saved = false;
    await overrideRead(p, '/api/config', data => { if (saved) data.botProfile = profile; });
    await p.goto('/#botprofile');
    await p.locator('#profilePersonality').press('Enter');
    assert.equal(await p.isVisible('#profileCustom'), false);
    assert.equal(await p.isChecked('#profileDynamic'), false);
    await p.selectOption('#profileTone', 'custom');
    assert.ok(await p.isDisabled('#profileSave'));
    await p.locator('#profileCustom').pressSequentially(profile.customTone);
    await p.click('label:has(#profileDynamic)');
    await p.selectOption('#profileScene','voice');
    const previews = [];
    await p.route('**/api/bot/status/preview', r => {
      previews.push(r.request().postDataJSON());
      return r.fulfill({json:{lines:previews.length === 1 ? ['<b>{voice} on air</b>'] : []}});
    });
    await p.click('#profileTry');
    await p.waitForSelector('#profileSample div');
    assert.deepEqual(previews, [{botProfile:profile,scene:'voice'}]);
    assert.match(await p.innerText('#profileSample'), /<b>4 on air/);
    assert.equal(await p.locator('#profileSample b').count(), 0);
    await p.click('#profileTry');
    await p.waitForFunction(() => document.querySelector('#profileSample').textContent.includes('4 people in voice'));
    assert.equal(p.writes.length, 0);
    await p.setViewportSize({width:320,height:720});
    assert.ok(await p.locator('#modalBody').evaluate(el => el.scrollWidth <= el.clientWidth));
    p.writeStatus = 503;
    await p.click('#profileSave');
    await p.waitForSelector('#editorError');
    assert.equal(await p.inputValue('#profileCustom'), profile.customTone);
    assert.deepEqual(p.writes[0].postDataJSON(), {botProfile:profile});
    saved = true;
    p.writeStatus = 0;
    await p.click('#profileSave');
    await p.waitForSelector('#profilePersonality:has-text("Custom")');
    assert.match(await p.innerText('#botProfilePanels'), /Saved fallback lines/);
    assert.equal(p.writes.length, 2);
    await p.click('#profilePersonality');
    assert.equal(await p.inputValue('#profileCustom'), profile.customTone);
    assert.equal(await p.isChecked('#profileDynamic'), true);
  });

  test('Bot Profile adds one idea to the selected scene without replacing custom lines ' + browser, async t => {
    const { open } = await fixture(t, {engine});
    const p = await open(390, 'dark');
    await p.goto('/components');
    await overrideRead(p, '/api/config', data => {
      data.discordStatus.lines.idle = ['<b>Custom</b>'];
      data.discordStatus.lines.welcome = Array.from({length:10}, (_, i) => 'Hello ' + i);
      data.discordStatus.chatEnabled = false;
    });
    await p.goto('/#botprofile');
    await p.waitForSelector('[data-status-scene]');
    assert.equal(await p.locator('#sidebar .nav-section:has([data-view="botprofile"]) .nav-heading').textContent(), 'System');
    assert.match(await p.innerText('#botprofileView h1'), /Bot Profile/);
    assert.match(await p.innerText('#botprofileView'), /Playful Lines/);
    await p.keyboard.press('Control+k');
    await p.fill('#homePaletteInput', 'playful lines');
    assert.equal(await p.innerText('#homePaletteList .home-palette-label'), 'Bot Profile');
    await p.keyboard.press('Enter');
    assert.equal(new URL(p.url()).hash, '#botprofile');
    assert.equal(await p.locator('[data-status-scene]').count(), 5);
    assert.equal(await p.locator('[data-status-scene] b').count(), 0);
    assert.match(await p.innerText('[data-status-scene="both"]'), /Off/);
    await p.selectOption('#statusIdeaScene', 'welcome');
    assert.equal(await p.locator('[data-status-add]').count(), 0);
    await p.selectOption('#statusIdeaScene', 'voice');
    await p.setViewportSize({width:320,height:720});
    assert.ok(await p.locator('#botprofileView').evaluate(el => el.scrollWidth <= el.clientWidth));
    await p.locator('[data-status-add="2"]').press('Enter');
    const lines = p.locator('#statusLines');
    const saved = '{voice} {people} in voice';
    assert.equal(await lines.inputValue(), saved + '\n{voice} in voice, one mysterious echo');
    assert.equal(await p.innerText('#statusPreview'), '4 in voice, one mysterious echo');
    await p.click('#statusIdeas');
    assert.equal(await lines.inputValue(), saved);
    await lines.fill('Custom voice');
    await p.click('#statusIdeas');
    assert.match(await lines.inputValue(), /^Custom voice\n/);
    const beforePick = await lines.inputValue();
    await p.selectOption('#statusPick', {label:'Waiting for the dog to join the call'});
    assert.equal(await lines.inputValue(), beforePick + '\nWaiting for the dog to join the call');
    await p.click('#statusIdeas');
    assert.equal(await lines.inputValue(), beforePick);
    await p.selectOption('#statusScene','idle');
    assert.equal(await lines.inputValue(), '<b>Custom</b>');
    await p.click('#modalFooter [data-action="hideModal"]');
    assert.equal(p.writes.length, 0);
    await p.click('[data-status-add="2"]');
    p.writeStatus = 503;
    await p.click('#saveDiscordStatus');
    await p.waitForSelector('#editorError');
    assert.match(await lines.inputValue(), /mysterious echo/);
    const patch = p.writes[0].postDataJSON().discordStatus;
    assert.deepEqual(patch.lines.idle, ['<b>Custom</b>']);
    assert.equal(patch.lines.welcome.length, 10);
    assert.equal(patch.chatEnabled, false);
    p.writeStatus = 0;
    await p.route('**/api/config', r => r.request().method() === 'GET'
      ? r.fulfill({status:503, json:{error:'offline'}}) : r.fallback());
    await p.click('#saveDiscordStatus');
    await p.waitForSelector('#botProfilePanelsReadNotice button');
    assert.match(await p.innerText('[data-status-scene="voice"]'), /2 lines/);
    assert.equal(await p.locator('[data-status-add="2"]').count(), 0);
    assert.equal(p.writes.length, 2);
  });

  test('Manual Sweep clear offers separate daily bot retention in simulation mode ' + browser, async t => {
    const {open} = await fixture(t,{engine});
    const p = await open(engine ? 390 : 1440);
    await p.goto('/components');
    let draft;
    await overrideRead(p, '/api/sweep', data => {
      const clear = data.policies[0];
      clear.strategies[0] = {...clear.strategies[0],kind:'clearAll',fromBotsOnly:false,target:{source:'everyone',pattern:'any'}};
      clear.schedule = {manual:{}};
      clear.safety.dryRunOnly = true;
      clear.notice.isEnabled = true;
      clear.nextRunAt = null;
      data.policies = draft ? [clear, draft] : [clear];
      data.state = draft ? 'Scheduled' : 'Idle';
      data.nextRunDescription = draft ? 'In 9h' : 'No schedule';
    });
    await p.route('**/api/sweep/draft/preview', route => {
      draft = route.request().postDataJSON();
      return route.fulfill({json:{id:'simulation',policyID:draft.id,policyName:draft.name,
        scanned:10,dryRun:true,matched:2,suppressed:1,groups:[]}});
    });
    await p.goto('/#sweep');
    const rule = p.locator('[data-policy-id]');
    await rule.waitFor();
    const original = await rule.getAttribute('data-policy-id');
    assert.match(await p.innerText('#sweepMetrics'), /No automatic runs/);
    assert.match(await rule.innerText(), /Manual only/);
    await p.click('[data-policy-edit]');
    assert.ok(await p.isDisabled('[name=seScheduleKind][value=daily]'));
    await p.click('#seDailySetup');
    assert.equal(await p.inputValue('#seDailyHour'), '4');
    assert.equal(await p.inputValue('#seAge0'), '24');
    assert.equal(await p.inputValue('#seSource0'), 'bots');
    assert.ok(await p.isChecked('#seDryRun'));
    assert.equal(p.writes.length, 0);
    await p.click('#sweepEditorSave');
    await p.waitForSelector('#sweepConfirmSave');
    assert.match(await p.innerText('#modalBody'), /Bots and webhooks · At least 24 hours old/);
    assert.notEqual(draft.id, original);
    assert.equal(draft.channelID, 't101');
    assert.equal(draft.guildID, '1001');
    assert.equal(draft.notice.isEnabled, false);
    assert.deepEqual(draft.schedule, {daily:{hour:4}});
    assert.equal(draft.strategies[0].kind, 'compact');
    assert.deepEqual(draft.strategies[0].target, {source:'bots',pattern:'any'});
    assert.equal(draft.strategies[0].fromBotsOnly, true);
    assert.equal(draft.strategies[0].ageHours, 24);
    assert.equal(draft.safety.dryRunOnly, true);
    await p.click('#sweepConfirmSave');
    await p.waitForSelector('#modalOverlay', {state:'hidden'});
    assert.equal(p.writes.length, 1);
    assert.deepEqual(p.writes[0].postDataJSON(), {...draft,simulationID:'simulation'});
    await p.waitForSelector('#sweepMetrics:has-text("Scheduled simulations only")');
    assert.equal(await rule.count(), 2);
    assert.match(await rule.first().innerText(), /Manual only/);
    assert.match(await rule.last().innerText(), /Daily at/);
  });

  test('Discord status previews lines, retains drafts and retries only the read ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390, 'dark');
    await p.goto('/#settings');
    await p.waitForLoadState('networkidle');
    await p.click('#botDiscordStatus');
    const lines = p.locator('#statusLines');
    const preview = p.locator('#statusPreview');
    const save = p.locator('#saveDiscordStatus');
    assert.equal(await preview.textContent(), 'Hello! Ping me for help');
    await p.click('#statusIdeas');
    assert.match(await preview.textContent(), /snacks/);
    await p.click('#statusIdeas');
    await lines.fill('Taking a nap');
    await p.selectOption('#statusScene', 'voice');
    await lines.fill('');
    assert.ok(await save.isDisabled());
    await lines.pressSequentially('On air with ');
    await p.click('[data-status-token="voice"]');
    assert.equal(await preview.textContent(), 'On air with 4');
    assert.equal(await p.locator('#statusLines:focus').count(), 1);
    await p.keyboard.press('Enter');
    await p.keyboard.type('<b>Guest podcast</b>');
    assert.equal(await preview.textContent(), '<b>Guest podcast</b>');
    assert.equal(await preview.locator('b').count(), 0);
    await p.selectOption('#statusScene', 'idle');
    assert.equal(await lines.inputValue(), 'Taking a nap');
    await lines.fill('x'.repeat(129));
    assert.ok(await save.isDisabled());
    await lines.fill('Taking a nap');
    await p.selectOption('#statusRotation', '30');
    await p.fill('#status-minimumVoice', '0');
    assert.ok(await save.isDisabled());
    await p.fill('#status-minimumVoice', '3');
    await p.locator('#status-chat').focus();
    await p.keyboard.press('Space');
    assert.ok(await p.locator('#status-messagesPerMinute').isDisabled());
    await p.fill('#status-welcomeSeconds', '90');
    await p.setViewportSize({ width: 320, height: 680 });
    assert.ok(await p.locator('#modalBody').evaluate(el => el.scrollWidth <= el.clientWidth));
    assert.equal(p.writes.length, 0);
    p.writeStatus = 503;
    await save.click();
    await p.waitForSelector('#editorError');
    assert.equal(await lines.inputValue(), 'Taking a nap');
    assert.equal(await p.isChecked('#status-chat'), false);
    const submitted = p.writes[0].postDataJSON().discordStatus;
    assert.deepEqual(submitted.lines.voice, ['On air with {voice}', '<b>Guest podcast</b>']);
    assert.equal(submitted.minimumVoice, 3);
    assert.equal(submitted.rotationSeconds, 30);
    assert.equal(submitted.welcomeSeconds, 90);
    assert.equal(submitted.chatEnabled, false);
    p.writeStatus = 0;
    let reads = 0;
    await p.route('**/api/config', async route => {
      if (route.request().method() !== 'GET') return route.fallback();
      if (++reads === 1) return route.fulfill({ status: 503, json: { error: 'offline' } });
      const response = await route.fetch();
      return route.fulfill({ response, json: { ...await response.json(), discordStatus: submitted } });
    });
    await save.click();
    await p.click('#settingsPanelsReadNotice button');
    await p.waitForSelector('#settingsPanelsReadNotice', { state: 'detached' });
    assert.equal(reads, 2);
    assert.equal(p.writes.length, 2);
    await p.setViewportSize({ width: 1440, height: 940 });
    await p.click('#botDiscordStatus');
    assert.equal(await lines.inputValue(), 'Taking a nap');
    await lines.fill('Unsaved');
    await p.click('#modalFooter [data-action="hideModal"]');
    await p.click('#botDiscordStatus');
    assert.equal(await lines.inputValue(), 'Taking a nap');
    assert.equal(p.writes.length, 2);
  });

  test('Commands finds slash names and Highlighter subcommands with one scoped switch ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(320);
    await p.goto('/#commands');
    const search = p.locator('#commandsSearch');
    const row = p.locator('#commandsCatalog .ub-item').filter({ hasText: '/highlighter' });
    const toggle = row.getByRole('checkbox', { name: 'Enable highlighter' });
    await toggle.waitFor({ state: 'attached' });
    assert.ok(await toggle.isDisabled());
    assert.ok(!(await toggle.isChecked()));
    assert.match(await row.innerText(), /Sync direct replies/);
    assert.equal(await row.locator('.badge').innerText(), 'Admin');
    assert.equal(await row.locator('.cmd-opt').count(), 0);
    assert.equal(await row.locator('svg').count(), 1);
    assert.equal(await row.evaluate(el => el.scrollWidth <= el.clientWidth), true);
    await search.pressSequentially('/Highlighter coach');
    assert.ok(await p.locator('#commandsSearch:focus').count());
    assert.deepEqual(await p.locator('.cmd-name').allTextContents(), ['/highlighter']);
    assert.match(await row.innerText(), /menu .* coach .* estimate/);
    await search.fill('/replay');
    assert.deepEqual(await p.locator('.cmd-name').allTextContents(), ['/replay']);
    assert.equal(await p.locator('.cmd-opt.is-optional').count(), 2);
    assert.equal(p.writes.length, 0);

    await overrideRead(p, '/api/commands', data => {
      const item = data.items.find(item => item.name === 'highlighter');
      delete item.unavailableReason;
      item.enabled = true;
    });
    await p.setViewportSize({ width: 1440, height: 940 });
    await p.reload();
    await p.waitForSelector('[data-command-name="highlighter"]:enabled', { state: 'attached' });
    await search.fill('/highlighter menu');
    p.writeStatus = 503;
    await toggle.focus();
    await p.keyboard.press('Space');
    await p.waitForSelector('#saveStatusPill[data-state=error]');
    assert.ok(await toggle.isChecked());
    assert.ok(await toggle.isEnabled());
    assert.equal(p.writes.length, 1);
    assert.equal(new URL(p.writes[0].url()).pathname, '/api/commands/toggle');
    assert.deepEqual(p.writes[0].postDataJSON(), { name: 'highlighter', surface: 'slash', enabled: false });
  });

  test('Session check survives a slow start and retries verification without replaying login ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    let release, reads = 0;
    const first = new Promise(resolve => { release = resolve; });
    let finish;
    const second = new Promise(resolve => { finish = resolve; });
    await p.route('**/api/me', async r => {
      switch (++reads) {
        case 1: await first; return r.fulfill({ status: 401, json: {} });
        case 2: await second; return r.fulfill({ status: 503, json: {} });
        case 3: return r.fulfill({ status: 401, json: {} });
        default: return r.fallback();
      }
    });
    await p.route('**/api/auth/options', r => r.fulfill({ json: { localEnabled: true } }));
    await p.goto('/#commands');
    const checking = '#authGreeting:has-text("Checking your session")';
    await p.waitForSelector(checking);
    assert.equal(await p.locator('#authScreen :is(button,a,input):visible').count(), 0);
    release();
    await p.fill('#localAuthUsername', 'preview');
    await p.fill('#localAuthPassword', 'fixture');
    await p.click('#localAuthSubmit');
    await p.waitForSelector(checking);
    finish();
    await p.waitForSelector('#authRetrySession:focus');
    assert.match(await p.innerText('#authGreeting'), /connection/);
    await p.keyboard.press('Enter');
    await p.waitForSelector('#authGreeting:has-text("confirm your sign-in")');
    await p.click('#authRetrySession');
    await p.waitForSelector('#cmdMaster');
    assert.equal(reads, 4);
    assert.equal(new URL(p.url()).hash, '#commands');
    assert.deepEqual(p.writes.map(r => new URL(r.url()).pathname), ['/auth/local/login']);
  });

  test('Sign-in retry returns focus to available methods or member guidance ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    let options, failed;
    await p.route('**/api/me', r => r.fulfill({ status: 401, json: {} }));
    await p.route('**/api/auth/options', r => r.fulfill(failed ? { status: 503, json: {} } : { json: options }));
    for (const [methods, focus] of [[{ discordEnabled: true }, 'discordAuthButton'],
      [{ localEnabled: true }, 'localAuthUsername'], [{ discordEnabled: false }, 'authNotice']]) {
      failed = true;
      await p.goto('/');
      const retry = p.locator('#authFeedbackReadNotice button');
      await retry.waitFor();
      assert.ok((await retry.boundingBox()).height >= 44);
      failed = false;
      options = methods;
      await retry.press('Enter');
      await p.waitForSelector('#' + focus + ':focus');
    }
    assert.doesNotMatch(await p.innerText('#authGreeting'), /Sign in to continue/);
    assert.match(await p.innerText('#authNotice'), /server admin/);
    assert.equal(p.writes.length, 0);
  });

  test('Local sign-in fits landscape and respects the server wait across Back ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390, 'dark');
    await p.setViewportSize({ width: 844, height: 390 });
    await p.route('**/api/me', r => r.fulfill({ status: 401, json: {} }));
    await p.route('**/api/auth/options', r => r.fulfill({ json: { botOnline: true, localEnabled: true, discordEnabled: true } }));
    let posts = 0;
    await p.route('**/auth/local/login', r => {
      posts++;
      return r.fulfill({ status: 429, json: { error: 'rate_limited', retryAfterSeconds: 2 } });
    });
    await p.goto('/');
    await p.click('#authShowPassword');
    const back = await p.locator('#authBack').boundingBox();
    assert.ok(back.y + back.height <= 390);
    await p.fill('#localAuthUsername', 'preview');
    await p.fill('#localAuthPassword', 'fixture');
    await p.keyboard.press('Enter');
    await p.waitForSelector('#authFeedback:has-text("Wait until")');
    assert.ok(await p.isDisabled('#localAuthSubmit'));
    await p.keyboard.press('Enter');
    await p.keyboard.press('Escape');
    await p.click('#authShowPassword');
    assert.ok(await p.isDisabled('#localAuthSubmit'));
    await p.waitForSelector('#localAuthSubmit:enabled');
    assert.equal(posts, 1);
  });

  test('Passkey preparation distinguishes a service error from a lost finish response ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    await p.addInitScript(() => {
      Object.defineProperty(window, 'PublicKeyCredential', { value: class {} });
      Object.defineProperty(navigator, 'credentials', { value: {
        async get() {
          const bytes = new Uint8Array([1, 2, 3]).buffer;
          return { id: 'fixture', rawId: bytes, type: 'public-key', response: { clientDataJSON: bytes } };
        }
      } });
    });
    let release, attempts = 0, finishes = 0;
    const gate = new Promise(resolve => { release = resolve; });
    await p.route('**/api/me', r => r.fulfill({ status: 401, json: {} }));
    await p.route('**/api/auth/options', r => r.fulfill({ json: { localEnabled: true, passkeysEnabled: true } }));
    await p.route('**/auth/passkeys/login/options', async r => {
      await gate;
      if (++attempts === 1) return r.fulfill({ status: 503, json: {} });
      return r.fulfill({ json: { ceremony: 'fixture', publicKey: { challenge: 'YQ' } } });
    });
    await p.route('**/auth/passkeys/login/finish', r => { finishes++; return r.abort(); });
    await p.goto('/');
    await p.click('#passkeyAuthButton');
    await p.waitForSelector('#authFeedback:has-text("Preparing")');
    release();
    await p.waitForSelector('#authFeedback.error');
    assert.match(await p.innerText('#authFeedback'), /local admin/);
    assert.doesNotMatch(await p.innerText('#authFeedback'), /HTTP|Discord/);
    await p.click('#passkeyAuthButton');
    await p.waitForSelector('#authRetrySession:focus');
    await p.click('#authBack');
    await p.waitForSelector('#passkeyAuthButton:focus');
    assert.equal(attempts, 2);
    assert.equal(finishes, 1);
  });

  test('Sign-in waits for confirmed methods and handles long names on a phone ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(320);
    const methods = '#authScreen :is(a, button, input):visible';
    let release;
    const pending = new Promise(resolve => { release = resolve; });
    let reads = 0;
    await p.route('**/api/me', r => r.fulfill({ status: 401, json: {} }));
    await p.route('**/api/auth/options', async r => {
      await pending;
      if (++reads === 1) return r.fulfill({ status: 503, json: {} });
      return r.fulfill({ json: { localEnabled: true, botName: 'W'.repeat(32) } });
    });
    await p.goto('/#activity');
    await p.waitForSelector('#authFeedbackReadNotice:has-text("Loading")');
    assert.equal(await p.locator(methods).count(), 0);
    release();
    await p.waitForSelector('#authFeedbackReadNotice button');
    assert.deepEqual(await p.locator(methods).allTextContents(), ['Retry']);
    await p.click('#authFeedbackReadNotice button');
    await p.waitForSelector('#localAuthUsername');
    assert.equal(await p.isVisible('#authBack'), false);
    assert.equal(await p.isVisible('#discordAuthButton'), false);
    for (const width of [320, 390]) {
      await p.setViewportSize({ width, height: 568 });
      assert.ok(await p.locator('#authScreen').evaluate(el => el.scrollWidth === el.clientWidth));
      assert.equal(await p.innerText('#authBotName'), 'W'.repeat(32));
    }
    assert.equal(reads, 2);
    assert.equal(p.writes.length, 0);
  });

  test('Local admin sign-in validates, keeps errors visible and returns to options ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(320, 'dark');
    await p.setViewportSize({ width: 320, height: 568 });
    await p.route('**/api/me', r => r.fulfill({ status: 401, json: {} }));
    await p.route('**/api/auth/options', r => r.fulfill({ json: { localEnabled: true, discordEnabled: true, botOnline: true } }));
    await p.goto('/#commands');
    const opener = p.locator('#authShowPassword');
    await opener.waitFor();
    assert.ok((await opener.boundingBox()).height >= 44);
    await opener.tap();
    assert.equal(await p.isVisible('#discordAuthButton'), false);
    for (const [id, value] of [['localAuthUsername', 'preview'], ['localAuthPassword', 'fixture']]) {
      await p.keyboard.press('Enter');
      await p.waitForSelector('#' + id + ':focus[aria-invalid=true][aria-describedby=authFeedback]');
      await p.keyboard.type(value);
      assert.equal(await p.innerText('#authFeedback'), '');
    }
    assert.equal(p.writes.length, 0);
    p.writeStatus = 401;
    await p.tap('#localAuthSubmit');
    await p.waitForSelector('#authFeedback:has-text("don’t match")');
    await p.waitForSelector('#localAuthPassword:focus');
    const error = await p.locator('#authFeedback').boundingBox();
    assert.ok(error.y >= 0 && error.y + error.height <= 568);
    p.writeStatus = 429;
    await p.keyboard.press('Enter');
    await p.waitForSelector('#authFeedback:has-text("Wait")');
    await p.keyboard.press('Escape');
    await p.waitForSelector('#authShowPassword:focus');
    assert.equal(await p.inputValue('#localAuthPassword'), '');
    assert.equal(await p.inputValue('#localAuthUsername'), 'preview');
    assert.equal(await p.innerText('#authFeedback'), '');
    await p.keyboard.press('Enter');
    await p.click('#authBack');
    assert.ok(await p.isVisible('#discordAuthButton'));
    assert.equal(new URL(p.url()).hash, '#commands');
    assert.equal(p.writes.length, 2);
  });

  test('Cancelled passkey offers recovery without suggesting unavailable Discord ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    await p.addInitScript(() => {
      Object.defineProperty(window, 'PublicKeyCredential', { value: class {} });
      Object.defineProperty(navigator, 'credentials', { value: {
        async get() { throw new DOMException('Cancelled', 'NotAllowedError'); }
      } });
    });
    await p.route('**/api/auth/options', r => r.fulfill({ json: { localEnabled: true, passkeysEnabled: true } }));
    await p.route('**/auth/passkeys/login/options', r => r.fulfill({ json: { publicKey: { challenge: 'YQ' } } }));
    await p.goto('/');
    await p.click('#mobileLogout');
    await p.waitForSelector('#passkeyAuthButton');
    assert.equal(await p.innerText('#authGreeting'), 'Sign in to continue.');
    await p.click('#passkeyAuthButton');
    await p.waitForSelector('#authFeedback:has-text("cancelled")');
    assert.doesNotMatch(await p.innerText('#authFeedback'), /Discord/);
    await p.waitForSelector('#passkeyAuthButton:focus');
    await p.click('#authShowPassword');
    assert.equal(await p.innerText('#authFeedback'), '');
    assert.equal(await p.isVisible('#passkeyAuthButton'), false);
    await p.click('#authBack');
    assert.ok(await p.isVisible('#passkeyAuthButton'));
    assert.equal(p.writes.length, 1);
  });

  test('Patchy keeps the GitHub branch draft but only requires it for commits ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.goto('/#patchy');
    const row = p.locator('[data-patchy-id^="33333333"] [data-patchy-edit]').first();
    await row.waitFor();
    assert.match(await row.innerText(), /Releases only/);
    await row.click();
    const updates = p.getByRole('combobox', { name: 'Post', exact: true });
    assert.equal(await updates.inputValue(), 'releases');
    assert.equal(await p.locator('#peGithubMode').count(), 0);
    await updates.focus();
    await updates.selectOption('commits');
    assert.equal(await p.locator('#peGithubUpdates:focus').count(), 1);
    await p.selectOption('#peGithubMode', 'specific');
    await p.waitForSelector('#patchyEditorSave:disabled');
    await updates.selectOption('releases');
    await p.waitForSelector('#patchyEditorSave:enabled');
    await updates.selectOption('commits');
    await p.locator('#peGithubBranch').pressSequentially('feature/example');
    await updates.selectOption('releases');
    assert.equal(await p.locator('#peGithubBranch').count(), 0);
    await updates.selectOption('commits');
    assert.equal(await p.inputValue('#peGithubBranch'), 'feature/example');
    assert.equal(p.writes.length, 0);
    await p.click('#patchyEditorSave');
    await p.waitForSelector('#patchyEditorSave', { state: 'hidden' });
    const writes = p.writes.filter(r => r.url().endsWith('/patchy/target/upsert'));
    assert.equal(writes.length, 1);
    const { target } = writes[0].postDataJSON();
    assert.equal(target.githubWatchAllCommits, true);
    assert.equal(target.githubBranchMode, 'specific');
    assert.equal(target.githubBranch, 'feature/example');
  });

  test('Lookup opts in only selected channels and previews both views ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    await p.goto('/#wikibridge');
    await p.click('#wikiChannels');
    assert.deepEqual(await p.locator('#wikiInlineChannels').evaluate(el => Array.from(el.selectedOptions)), []);
    await p.getByRole('combobox', { name: 'Inline wiki channels' }).click();
    await p.getByRole('option', { name: /#games/ }).click();
    await p.locator('#wikiInlineSave').focus();
    await p.click('#wikiInlineSave');
    await p.waitForSelector('#wikiInlineSave', { state: 'hidden' });
    const writes = p.writes.filter(r => r.url().endsWith('/wikibridge/state'));
    assert.deepEqual(writes.map(r => r.postDataJSON()), [{ inlineChannelIDs: ['101'] }]);
    const facts = [{ name: 'Location', value: 'Monaco' }, { name: 'Terrain', value: 'Urban' }];
    await p.route('**/api/wikibridge/source/preview', route => route.fulfill({
      json: {
        embed: { title: 'Monaco', fields: facts.slice(0, 1) },
        details: { title: 'Monaco', description: 'Map details', fields: facts },
        overviewCandidates: facts, fields: facts.map(f => ({ ...f, key: f.name.toLowerCase() }))
      }
    }));
    await p.locator('[data-wiki-edit]').first().click();
    await p.fill('#weTryQuery', 'Monaco');
    await p.click('#weTryRun');
    await p.click('#weCardView');
    await p.locator('.wiki-preview').getByText('Map details').waitFor();
    await p.click('#weCardView');
    assert.equal(await p.locator('.wiki-preview').getByText('Map details').count(), 0);
    await p.click('.wiki-advanced summary');
    await p.click('[data-field-key="location"]');
    assert.deepEqual(await p.locator('.wiki-preview .dc-field-name').allTextContents(), ['Terrain']);
    assert.equal(p.writes.filter(r => r.url().endsWith('/source/upsert')).length, 0);
  });

  test('Lookup adds a game from a pasted article and protects custom commands ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    await p.goto('/#wikibridge');
    await p.route('**/api/wikibridge/source/detect', async route => {
      const { baseURL } = route.request().postDataJSON();
      if (baseURL.includes('example')) return route.fulfill({ status: 404, json: { error: 'not_mediawiki' } });
      assert.equal(baseURL, 'https://callofduty.fandom.com');
      await route.fulfill({ json: { siteName: 'Call of Duty Wiki', apiPath: '/api.php' } });
    });
    await p.route('**/api/wikibridge/source/preview', route => route.fulfill({
      json: { embed: { title: 'Nuketown', description: 'Game map' }, fields: [] }
    }));
    await p.click('#wikiAddSource');
    await p.fill('#weBase', 'https://example.com');
    await p.press('#weBase', 'Tab');
    await p.getByText(/Could not connect\. Check the link/).waitFor();
    assert.ok(await p.isDisabled('#wikiEditorSave'));
    await p.fill('#weBase', 'https://callofduty.fandom.com/wiki/Nuketown?test=1');
    await p.press('#weBase', 'Tab');
    await p.getByText('Connected to Call of Duty Wiki.').waitFor();
    assert.equal(await p.inputValue('#weName'), 'Call of Duty');
    assert.equal(await p.inputValue('#weCommand'), '/cod');
    await p.fill('#weCommand', '/lookup');
    assert.ok(await p.isDisabled('#wikiEditorSave'));
    await p.fill('#weCommand', '/minecraft');
    assert.ok(await p.isDisabled('#wikiEditorSave'));
    await p.fill('#weCommand', '/warzone');
    await p.press('#weTryQuery', 'Enter');
    await p.locator('.wiki-preview').getByText('Nuketown').waitFor();
    assert.equal(await p.inputValue('#weCommand'), '/warzone');
    await p.click('#wikiEditorSave');
    await p.waitForSelector('#wikiEditorSave', { state: 'hidden' });
    const writes = p.writes.filter(r => r.url().endsWith('/source/upsert'));
    assert.equal(writes.length, 1);
    const { source } = writes[0].postDataJSON();
    assert.equal(source.baseURL, 'https://callofduty.fandom.com');
    assert.equal(source.commands[0].trigger, '/warzone');
    assert.ok(Object.keys(source).every(key => !key.startsWith('__')));
  });

  test('Lookup presets work without a network probe and a failed switch rolls back ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open();
    await p.goto('/#wikibridge');
    await p.click('#wikiAddSource');
    await p.locator('[data-wiki-starter]').filter({ hasText: 'Call of Duty' }).click();
    assert.equal(await p.inputValue('#weCommand'), '/cod');
    assert.equal(await p.inputValue('#weTryQuery'), 'Nuketown');
    assert.ok(await p.isEnabled('#wikiEditorSave'));
    await p.keyboard.press('Escape');
    assert.equal(p.writes.length, 0);
    p.writeStatus = 503;
    await p.locator('#wikiSources .switch').first().click();
    await p.waitForFunction(() => {
      const first = document.querySelector('.wiki-enabled');
      return first.checked && !first.disabled;
    });
    assert.equal(p.writes.filter(r => r.url().endsWith('/source/toggle')).length, 1);
    assert.ok(await p.locator('.wiki-enabled').first().isChecked());
  });

  test('Announcer follows delayed disconnect, connect and reconnect without reloading ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.goto('/#announcer', { waitUntil: 'networkidle' });
    const title = p.locator('#announcerLiveState .ac-state-title');
    const initial = await p.evaluate(() => announcerData.liveState);
    const off = { ...initial, isConnected: false, connectionLabel: 'Disconnected', listening: 'Not listening', manualHold: 'Paused for one hour' };
    const joining = { ...off, isTransitioning: true, connectionLabel: 'Connecting', manualHold: null };
    let reads = 0;
    const states = [initial, { ...off, isTransitioning: true, connectionLabel: 'Disconnecting' }, off];
    await p.route('**/api/announcer/live', r => {
      reads++;
      const state = states.length > 1 ? states.shift() : states[0];
      return state ? r.fulfill({ json: state }) : r.fulfill({ status: 503, json: {} });
    });
    await p.click('#announcerDisconnect');
    await p.click('#confirmCancel');
    assert.equal(p.writes.length, 0);
    await p.click('#announcerDisconnect');
    await p.click('#confirmOK');
    await title.filter({ hasText: 'Disconnecting' }).waitFor({ timeout: 2000 });
    await p.waitForSelector('#announcerReconnect:enabled');
    assert.equal(await title.innerText(), 'Disconnected');
    assert.match(await p.innerText('#announcerLiveState'), /Paused for one hour/);
    assert.equal(await p.locator('#announcerDisconnect').count(), 0);

    states.splice(0, states.length, null, off, joining, initial);
    await p.click('#announcerReconnect');
    await p.waitForSelector('#announcerLiveStateReadNotice button');
    await p.click('#announcerLiveStateReadNotice button');
    await p.waitForSelector('#announcerDisconnect:enabled');
    assert.equal(await title.innerText(), initial.connectionLabel);
    assert.doesNotMatch(await p.innerText('#announcerLiveState'), /Paused for one hour/);

    states.splice(0, states.length, { ...initial, isTransitioning: true, connectionLabel: 'Reconnecting' }, joining, initial);
    await p.click('#announcerReconnect');
    await p.waitForSelector('#announcerReconnect:disabled');
    await p.locator('[data-config-edit]').first().click();
    await p.fill('#acName', 'Keep this draft');
    await p.waitForSelector('#announcerDisconnect:enabled');
    assert.equal(await p.inputValue('#acName'), 'Keep this draft');
    assert.ok(reads >= 10);
    assert.deepEqual(p.writes.map(r => new URL(r.url()).pathname), [
      '/api/announcer/disconnect', '/api/announcer/reconnect', '/api/announcer/reconnect'
    ]);
    await p.keyboard.press('Escape');
    await p.goto('/#commands');
    await p.waitForSelector('#commandsView h1:visible');
    assert.equal(await p.evaluate(() => SwiftBotLifecycle.activeTimerCount('announcer')), 0);
  });

  test('Announcer tracks external changes and ignores late status after navigation ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.goto('/#announcer');
    await p.waitForSelector('#announcerTest');
    const current = await p.evaluate(() => announcerData.liveState);
    let release, started;
    const held = new Promise(resolve => { release = resolve; });
    const reading = new Promise(resolve => { started = resolve; });
    let read = 0;
    await p.route('**/api/announcer/live', async route => {
      if (++read === 1) return route.fulfill({ json: { ...current, queueLabel: 'New queue data' } });
      if (read === 2) return route.fulfill({ json: { ...current, isConnected: false, connectionLabel: 'Disconnected' } });
      started();
      await held;
      await route.fulfill({ json: { ...current, connectionLabel: 'Obsolete' } });
    });
    await p.focus('#announcerTest');
    await p.getByText('New queue data').waitFor({ timeout: 8000 });
    assert.ok(await p.isVisible('#announcerTest:focus'));
    await p.waitForSelector('#announcerDisconnect', { state: 'detached', timeout: 8000 });
    assert.equal((await p.innerText('#announcerReconnect')).trim(), 'Connect');
    await p.click('#announcerReconnect');
    await reading;
    await p.goto('/#commands');
    await p.waitForSelector('#commandsView h1:visible');
    release();
    await p.goto('/#announcer');
    await p.waitForSelector('#announcerTest:enabled');
    assert.equal(await p.innerText('#announcerLiveState .ac-state-title'), current.connectionLabel);
    assert.equal(p.writes.length, 1);
  });

  test('Announcer previews the unsaved voice in this browser and releases audio ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.goto('/#announcer');
    const requests = [];
    let release, ready;
    const held = new Promise(resolve => { release = resolve; });
    const started = new Promise(resolve => { ready = resolve; });
    await p.route(new URL('/api/announcer/voice-preview', p.url()).href, async route => {
      requests.push(route.request());
      if (requests.length === 1) return route.fulfill({ status: 429, json: { error: 'busy' } });
      if (requests.length === 4) { ready(); await held; }
      return route.fulfill({ response: await route.fetch() });
    });
    const edit = p.locator('#announcerDefaultVoice');
    await edit.click();
    await p.selectOption('#acPreferredVoice', '');
    const button = p.locator('#acPreviewVoice');
    const status = p.locator('#acPreviewStatus');
    const input = p.getByLabel('Preview text', { exact: true });
    await input.fill('   ');
    await button.click();
    await status.filter({ hasText: 'Try again' }).waitFor();
    assert.equal(requests.length, 1);
    assert.equal(requests[0].method(), 'POST');
    assert.equal(requests[0].headers()['x-admin-csrf'], 'preview-csrf-token');
    assert.deepEqual(requests[0].postDataJSON(), { voiceID: '', scope: 'automatic' });
    await input.fill('');
    await input.pressSequentially('Welcome, Pat!');
    await input.press('Enter');
    await status.filter({ hasText: 'Playing' }).waitFor();
    assert.deepEqual(requests[1].postDataJSON(), { voiceID: '', text: 'Welcome, Pat!', scope: 'automatic' });
    assert.equal(await button.innerText(), 'Stop');
    await p.selectOption('#acPreferredVoice', { index: 1 });
    assert.equal(await button.innerText(), 'Preview');
    await button.click();
    await status.filter({ hasText: 'Playing' }).waitFor();
    assert.deepEqual(requests[2].postDataJSON(), { voiceID: await p.inputValue('#acPreferredVoice'), text: 'Welcome, Pat!' });
    await button.click();
    assert.equal(await status.textContent(), '');
    assert.equal(await input.inputValue(), 'Welcome, Pat!');
    await button.click();
    await status.filter({ hasText: 'Preparing' }).waitFor();
    await started;
    await p.keyboard.press('Escape');
    await p.waitForSelector('#acPreviewVoice', { state: 'hidden' });
    assert.equal(await p.locator('#acPreviewText').inputValue(), '');
    release();
    await edit.click();
    assert.equal(await input.inputValue(), '');
    await button.click();
    await status.filter({ hasText: 'Playing' }).waitFor();
    await input.fill('Changed');
    assert.equal(await button.innerText(), 'Preview');
    await button.click();
    await status.filter({ hasText: 'Playing' }).waitFor();
    await p.goto('/#commands');
    await p.waitForSelector('#commandsView h1:visible');
    assert.equal(await p.evaluate(() => SwiftBotLifecycle.activeTimerCount('announcer')), 0);
    assert.deepEqual(p.writes, []);
  });

  test('Announcer keeps preview text private across edits and refused saves ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(320, 'dark');
    await p.goto('/#announcer');
    const edit = p.locator('#announcerDefaultVoice');
    await edit.click();
    const input = p.locator('#acPreviewText');
    await input.fill('a'.repeat(121));
    assert.equal((await input.inputValue()).length, 120);
    const phrase = 'Kia ora, Tūī! <b>Test</b> & "friends"';
    await input.fill(phrase);
    await p.selectOption('#acPreferredVoice', { index: 2 });
    assert.equal(await input.inputValue(), phrase);
    for (const selector of ['.ac-voice-picker', '#modalOverlay .modal-body']) {
      assert.ok(await p.locator(selector).evaluate(el => el.scrollWidth <= el.clientWidth), selector);
    }
    await p.route('**/api/announcer/voice-preview', route => route.fulfill({ status: 413, json: { error: 'preview_too_long' } }));
    await p.click('#acPreviewVoice');
    await p.locator('#acPreviewStatus').filter({ hasText: 'shorter phrase' }).waitFor();
    p.writeStatus = 503;
    await p.click('#acSaveDefault');
    await p.waitForSelector('#editorError[role=alert]:visible');
    assert.equal(await input.inputValue(), phrase);
    p.writeStatus = 0;
    await p.click('#acSaveDefault');
    await p.waitForSelector('#acSaveDefault', { state: 'hidden' });
    assert.equal(await input.inputValue(), '');
    assert.equal(p.writes.length, 2);
    for (const write of p.writes) assert.ok(!write.postData().includes('Kia ora'));
    await edit.click();
    assert.equal(await input.inputValue(), '');
  });

  test('Announcer uses one voice for all channels and updates the active blend after confirmation ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440, engine ? 'dark' : 'light');
    await p.goto('/#commands');
    const original = 'kokoro:af_nicole+am_puck@40~110';
    const updated = 'kokoro:af_heart+am_puck@50~115';
    const library = { [original]: 'Night shift' };
    await overrideRead(p, '/api/announcer', data => {
      data.customVoices = library;
      data.preferredVoiceIdentifier = original;
      data.installedVoices.push({ id: 'kokoro:af_nicole', name: 'Nicole (Kokoro · US)' },
        { id: 'kokoro:am_puck', name: 'Puck (Kokoro · US)' }, { id: 'kokoro:af_heart', name: 'Heart (Kokoro · US)' });
      data.configs[0].preferredVoiceIdentifier = original;
      data.configs[0].memberVoices = { '801': original, '802': original };
      data.configs[1].preferredVoiceIdentifier = original;
    });
    const edits = [];
    await p.route(new URL('/api/announcer/custom-voice', p.url()).href, async route => {
      edits.push(route.request().postDataJSON());
      if (edits.length === 1) return route.fulfill({ status: 409, json: { message: 'Voice changed' } });
      delete library[original];
      library[updated] = 'Night shift';
      await route.fulfill({ json: { ok: true, customVoices: library } });
    });
    await p.goto('/#announcer');
    for (const index of [0, 1]) {
      await p.locator('#announcerView [data-config-edit]').nth(index).click();
      assert.equal(await p.locator('#acVoiceMember, #acPreferredVoice, #acVoiceAdvanced, #acPreviewText').count(), 0);
      await p.fill('#acName', 'Unsaved draft');
      await p.selectOption('#acConnectionMode', { index: 1 });
      assert.equal(await p.inputValue('#acName'), 'Unsaved draft');
      await p.keyboard.press('Escape');
    }
    await p.click('#announcerDefaultVoice');
    assert.match(await p.innerText('#modalOverlay'), /all channels and members/i);
    assert.equal(await p.inputValue('#acPreferredVoice'), original);
    await p.click('#acVoiceAdvanced summary');
    await p.selectOption('#acBlendPrimary', 'kokoro:af_heart');
    await p.locator('#acBlendWeight').press('ArrowRight');
    await p.selectOption('#acVoiceSpeed', '115');
    const update = p.getByRole('button', { name: 'Update voice', exact: true });
    await update.click();
    await p.click('#confirmCancel');
    assert.equal(edits.length, 0);
    await update.click();
    await p.click('#confirmOK');
    await p.locator('#acCustomFeedback').filter({ hasText: 'Voice changed' }).waitFor();
    assert.equal(await p.inputValue('#acVoiceSpeed'), '115');
    await update.click();
    await p.click('#confirmOK');
    await p.locator('#acCustomFeedback').filter({ hasText: 'Updated' }).waitFor();
    assert.deepEqual(edits, Array(2).fill({ action: 'update', voiceID: original, previousName: 'Night shift', replacementID: updated }));
    assert.equal(p.writes.length, 0);
    assert.equal(await p.inputValue('#acPreferredVoice'), updated);
    await p.keyboard.press('Escape');
    await p.click('#announcerDefaultVoice');
    assert.equal(await p.inputValue('#acPreferredVoice'), updated);
    assert.equal(await p.inputValue('#acVoiceSpeed'), '115');
    const refreshed = p.waitForResponse(r => r.url().endsWith('/api/announcer'));
    await p.click('#acSaveDefault');
    assert.ok((await refreshed).ok());
    const { preferredVoiceIdentifier, voiceLinks } = p.writes.at(-1).postDataJSON();
    assert.deepEqual(voiceLinks, library);
    assert.equal(preferredVoiceIdentifier, updated);
  });

  test('Editing an inactive blend and saving a copy keep Auto until Use voice ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440, engine ? 'dark' : 'light');
    await p.goto('/#commands');
    const original = 'kokoro:af_nicole+am_puck@40';
    const updated = 'kokoro:af_nicole+am_puck@50';
    const copy = 'kokoro:af_nicole+am_puck@60';
    const library = { [original]: 'Night shift' };
    const edits = [];
    await overrideRead(p, '/api/announcer', data => {
      data.customVoices = library;
      data.preferredVoiceIdentifier = '';
      data.installedVoices.push({ id: 'kokoro:af_nicole', name: 'Nicole (Kokoro · US)' },
        { id: 'kokoro:am_puck', name: 'Puck (Kokoro · US)' });
      data.configs[0].preferredVoiceIdentifier = '';
      data.configs[0].memberVoices = {};
    });
    await p.route(new URL('/api/announcer/custom-voice', p.url()).href, async route => {
      const edit = route.request().postDataJSON();
      edits.push(edit);
      if (edit.action === 'update') {
        library[edit.replacementID] = library[edit.voiceID];
        delete library[edit.voiceID];
      } else library[edit.voiceID] = edit.name;
      await route.fulfill({ json: { ok: true, customVoices: library } });
    });
    await p.goto('/#announcer');
    await p.click('#announcerDefaultVoice');
    await p.selectOption('#acPreferredVoice', original);
    await p.click('#acVoiceAdvanced summary');
    const slider = p.locator('#acBlendWeight');
    const feedback = p.locator('#acCustomFeedback');
    await slider.press('ArrowRight');
    await p.click('#acCustomUpdate');
    await p.click('#confirmOK');
    await feedback.filter({ hasText: 'Updated' }).waitFor();
    assert.equal(await p.inputValue('#acPreferredVoice'), updated);
    assert.equal(await slider.inputValue(), '50');
    await slider.press('ArrowRight');
    await p.fill('#acCustomName', 'Evening');
    await p.getByRole('button', { name: 'Save copy', exact: true }).click();
    await feedback.filter({ hasText: 'Saved' }).waitFor();
    assert.deepEqual(edits[1], { action: 'save', voiceID: copy, name: 'Evening' });
    assert.deepEqual(library, { [updated]: 'Night shift', [copy]: 'Evening' });
    await p.keyboard.press('Escape');
    await p.click('#announcerDefaultVoice');
    assert.equal(await p.inputValue('#acPreferredVoice'), '');
    assert.equal(p.writes.length, 0);
    await p.selectOption('#acPreferredVoice', copy);
    const refreshed = p.waitForResponse(r => r.url().endsWith('/api/announcer'));
    await p.getByRole('button', { name: 'Use voice', exact: true }).click();
    assert.ok((await refreshed).ok());
    assert.deepEqual(p.writes.at(-1).postDataJSON(), { preferredVoiceIdentifier: copy, voiceLinks: { [copy]: 'Evening' } });
  });

  test('Custom voices save separately, survive reload and switch the single Announcer voice ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440, engine ? 'dark' : 'light');
    await p.goto('/#commands');
    const library = {};
    const edits = [];
    const mix = 'kokoro:af_nicole+am_puck@40~110';
    await overrideRead(p, '/api/announcer', data => {
      data.customVoices = library;
      data.installedVoices.push({ id: 'kokoro:af_nicole', name: 'Nicole (Kokoro · US)' },
        { id: 'kokoro:am_puck', name: 'Puck (Kokoro · US)' });
    });
    await p.route(new URL('/api/announcer/custom-voice', p.url()).href, async route => {
      const request = route.request();
      assert.equal(request.headers()['x-admin-csrf'], 'preview-csrf-token');
      const edit = request.postDataJSON();
      edits.push(edit);
      if (edits.length === 1) return route.fulfill({ status: 409, json: { message: 'Name taken' } });
      if (edit.action === 'save') library[edit.voiceID] = edit.name;
      else delete library[edit.voiceID];
      await route.fulfill({ json: { ok: true, customVoices: library } });
    });
    await p.goto('/#announcer');
    await p.waitForSelector('#announcerView [data-config-edit]');
    await p.click('#announcerDefaultVoice');
    const primary = p.locator('#acPreferredVoice');
    const advanced = p.locator('#acVoiceAdvanced summary');
    const name = p.locator('#acCustomName');
    const feedback = p.locator('#acCustomFeedback');
    const save = p.locator('#acCustomSave');
    await primary.selectOption('kokoro:af_nicole');
    await advanced.click();
    assert.ok(await name.isHidden());
    await p.selectOption('#acBlendVoice', 'kokoro:am_puck');
    await name.pressSequentially('Night shift');
    await p.locator('#acBlendWeight').press('ArrowLeft');
    await p.selectOption('#acVoiceSpeed', '110');
    await p.fill('#acPreviewText', 'Keep this draft');
    await save.click();
    await feedback.filter({ hasText: 'Name taken' }).waitFor();
    assert.equal(await name.inputValue(), 'Night shift');
    assert.equal(await p.inputValue('#acPreviewText'), 'Keep this draft');
    await name.fill('Night <shift>');
    await name.press('Enter');
    await feedback.filter({ hasText: 'Saved' }).waitFor();
    assert.deepEqual(edits[1], { action: 'save', voiceID: mix, name: 'Night <shift>' });
    assert.equal(await primary.inputValue(), mix);
    assert.equal(await primary.locator('option:checked').innerText(), 'Night <shift>');
    assert.equal(await p.locator('#acBlendVoice optgroup[label="Custom voices"]').count(), 0);
    assert.equal(p.writes.length, 0);
    await p.keyboard.press('Escape');
    await p.reload();
    await p.click('#announcerDefaultVoice');
    await primary.selectOption({ label: 'Night <shift>' });
    assert.match(await p.innerText('#acMixSummary'), /60% Nicole.*40% Puck.*110%/);
    await advanced.click();
    assert.equal(await p.inputValue('#acBlendWeight'), '40');
    assert.equal(await p.inputValue('#acVoiceSpeed'), '110');
    await primary.selectOption(mix);
    await p.locator('#acBlendWeight').press('ArrowRight');
    assert.equal(await name.inputValue(), '');
    assert.equal(await primary.inputValue(), 'kokoro:af_nicole');
    await primary.selectOption(mix);
    await name.fill('Night radio');
    await save.click();
    await feedback.filter({ hasText: 'Saved' }).waitFor();
    assert.deepEqual(edits[2], { action: 'save', name: 'Night radio', previousName: 'Night <shift>', voiceID: mix });
    assert.equal(await primary.locator('option:checked').innerText(), 'Night radio');
    await p.click('#acCustomRemove');
    await p.click('#confirmCancel');
    assert.equal(edits.length, 3);
    await p.click('#acCustomRemove');
    await p.click('#confirmOK');
    await feedback.filter({ hasText: 'Removed' }).waitFor();
    assert.equal(await primary.locator('optgroup[label="Custom voices"]').count(), 0);
    assert.equal(await p.inputValue('#acVoiceSpeed'), '110');
    const afterAssignment = p.waitForResponse(r => r.url().endsWith('/api/announcer'));
    await p.click('#acSaveDefault');
    assert.ok((await afterAssignment).ok());
    await p.waitForSelector('#acSaveDefault', { state: 'hidden' });
    assert.deepEqual(p.writes.at(-1).postDataJSON(), { preferredVoiceIdentifier: mix });
    assert.equal(edits.length, 4);
  });

  test('Announcer edits the active blend in Advanced and previews unsaved Auto ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440, engine ? 'dark' : 'light');
    await p.goto('/#commands');
    await overrideRead(p, '/api/announcer', data => {
      data.preferredVoiceIdentifier = 'kokoro:af_nicole+am_puck@40~110';
      data.automaticVoiceIdentifier = 'kokoro:af_heart';
      data.installedVoices.push({ id: 'kokoro:af_nicole', name: 'Nicole (Kokoro · US)' },
        { id: 'kokoro:am_puck', name: 'Puck (Kokoro · US)' }, { id: 'kokoro:af_heart', name: 'Heart (Kokoro · US)' });
    });
    await p.goto('/#announcer');
    await p.waitForSelector('#announcerView [data-config-edit]');
    const edit = p.getByRole('button', { name: 'Announcer voice', exact: true });
    await edit.click();
    assert.equal(await p.locator('#acVoiceMember').count(), 0);
    const advanced = p.locator('#acVoiceAdvanced summary');
    assert.match(await advanced.innerText(), /60% Nicole.*40% Puck.*110%/);
    assert.ok(await p.isHidden('#acVoiceSpeed'));
    await p.selectOption('#acPreferredVoice', '');
    await p.fill('#acPreviewText', 'Listen to this');
    const preview = p.waitForResponse(r => r.url().endsWith('/announcer/voice-preview'));
    await p.click('#acPreviewVoice');
    await preview;
    assert.deepEqual(p.writes[0].postDataJSON(), { voiceID: '', text: 'Listen to this', scope: 'automatic' });
    await p.keyboard.press('Escape');
    await edit.click();
    assert.equal(await p.inputValue('#acPreviewText'), '');
    assert.equal(await p.inputValue('#acPreferredVoice'), 'kokoro:af_nicole');
    await advanced.click();
    const blend = p.getByRole('slider', { name: 'Blend', exact: true });
    assert.equal(await blend.inputValue(), '40');
    await blend.scrollIntoViewIfNeeded();
    const track = await blend.boundingBox();
    const dragTo = fraction => p.mouse.move(track.x + track.width * fraction, track.y + track.height / 2, { steps: 4 });
    await dragTo(0.375);
    await p.mouse.down();
    await dragTo(0.75);
    // Both labels must update before release, with no previews or saves.
    assert.equal(await p.innerText('#acBlendFirst'), 'Nicole 30%');
    assert.equal(await p.innerText('#acBlendSecond'), 'Puck 70%');
    await dragTo(0.375);
    await p.mouse.up();
    assert.equal(p.writes.length, 1);
    assert.equal(await blend.inputValue(), '40');
    await blend.press('ArrowLeft');
    await blend.press('ArrowLeft');
    assert.equal(await p.innerText('#acBlendFirst'), 'Nicole 80%');
    assert.equal(await p.innerText('#acBlendSecond'), 'Puck 20%');
    assert.equal(await blend.getAttribute('aria-valuetext'), '80% Nicole + 20% Puck');
    await p.selectOption('#acVoiceSpeed', '95');
    await advanced.click();
    assert.match(await advanced.innerText(), /80% Nicole.*20% Puck.*95%/);
    p.writeStatus = 503;
    await p.click('#acSaveDefault');
    await p.waitForSelector('#editorError[role=alert]:visible');
    assert.match(await advanced.innerText(), /20% Puck/);
    p.writeStatus = 0;
    const refreshed = p.waitForResponse(r => r.url().endsWith('/api/announcer'));
    await p.click('#acSaveDefault');
    await refreshed;
    const saves = p.writes.filter(r => r.url().endsWith('/announcer/settings'));
    assert.equal(saves.length, 2);
    assert.deepEqual(saves[1].postDataJSON(), { preferredVoiceIdentifier: 'kokoro:af_nicole+am_puck@20~95' });
  });

  test('Announcer previews one mix and ignores legacy channel and member choices ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440, engine ? 'dark' : 'light');
    await p.goto('/#commands');
    await overrideRead(p, '/api/announcer', data => {
      data.preferredVoiceIdentifier = '';
      data.automaticVoiceIdentifier = 'kokoro:af_heart';
      data.installedVoices.push({ id: 'kokoro:af_heart', name: 'Heart (Kokoro · US)' },
        { id: 'kokoro:am_puck', name: 'Puck (Kokoro · US)' },
        { id: 'kokoro:bf_lily', name: 'Lily (Kokoro · UK)' },
        { id: 'kokoro:bm_lewis', name: 'Lewis (Kokoro · UK)' });
      data.configs[0].memberVoices = { '999': 'kokoro:bm_lewis~90' };
    });
    await p.goto('/#announcer');
    await p.click('#announcerDefaultVoice');
    assert.equal(await p.locator('#acVoiceMember').count(), 0);
    const voice = p.locator('#acPreferredVoice');
    assert.equal(await voice.locator('optgroup').count(), 5);
    assert.ok(await p.isHidden('#acBlendWeight'));
    await voice.selectOption('kokoro:bf_lily');
    assert.match(await voice.locator('option:checked').innerText(), /Lily/);
    await p.fill('#acPreviewText', 'Here we go!');
    assert.ok(await p.isHidden('#acBlendVoice'));
    await p.locator('#acVoiceAdvanced summary').press('Enter');
    await p.waitForSelector('#acBlendVoice:visible');
    await p.focus('#acBlendVoice');
    await p.selectOption('#acBlendVoice', 'kokoro:am_puck');
    assert.equal(await p.locator('#acBlendVoice:focus').count(), 1);
    const blend = p.getByRole('slider', { name: 'Blend', exact: true });
    assert.equal(await blend.inputValue(), '50');
    await blend.press('Home');
    assert.equal(await blend.inputValue(), '10');
    await blend.press('End');
    assert.equal(await blend.inputValue(), '90');
    await blend.press('Home');
    await blend.press('ArrowRight');
    await blend.press('ArrowRight');
    assert.equal(await p.locator('#acBlendWeight:focus').count(), 1);
    assert.equal(await blend.getAttribute('aria-valuetext'), '70% Lily + 30% Puck');
    assert.equal(p.writes.length, 0);
    await p.selectOption('#acVoiceSpeed', '115');
    const mix = 'kokoro:bf_lily+am_puck@30~115';
    const preview = p.waitForResponse(r => r.url().endsWith('/announcer/voice-preview'));
    await p.click('#acPreviewVoice');
    await preview;
    assert.deepEqual(p.writes[0].postDataJSON(), { voiceID: mix, text: 'Here we go!' });
    await p.locator('#acVoiceAdvanced summary').click();
    await p.locator('#acVoiceAdvanced summary').click();
    assert.equal(await p.inputValue('#acBlendWeight'), '30');
    assert.ok(await p.isVisible('#acBlendWeight'));
    assert.match(await p.innerText('#acMixSummary'), /70% Lily.*30% Puck.*115%/);
    assert.equal(await p.inputValue('#acPreviewText'), 'Here we go!');
    // The enabled switch intentionally extends into the modal padding. Check
    // the actual scroll container and every voice field against its own row.
    assert.ok(await voice.evaluate(el => {
      const modal = el.closest('.modal-body');
      return modal.scrollWidth === modal.clientWidth &&
        [...el.closest('.automation-editor-section').querySelectorAll('[aria-describedby=acVoiceNote]')].every(field => {
          const row = field.closest('.automation-editor-row').getBoundingClientRect();
          const rect = field.getBoundingClientRect();
          return rect.width > 0 && rect.left >= row.left && rect.right <= row.right + 1;
        });
    }));
    p.writeStatus = 503;
    await p.click('#acSaveDefault');
    await p.waitForSelector('#editorError[role=alert]:visible');
    assert.equal(await p.inputValue('#acVoiceSpeed'), '115');
    p.writeStatus = 0;
    const afterRetry = p.waitForResponse(r => r.url().endsWith('/api/announcer'));
    await p.click('#acSaveDefault');
    assert.ok((await afterRetry).ok());
    await p.waitForSelector('#acSaveDefault', { state: 'hidden' });
    assert.deepEqual(p.writes.at(-1).postDataJSON(), { preferredVoiceIdentifier: mix });
  });

  test('Announcer keeps its shared Kokoro selection across unavailable nodes and refused writes ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    for (const installed of [true, false]) {
      const p = await open(installed ? 641 : 390, installed ? 'light' : 'dark');
      await p.goto('/#commands');
      await overrideRead(p, '/api/announcer', data => {
        data.preferredVoiceIdentifier = installed ? '' : 'kokoro:bm_george';
        data.configs[0].preferredVoiceIdentifier = 'kokoro:am_puck';
        if (installed) {
          data.automaticVoiceIdentifier = 'kokoro:af_heart';
          data.installedVoices.push({ id: 'kokoro:af_heart', name: 'Heart (Kokoro · US)' },
            { id: 'kokoro:bm_george', name: 'George (Kokoro · UK)' });
        }
      });
      await p.goto('/#announcer');
      await p.click('#announcerDefaultVoice');
      const picker = p.locator('#acPreferredVoice');
      if (installed) {
        assert.match(await picker.locator('option:checked').innerText(), /Auto.*Heart/);
        await picker.selectOption('kokoro:bm_george');
        assert.match(await p.innerText('#acVoiceNote'), /runs locally/);
      } else {
        assert.match(await p.innerText('#acVoiceNote'), /unavailable/);
        assert.ok(await p.isDisabled('#acPreviewVoice'));
      }
      p.writeStatus = 503;
      await p.click('#acSaveDefault');
      await p.waitForSelector('#editorError[role=alert]:visible');
      assert.equal(await picker.inputValue(), 'kokoro:bm_george');
      p.writeStatus = 0;
      const refreshed = p.waitForResponse(response => new URL(response.url()).pathname === '/api/announcer');
      await p.click('#acSaveDefault');
      await refreshed;
      await p.waitForSelector('#acSaveDefault', { state: 'hidden' });
      assert.equal(p.writes.at(-1).postDataJSON().preferredVoiceIdentifier, 'kokoro:bm_george');
      await p.close();
    }
  });

  test('Healthy Overview keeps quiet-feed notes in diagnostics and shows stale data honestly ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(320, 'dark');
    await p.goto('/#commands');
    await overrideRead(p, '/api/overview', data => {
      data.activeVoice = [];
      data.health.state = 'healthy';
      data.health.attention = [{ id: 'event-flow-quiet', title: 'Runtime feed quiet', detail: 'No recent events.', severity: 'info' }];
    });
    await overrideRead(p, '/api/patchy', data => { data.targets = []; });
    await overrideRead(p, '/api/sweep', data => { data.recentReports = []; });
    await p.goto('/#overview');
    await p.reload({ waitUntil: 'networkidle' });
    await p.waitForSelector('#opsOverall[data-state=healthy]');
    assert.ok(await p.isHidden('#overviewAlerts'));
    assert.match(await p.innerText('#activeVoiceList'), /All quiet/);
    assert.match(await p.innerText('#opsConnection'), /Discord connected · 42 ms · Independent/);
    await p.click('#opsDiagnostics summary');
    assert.match(await p.innerText('#opsNotes'), /Runtime feed quiet/);
    await p.route('**/api/overview', route => route.fulfill({ status: 503, json: {} }));
    await p.evaluate(() => loadOverview().catch(() => {}));
    assert.ok(await p.isHidden('#opsConnection'));
    assert.match(await p.innerText('#opsOverallTitle'), /Status unverified/);
    assert.equal(p.writes.length, 0);
  });

  test('Overview prioritises issues, keeps weekly details open and confirms voice actions ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    await p.goto('/#overview');
    await p.waitForSelector('#opsAttentionInline [data-review-view=patchy]');
    await p.waitForSelector('#weeklyMetrics .weekly-spark');
    assert.deepEqual(await p.locator('#overviewView > :is(#overviewAlerts,#overviewLiveRow,#overviewTopRow,#opsPanel)').evaluateAll(nodes => nodes.map(n => n.id)),
      ['overviewAlerts', 'overviewLiveRow', 'overviewTopRow', 'opsPanel']);
    assert.equal(await p.locator('.ops-attention').first().getAttribute('data-state'), 'critical');
    assert.equal(await p.isVisible('#opsTiles'), false);
    assert.match(await p.innerText('#homeVitals'), /commands this session/);
    assert.match(await p.innerText('#homeVitals'), /recordings in 24h/);
    assert.equal(await p.locator('.weekly-spark').count(), 3);
    await p.click('#weeklyToggle');
    await overrideRead(p, '/api/analytics?period=7d', data => {
      data.period.buckets[0].recordings += 10;
      data.period.totals.previousRecordings = 0;
    });
    await p.focus('[data-weekly-view=recordings]');
    await p.evaluate(() => loadOverviewUsage());
    assert.equal(await p.locator('[data-weekly-view=recordings]:focus').count(), 1);
    assert.equal(await p.locator('#weeklyDaily tbody tr:visible').count(), 7);
    assert.equal(await p.innerText('[data-weekly-view=recordings] .weekly-value'), '20');
    assert.match(await p.innerText('[data-weekly-view=recordings] .weekly-detail'), /New this week/);
    assert.equal(await p.innerText('#weeklyDaily tbody tr:first-child td:last-child'), '11');
    await p.click('#weeklyToggle');
    assert.equal(await p.isVisible('#weeklyDaily'), false);
    await p.locator('.vc-member').first().click();
    await p.click('#voiceDisconnect');
    await p.waitForSelector('#modalFooter [data-action=hideModal]:focus');
    await p.keyboard.press('Enter');
    await p.waitForSelector('#modalOverlay.active', { state: 'hidden' });
    assert.equal(p.writes.length, 0);
    await p.click('#opsAttentionInline [data-review-view=activity]');
    await p.waitForSelector('#activityView .filter-chip[data-activity-filter=errors][aria-pressed=true]');
  });

  test('H01 rank resolutions explain consequences and require explicit approval ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.goto('/#commands');
    await overrideRead(p, '/api/gametracker', data => {
      data.pendingRankDeliveries = [{ nonce: 'fixture', channelID: 'fixture-channel', players: ['Test Player'], payload: '{}' }];
    });
    await p.goto('/#gametracker');
    for (const [resolution, wording] of [['discard', /re-evaluate/], ['missing', /duplicate/], ['delivered', /not be posted/]]) {
      await p.click('[data-rank-review]');
      const action = '[data-resolution=' + resolution + ']';
      for (const key of ['Escape', 'Enter']) {
        await p.click(action);
        await p.waitForSelector('#confirmOverlay.active');
        await p.waitForSelector('#confirmTitle:visible');
        assert.ok(await p.textContent('#confirmTitle'));
        assert.match(await p.innerText('#confirmMessage'), wording);
        assert.equal(await p.locator('#confirmCancel:focus').count(), 1);
        await p.keyboard.press(key);
        await p.waitForSelector('#confirmOverlay.active', { state: 'hidden' });
      }
      const writes = () => p.writes.filter(r => r.url().endsWith('/gametracker/update'));
      assert.equal(writes().length, ['discard','missing','delivered'].indexOf(resolution));
      const n = writes().length;
      await p.click(action);
      const refreshed = p.waitForResponse(r => r.url().endsWith('/api/gametracker'));
      await p.click('#confirmOK');
      await refreshed;
      await p.waitForSelector('#modalOverlay.active', { state: 'hidden' });
      assert.equal(writes().length, n + 1);
      assert.deepEqual(writes().at(-1).postDataJSON(), { action: 'resolveRankDelivery', deliveryNonce: 'fixture', deliveryResolution: resolution });
    }
  });

  test('H02 history dismisses a Vault action, draft and nested confirmation ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.goto('/#commands');
    await p.waitForSelector('#cmdMaster');
    for (const view of ['expressions', 'automations']) {
      await p.goto('/#' + view);
      if (view === 'expressions') {
        await p.click('[data-subtab=vault]');
        await p.click('#exprSelectAll');
        await p.click('[data-bulk=deleteVault]');
        await p.waitForSelector('#confirmDestructive');
      } else {
        await p.locator('#automationsRules .ub-item-main').first().click();
        await p.fill('#autoName', 'Unsaved');
        await p.click('#automationEditorDelete');
        await p.waitForSelector('#confirmOverlay.active');
      }
      await p.goBack();
      await p.waitForSelector('#commandsView h1:focus');
      assert.equal(await p.locator('.modal-overlay.active, #confirmDestructive, #autoName').count(), 0);
      await p.goForward();
      await p.waitForSelector('#' + view + 'View h1:visible');
      assert.equal(await p.locator('.modal-overlay.active').count(), 0);
      await p.goBack();
      await p.waitForSelector('#commandsView h1:focus');
    }
    assert.equal(p.writes.filter(r => /expressions\/action|automations\/delete/.test(r.url())).length, 0);
  });

  test('H03 refused deletes preserve each editor and allow a deliberate retry ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    p.writeStatus = 503;
    for (const [view, prefix, edit] of [
      ['automations', 'automation', '#automationsRules .ub-item-main'],
      ['patchy', 'patchy', '[data-patchy-edit]'], ['sweep', 'sweep'], ['announcer', 'announcer'],
      ['wikibridge', 'wiki'], ['gametracker', 'gt', '[data-player-edit]']
    ]) {
      await p.goto('/#' + view);
      await p.locator(edit || '#' + view + 'View .ub-item-main').first().click();
      const button = '#' + prefix + 'EditorDelete';
      const n = p.writes.length;
      await p.click(button);
      await p.click('#confirmOK');
      await p.waitForSelector('#editorError[role=alert]:visible');
      assert.match(await p.textContent('#editorError'), /Fixture refused/);
      assert.equal(p.writes.length, n + 1, view);
      assert.ok(await p.isEnabled(button));
      await p.keyboard.press('Escape');
    }
  });

  test('H02 H03 pending delete cannot repeat or close a newer editor ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open();
    await p.goto('/#gametracker');
    await p.waitForSelector('[data-player-edit]');
    await p.goto('/#automations');
    const gate = Promise.withResolvers();
    let count = 0;
    await p.route(new URL('/api/automations/delete', p.url()).href, async route => {
      count++;
      await gate.promise;
      await route.fulfill({ json: { ok: true } });
    });
    await p.locator('#automationsRules .ub-item-main').first().click();
    await p.click('#automationEditorDelete');
    await p.click('#confirmOK');
    await p.waitForSelector('#automationEditorDelete:disabled');
    await p.goBack();
    await p.locator('[data-player-edit]').first().click();
    const read = p.waitForResponse(r => r.url().includes('/api/automations?category=automation'));
    gate.resolve();
    await read;
    assert.equal(count, 1);
    assert.ok(await p.isVisible('#gtEditorSave'));
  });

  test('H03 accepted delete with a failed refresh retries only GET ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open();
    for (const [view, prefix, attribute, endpoint, host] of [
      ['automations', 'automation', 'rule', 'automations?category=automation', 'automationsRules'],
      ['gametracker', 'gt', 'player', 'gametracker', 'gametrackerPlayers'],
      ['announcer', 'announcer', 'config', 'announcer', 'announcerConfigsList'],
      ['sweep', 'sweep', 'policy', 'sweep', 'sweepRulesList'],
      ['patchy', 'patchy', 'patchy', 'patchy', 'patchyTargets'],
      ['wikibridge', 'wiki', 'wiki', 'wikibridge', 'wikiSources']
    ]) {
      await p.goto('/#' + view);
      const rows = p.locator('#' + host + ' [data-' + attribute + '-id]');
      await rows.first().locator('.ub-item-main').first().click();
      const count = await rows.count();
      const url = new URL('/api/' + endpoint, p.url()).href;
      await p.route(url, r => r.fulfill({ status: 503, json: {} }), { times: 1 });
      const before = p.writes.length;
      const button = '#' + prefix + 'EditorDelete';
      await p.click(button);
      await p.click('#confirmOK');
      const notice = '#' + host + 'ReadNotice';
      await p.waitForSelector(notice + ' button');
      await p.waitForSelector(button, { state: 'hidden' });
      assert.equal(await p.isVisible(button), false, view);
      assert.equal(await rows.count(), count - 1, view);
      await p.click(notice + ' button');
      await p.waitForSelector(notice, { state: 'detached' });
      assert.equal(p.writes.length, before + 1, view);
    }
  });

  test('H04 All reflects saved, created and deleted rules with filters intact ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open();
    await p.goto('/#automations');
    await p.waitForSelector('#automationsRules .ub-item-main');
    await p.click('#hub-all');
    await p.selectOption('#autoAllType', 'rules');
    await p.fill('#autoAllSearch', 'voice');
    await overrideRead(p, '/api/automations?category=automation', data => {
      const rules = new Map(data.rules.map(r => [r.id, r]));
      for (const req of p.writes) {
        const { rule, id } = req.postDataJSON();
        if (rule) rules.set(rule.id, rule);
        if (id) rules.delete(id);
      }
      data.rules = [...rules.values()];
    });
    const rows = p.locator('[data-auto-all-open]');
    const count = await rows.count();
    await rows.first().click();
    await p.fill('#autoName', 'Updated voice rule');
    await p.click('#automationEditorSave');
    const renamed = rows.filter({ hasText: 'Updated voice rule' });
    await renamed.waitFor();
    await p.waitForSelector('#automationsAllContentReadNotice', { state: 'detached' });
    await renamed.click();
    assert.equal(await p.inputValue('#autoName'), 'Updated voice rule');
    await p.keyboard.press('Escape');
    await p.click('#autoActionNewRule');
    await p.click('[data-blank-rule]');
    await p.fill('#autoName', 'Extra voice rule');
    await p.click('#automationEditorSave');
    const extra = rows.filter({ hasText: 'Extra voice rule' });
    await extra.waitFor();
    await p.waitForSelector('#automationsAllContentReadNotice', { state: 'detached' });
    assert.equal(await rows.count(), count + 1);
    await extra.click();
    await p.click('#automationEditorDelete');
    await p.click('#confirmOK');
    await extra.waitFor({ state: 'detached' });
    await p.waitForSelector('#automationsAllContentReadNotice', { state: 'detached' });
    assert.equal(await rows.count(), count);
    assert.equal(await p.inputValue('#autoAllSearch'), 'voice');
    assert.equal(await p.inputValue('#autoAllType'), 'rules');
  });

  test('H05 Analytics ignores a late response and retries a refused period ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open();
    await p.goto('/#analytics');
    await p.waitForSelector('#analyticsPulse .an-stat');
    await p.waitForLoadState('networkidle');
    const url = new URL('/api/analytics?period=30d', p.url()).href;
    const started = Promise.withResolvers(), gate = Promise.withResolvers();
    await p.route(url, async r => {
      const response = await r.fetch();
      started.resolve();
      await gate.promise;
      await r.fulfill({ response });
    }, { times: 1 });
    await p.click('[data-period="30d"]');
    await started.promise;
    await p.click('[data-period="365d"]');
    await p.waitForSelector('[data-period="365d"].active');
    gate.resolve();
    await p.waitForLoadState('networkidle');
    const check = async (period, label) => {
      assert.equal(await p.getAttribute('#analyticsPeriod [aria-pressed=true]', 'data-period'), period);
      assert.match(await p.locator('#analyticsPulse .an-stat-detail').first().innerText(), label);
      assert.equal(await p.evaluate(() => localStorage.getItem('swiftbot.analytics.period')), period);
      assert.equal(await p.evaluate(() => window.dashboardAnalytics.period.period), period);
      assert.ok(await p.isVisible('#analyticsBody .an-chart'));
    };
    await check('365d', /12 months/);
    await p.route(url, r => r.fulfill({ status: 503, json: {} }), { times: 1 });
    await p.click('[data-period="30d"]');
    await p.waitForSelector('#analyticsPulseReadNotice button');
    await check('365d', /12 months/);
    await p.click('#analyticsPulseReadNotice button');
    await p.waitForSelector('[data-period="30d"].active');
    await check('30d', /30 days/);
  });

  test('H06 Rewind and Replay settle on failure, empty history and navigation ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.goto('/#commands');
    await p.waitForSelector('#cmdMaster');
    let attempts = 0, archive = 0;
    await p.route(new URL('/api/rewind', p.url()).href, r => ++archive === 1
      ? r.fulfill({ status: 503, json: {} }) : r.fallback());
    await p.route(new URL('/api/rewind/replay', p.url()).href + '?*', r => {
      attempts++;
      return attempts === 1 ? r.fulfill({ status: 503, json: {} }) : r.fulfill({ status: 200, body: 'null' });
    });
    await p.goto('/#rewind');
    const retry = '#rewindBodyReadNotice button';
    await p.waitForSelector(retry);
    assert.doesNotMatch(await p.innerText('#rewindBody'), /Loading/);
    await p.click(retry);
    await p.waitForFunction(() => document.getElementById('rewindBodyReadNotice')?.textContent.includes('Replay'));
    await p.waitForLoadState('networkidle');
    assert.deepEqual([archive, attempts], [2, 1]);
    await p.click(retry);
    await p.getByText('No Replay available yet.').waitFor();
    await p.waitForLoadState('networkidle');
    assert.deepEqual([archive, attempts], [2, 2]);
    await p.goto('/#commands');
    const started = Promise.withResolvers(), gate = Promise.withResolvers();
    await p.route(new URL('/api/rewind/recaps', p.url()).href, async r => {
      started.resolve();
      await gate.promise;
      await r.fulfill({ json: { guilds: [{ id: 'test' }] } });
    });
    await p.goto('/#rewind');
    await started.promise;
    await p.goBack();
    await p.waitForSelector('#commandsView h1:visible');
    gate.resolve();
    await p.waitForLoadState('networkidle');
    assert.equal(attempts, 2);
  });

  test('Integrations checks a draft reel server and pairs a new channel on save ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.goto('/#integrations');
    await p.click('#configureHighlighter');
    const server = 'http://192.168.1.10:8798';
    const replyServer = 'https://replies.example';
    const key = 'hl_bot_' + 'a'.repeat(64);
    await p.fill('#hlJobs', server);
    await p.fill('#hlReply', replyServer);
    assert.equal(await p.getAttribute('#hlKey', 'type'), 'password');
    await p.locator('#hlKey').pressSequentially(key);
    await p.check('#hl-syncReplies');
    await p.check('#hl-nearbyReplies');
    await p.click('[data-hl="check"]');
    await p.waitForSelector('#saveHighlighter:enabled');
    const check = p.writes[0].postDataJSON();
    assert.equal(check.action, 'check');
    assert.equal(check.connection.server, server);
    assert.ok(!JSON.stringify(check).includes(key));
    p.writeStatus = 400;
    await p.click('#saveHighlighter');
    await p.waitForSelector('#editorError');
    assert.equal(await p.inputValue('#hlKey'), key);
    assert.equal(await p.inputValue('#hlReply'), replyServer);
    p.writeStatus = 0;
    await p.click('#saveHighlighter');
    await p.waitForSelector('#modalOverlay', { state: 'hidden' });
    assert.equal(await p.inputValue('#hlKey'), '');
    const saved = p.writes.at(-1).postDataJSON();
    assert.deepEqual(saved.connection, { server, replyServer });
    assert.equal(saved.replyKey, key);
    assert.equal(saved.settings.syncReplies, true);
    assert.equal(saved.settings.nearbyReplies, true);
    assert.equal(saved.currentConnection.server, 'http://127.0.0.1:8797');
  });

  test('Integrations keeps SwiftMiner read-only and binds Highlighter sync to its paired channel ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    await p.goto('/#settings');
    await p.locator('[data-settings-link="integrations"]').click();
    await p.waitForSelector('#configureHighlighter');
    assert.equal(new URL(p.url()).hash, '#integrations');
    assert.equal(await p.locator('#setSwiftMinerEnabled, #settingsView #setHighlighterReplies').count(), 0);
    const panels = p.locator('#integrationsPanels');
    for (const [theme, variant] of [['light', 'Default'], ['dark', 'Dark']]) {
      await p.emulateMedia({ colorScheme: theme });
      for (const [app, filename, size] of [
        ['SwiftMiner', 'SwiftMiner-' + variant + '.png', 152], ['Highlighter', 'Highlighter-' + variant + '.png', 96],
        ['Emoji.gg', 'EmojiGGLogo.svg'], ['MyInstants', 'MyInstantsLogo.png', 96]
      ]) {
        const logo = panels.locator('[data-companion="' + app + '"]');
        const loaded = await logo.evaluate(async element => {
          const image = new Image();
          image.src = getComputedStyle(element).backgroundImage.slice(5, -2);
          await image.decode();
          return [new URL(image.src).pathname, image.naturalWidth];
        });
        assert.equal(loaded[0], '/assets/' + filename);
        if (size) assert.equal(loaded[1], size);
      }
    }
    for (const name of ['SwiftMiner', 'Emoji.gg', 'MyInstants']) {
      const row = panels.locator('.ub-row').filter({ hasText: name });
      const gear = row.locator('summary');
      const description = row.locator('details .ub-row-desc');
      if (name !== 'SwiftMiner') {
        assert.equal((await row.locator('.ub-row-text').innerText()).trim(), name);
        assert.equal(await description.isVisible(), false);
        await gear.click();
        await description.waitFor();
        assert.match(await description.innerText(), name === 'Emoji.gg' ? /Custom emoji/ : /Soundboard clips/);
      }
      assert.match(await row.innerText(), /Managed on Mac/);
      assert.equal(await row.locator('button, input, select').count(), 0);
      if (name !== 'SwiftMiner') {
        await gear.click();
        await description.waitFor({ state: 'hidden' });
      }
    }
    await p.click('#configureHighlighter');
    assert.equal(await p.isDisabled('#hl-syncReplies'), true);
    await p.selectOption('#hlServer', '1002');
    const picker = p.locator('#hlChannelHost input');
    await picker.fill('ci-alerts');
    await picker.press('Enter');
    assert.equal(await p.inputValue('#hlChannel'), 't201');
    await p.click('#modalFooter [data-action="hideModal"]');
    assert.equal(p.writes.length, 0);
    await overrideRead(p, '/api/integrations', data => {
      data.paired = true;
      data.highlighter.announcing = true;
      data.lastReplySync = '2026-12-14T07:25:00Z';
      data.lastMinerContact = '2026-12-14T07:27:00Z';
      data.issues = ['Reply sync failed. Check the pairing key.'];
      data.swiftMiner = { paired: true, enabled: true };
    });
    await p.reload();
    await p.waitForSelector('#configureHighlighter');
    assert.match(await panels.innerText(), /Reel announcements/);
    assert.match(await panels.innerText(), /Last successful reply sync · 14 Dec/);
    assert.match(await panels.innerText(), /Last contact · 14 Dec/);
    assert.match(await panels.innerText(), /Reply sync failed. Check the pairing key./);
    assert.equal(await panels.locator('[data-op-status="degraded"]').count(), 1);
    assert.match(await panels.locator('.ub-row').filter({ hasText: 'SwiftMiner' }).innerText(), /Connected/);
    await p.click('#configureHighlighter');
    await p.click('[data-hl="reel"]');
    await p.click('#confirmCancel');
    assert.equal(p.writes.length, 0);
    await p.check('#hl-syncReplies');
    await p.check('#hl-replyCredit');
    await p.selectOption('#hlServer', '1002');
    assert.equal(await p.isDisabled('#hl-syncReplies'), true);
    await p.selectOption('#hlServer', '1001');
    p.writeStatus = 400;
    await p.click('#saveHighlighter');
    await p.waitForSelector('#editorError');
    assert.equal(await p.isChecked('#hl-replyCredit'), true);
    p.writeStatus = 0;
    const refreshed = p.waitForResponse(res => res.request().method() === 'GET' && res.url().endsWith('/api/integrations'));
    await p.click('#saveHighlighter');
    await refreshed;
    assert.equal(p.writes.length, 2);
    const write = p.writes.at(-1);
    assert.equal(new URL(write.url()).pathname, '/api/integrations/highlighter');
    const { action, current, settings } = write.postDataJSON();
    assert.equal(action, 'save');
    assert.equal(current.channelID, 't101');
    assert.deepEqual(settings, { ...current, syncReplies: true, replyCredit: true });
  });

  test('Integration gears expose settings and read-only details across refresh ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    await p.clock.install({ time: Date.parse('2026-12-14T07:30:00Z') });
    await p.goto('/components');
    await overrideRead(p, '/api/integrations', data => {
      data.highlighter.quotes = true;
      data.swiftMiner = { paired: true, enabled: true };
      data.lastMinerContact = '2026-12-14T07:27:00Z';
    });
    await p.goto('/#integrations');
    const panels = p.locator('#integrationsPanels');
    const highlighter = panels.getByRole('button', { name: 'Highlighter settings' });
    await highlighter.waitFor();
    const minerNotes = panels.locator('.ub-row').filter({ hasText: 'SwiftMiner' }).locator('.ub-row-text .ub-row-desc');
    assert.equal(await minerNotes.count(), 1);
    assert.match(await minerNotes.innerText(), /^Last contact · 14 Dec/);
    assert.equal(await panels.locator('.icon-btn svg').count(), 4);
    for (const width of [320, 375, 390, 640, 641, 1440]) {
      await p.setViewportSize({ width, height: 940 });
      const rows = await panels.locator('.ub-row').evaluateAll(items => items.map(row => {
        const gear = row.querySelector('.icon-btn').getBoundingClientRect();
        const badge = row.querySelector('.op-status-badge').getBoundingClientRect();
        const title = row.querySelector('.ub-row-title').getBoundingClientRect();
        const center = rect => rect.y + rect.height / 2;
        return { x: gear.x, gap: badge.left - gear.right, statusOffset: center(gear) - center(badge),
          titleOffset: center(gear) - center(title), space: gear.left - title.right };
      }));
      assert.ok(rows.every(row => Math.abs(row.x - rows[0].x) < 1), 'Aligned gears at ' + width);
      assert.ok(rows.every(row => row.space >= 0 && row.gap >= 0 && Math.abs(row.statusOffset) < 1));
      assert.ok(Math.min(...rows.map(row => row.gap)) <= 8, 'No empty space reserved for longer statuses');
      if (width <= 640) assert.ok(rows.every(row => Math.abs(row.titleOffset) < 1), 'Single heading line at ' + width);
      assert.ok(await panels.evaluate(el => el.scrollWidth <= el.clientWidth));
    }
    await highlighter.press('Enter');
    await p.waitForSelector('#hlJobs:visible');
    await p.keyboard.press('Escape');
    for (const [name, text] of [['SwiftMiner', /relays events/], ['Emoji.gg', /check succeeded/], ['MyInstants', /No connection check yet/]]) {
      const gear = panels.locator('summary[aria-label="' + name + ' details"]');
      const description = gear.locator('+ .ub-row-desc');
      await gear.press('Enter');
      await description.waitFor();
      assert.match(await description.innerText(), text);
      assert.ok(await gear.evaluate(el => getComputedStyle(el).outlineStyle !== 'none'));
      for (const width of [320, 1440]) {
        await p.setViewportSize({ width, height: 940 });
        const aligned = await description.evaluate(el => {
          const text = el.getBoundingClientRect();
          const row = el.closest('.ub-row');
          const title = row.querySelector('.ub-row-title').getBoundingClientRect();
          const badge = row.querySelector('.op-status-badge').getBoundingClientRect();
          return Math.abs(text.left - title.left) < 1 && Math.abs(text.right - badge.right) < 1 && text.top >= badge.bottom;
        });
        assert.ok(aligned, name + ' details span the row below its status at ' + width);
      }
      const response = p.waitForResponse(r => new URL(r.url()).pathname === '/api/integrations');
      await p.clock.fastForward(15000);
      await response;
      await p.waitForSelector('#refreshIntegrations:enabled');
      assert.ok(await description.isVisible());
      assert.ok(await gear.evaluate(el => document.activeElement === el));
      await gear.press('Space');
      await description.waitFor({ state: 'hidden' });
    }
    assert.equal(p.writes.length, 0);
  });

  test('Integrations shows Highlighter connected after its first answered check ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    await p.goto('/#overview');
    let connected;
    await overrideRead(p, '/api/integrations', data => {
      data.paired = true;
      Object.assign(data.highlighter, { quotes: true, syncReplies: true });
      if (connected) data.connected = true;
    });
    await p.goto('/#integrations');
    const row = p.locator('#integrationsPanels .ub-row').filter({ has: p.locator('#configureHighlighter') });
    await row.waitFor();
    assert.equal((await row.locator('.op-status-badge').innerText()).trim(), 'Enabled');
    assert.match(await row.innerText(), /Quote export · Reply sync, coaching and commands/);
    connected = true;
    await p.click('#refreshIntegrations');
    await row.locator('[data-op-status="healthy"]').waitFor();
    assert.equal((await row.locator('.op-status-badge').innerText()).trim(), 'Connected');
    assert.equal(await row.locator('.ub-row-desc').count(), 0, 'Connected without a sync time needs no description');
    for (const width of [390, 1440]) {
      await p.setViewportSize({ width, height: 940 });
      const configure = await p.locator('#configureHighlighter').boundingBox();
      const badges = await p.locator('#integrationsPanels .op-status-badge').evaluateAll(items =>
        items.map(item => item.getBoundingClientRect()).map(({ left, right }) => ({ left, right })));
      assert.ok(configure.x + configure.width <= badges[0].left, 'Configure sits left of the status at ' + width);
      for (const badge of badges) assert.ok(Math.abs(badge.right - badges[0].right) < 1, 'Statuses share one edge at ' + width);
    }
  });

  test('Highlighter follows recovery while Integrations is visible and pauses for edits ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.clock.install({ time: Date.parse('2026-12-14T07:30:00Z') });
    await p.goto('/components');
    let reads = 0;
    await overrideRead(p, '/api/integrations', data => {
      data.highlighter.quotes = true;
      data.issues = [];
      if (++reads > 1) data.connected = true;
      if (reads === 3) data.issues.push('Discord delivery failed.');
    });
    await p.goto('/#integrations');
    const row = p.locator('#integrationsPanels .ub-row').filter({ has: p.locator('#configureHighlighter') });
    await row.getByText('Enabled', { exact: true }).waitFor();
    await p.focus('#configureHighlighter');
    await p.clock.fastForward(15000);
    await row.getByText('Connected', { exact: true }).waitFor();
    assert.equal(await p.evaluate(() => document.activeElement.id), 'configureHighlighter');
    await p.keyboard.press('Enter');
    await p.fill('#hlJobs', 'http://127.0.0.1:8888');
    await p.clock.fastForward(30000);
    assert.equal(await p.inputValue('#hlJobs'), 'http://127.0.0.1:8888');
    assert.equal(reads, 2);
    await p.keyboard.press('Escape');
    await p.clock.fastForward(15000);
    await row.getByText('Discord delivery failed.').waitFor();
    await row.locator('[data-op-status="degraded"]').waitFor();
    await p.clock.fastForward(15000);
    await row.getByText('Connected', { exact: true }).waitFor();
    await p.goto('/#settings');
    await p.waitForSelector('#settingsPanels .ub-row');
    assert.equal(await p.evaluate(() => SwiftBotLifecycle.activeTimerCount('integrations')), 0);
    assert.equal(p.writes.length, 0);
  });

  test('Integrations confirms Highlighter actions and retries only reads after an accepted edit ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(1440);
    let failRead = false;
    await p.route('**/api/integrations', async route => {
      if (failRead) return route.fulfill({ status: 503, json: { error: 'unavailable' } });
      const response = await route.fetch();
      const json = await response.json();
      json.paired = true;
      await route.fulfill({ response, json });
    });
    await p.goto('/#integrations');
    await p.click('#configureHighlighter');
    await p.click('[data-hl="status"]');
    await p.waitForSelector('[data-hl="scan"]:enabled');
    await p.click('[data-hl="scan"]');
    await p.click('#confirmOK');
    await p.waitForSelector('#saveHighlighter:enabled');
    assert.deepEqual(p.writes.map(req => req.postDataJSON().action), ['status', 'scan']);
    await p.check('#hl-quotes');
    await p.check('#hl-credit');
    failRead = true;
    await p.click('#saveHighlighter');
    const retry = p.locator('#integrationsPanelsReadNotice button');
    await retry.waitFor();
    assert.equal(await p.isVisible('#modalOverlay'), false);
    failRead = false;
    await retry.click();
    await retry.waitFor({ state: 'hidden' });
    assert.deepEqual(p.writes.map(req => req.postDataJSON().action), ['status', 'scan', 'save']);
    assert.equal(p.writes.at(-1).postDataJSON().settings.credit, true);
  });

  test('M01 sidebar, drawer, palette and history expose the destination title ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    for (const width of [1440, 390]) {
      const p = await open(width);
      await p.goto('/#settings');
      await p.waitForSelector('#setAutoStart');
      const scroll = () => p.evaluate(() => {
        const content = document.querySelector('.content');
        content.scrollTop = 1300;
        return content.scrollTop;
      });
      const top = async view => {
        await p.waitForSelector('#' + view + 'View h1:visible');
        assert.equal(await p.locator('.content > .view:not(.hidden)').count(), 1);
        assert.ok(await p.evaluate(() => {
          const rect = document.querySelector('.content > .view:not(.hidden) h1').getBoundingClientRect();
          return rect.top >= 0 && rect.bottom < innerHeight;
        }), view + ' at ' + width);
      };
      assert.ok(await scroll() > 0);
      if (width === 390) await p.click('#mobileMenu');
      await p.click('#sidebar [data-view=commands]');
      await top('commands');
      await p.goBack();
      await top('settings');
      await scroll();
      await p.keyboard.press('Control+k');
      await p.fill('#homePaletteInput', 'commands');
      await p.keyboard.press('Enter');
      await top('commands');
      await p.close();
    }
  });

  test('M02 hub tabs stay visible and All survives reload and history ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    for (const width of [320, 390]) {
      const p = await open(width);
      const check = async tab => {
        await p.waitForSelector('#hub-' + tab + '[aria-selected=true]');
        await p.waitForFunction(() => {
          const strip = document.querySelector('#automationsHubTabs');
          const bounds = strip.getBoundingClientRect();
          const active = strip.querySelector('.active').getBoundingClientRect();
          return active.right <= bounds.right + 1 && active.left >= bounds.left - 1;
        });
        assert.equal(await p.locator('.auto-tab-panel:visible').count(), 1);
      };
      await p.goto('/#events');
      await check('events');
      await p.reload();
      await check('events');
      await p.click('#hub-all');
      await check('all');
      assert.equal(new URL(p.url()).hash, '#automations/all');
      await p.reload();
      await check('all');
      await p.click('#hub-rules');
      await check('rules');
      await p.goBack();
      await check('all');
      await p.goBack();
      await check('events');
      await p.goForward();
      await check('all');
      await p.close();
    }
  });

  test('M03 editor choices and Activity chips preserve keyboard focus ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    for (const [view, edit, group] of [
      ['gametracker', '#gtStyleOpen', '[data-seg=layout]'],
      ['welcome', '[data-welcome-rule=publicGreeting] [data-welcome-edit]', '#wfFormat']
    ]) {
      await p.goto('/#' + view);
      if (view === 'gametracker') await p.click('[data-gt-mode=defaults]');
      await p.click(edit);
      const radios = p.locator(group + ' [role=radio]');
      assert.ok(await p.getAttribute(group, 'aria-label'));
      const selected = p.locator(group + ' [aria-checked=true]');
      await selected.waitFor({ state: 'visible' });
      await p.waitForLoadState('networkidle');
      await selected.focus();
      for (const key of ['ArrowRight', 'ArrowRight', 'Home', 'End']) {
        const prior = await selected.getAttribute('data-value');
        await p.keyboard.press(key);
        if (key === 'ArrowRight') assert.notEqual(await selected.getAttribute('data-value'), prior);
        assert.equal(await p.locator(group + ' [tabindex="0"]').count(), 1);
        assert.ok(await selected.evaluate(b => b === document.activeElement && b.tabIndex === 0));
      }
      await radios.first().click();
      assert.ok(await selected.evaluate(b => b === document.activeElement));
      await p.keyboard.press('Escape');
    }
    await p.goto('/#activity');
    const chip = p.locator('#activityFilters [data-activity-filter]').first();
    await chip.focus();
    const before = await chip.getAttribute('aria-pressed');
    await p.keyboard.press('Space');
    assert.notEqual(await chip.getAttribute('aria-pressed'), before);
    await p.evaluate(() => renderActivityView());
    assert.ok(await chip.evaluate(b => b === document.activeElement));
    await p.keyboard.press('Space');
    assert.equal(await chip.getAttribute('aria-pressed'), before);
  });

  test('M04 invalid inputs and refused saves retain the draft and explain recovery ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    const alerts = [];
    p.on('dialog', dialog => { alerts.push(dialog.message()); return dialog.dismiss(); });
    p.writeStatus = 503;
    for (const [view, edit, save, invalid] of [
      ['automations', '#automationsRules .ub-item-main', '#automationEditorSave', '#autoName'],
      ['gametracker', '[data-player-edit]', '#gtEditorSave', '#gtPlayerID'],
      ['wikibridge', '[data-wiki-edit]', '#wikiEditorSave', '#weName'],
      ['patchy', '[data-patchy-id^="33333333"] [data-patchy-edit]', '#patchyEditorSave', '#peGithubRepo'],
      ['sweep', '#sweepView .ub-item-main', '#sweepEditorSave', '#seInterval'],
      ['settings', '#setEditTimezones', '#tzSave', '.tz-zone'],
      ['announcer', '#announcerView .ub-item-main', '#announcerEditorSave'],
      ['welcome', '[data-welcome-rule=publicGreeting] [data-welcome-edit]', '#welcomeEditorSave']
    ]) {
      await p.goto('/#' + view);
      await p.locator(edit).first().click();
      await p.waitForSelector(save);
      if (invalid) {
        if (view === 'sweep' && !await p.isVisible(invalid)) {
          await p.locator('[name=seScheduleKind][value=interval] + span').click();
        }
        if (view === 'settings' && !await p.isVisible(invalid)) await p.click('#tzAdd');
        const field = p.locator(invalid).first();
        const value = await field.inputValue();
        const before = p.writes.length;
        await field.fill(view === 'sweep' ? '1' : view === 'settings' ? 'bad zone' : '');
        if (view === 'automations') {
          await p.click(save);
          await p.waitForSelector('#autoName[aria-invalid=true]:focus');
          assert.match(await p.innerText('#editorError'), /name/);
        } else {
          await p.waitForSelector(save + ':disabled');
          assert.ok(await p.innerText('#modalFooter [role=status]'), view);
        }
        assert.equal(p.writes.length, before);
        await field.fill(value);
      }
      await p.waitForSelector(save + ':enabled');
      const draft = () => p.locator('#modalBody input, #modalBody textarea').evaluateAll(nodes => nodes.map(n => n.value));
      const expected = await draft();
      const before = p.writes.length;
      await p.click(save);
      await p.waitForSelector('#editorError[role=alert]:visible');
      assert.match(await p.textContent('#editorError'), /Fixture refused/, view);
      assert.deepEqual(await draft(), expected, view);
      assert.equal(p.writes.length, before + 1, view);
      assert.ok(await p.isEnabled(save));
      await p.keyboard.press('Escape');
    }
    assert.deepEqual(alerts, []);
  });

  test('M04 gallery runs the production editor pending, refused and successful states ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open();
    await p.goto('/components');
    await p.click('#openEditor');
    await p.click('#sampleSave');
    await p.waitForSelector('#sampleSave:disabled[aria-busy=true]');
    assert.ok(await p.isDisabled('#sampleDelete'));
    await p.waitForSelector('#editorError');
    await p.click('#sampleSave');
    await p.waitForSelector('#modalOverlay.active', { state: 'hidden' });
    assert.equal(p.writes.length, 0);
  });

  test('M01 M02 every destination keeps one visible page and its sidebar group through Back ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.goto('/#commands');
    await p.waitForSelector('#cmdMaster');
    const routes = await p.evaluate(() => [...navigableViews()]);
    const check = async route => {
      const hub = ['automations/all', 'events', 'moderation', 'welcome'].includes(route);
      const page = hub ? 'automations' : route === 'userprefs' ? 'userPrefs' : route;
      await p.waitForFunction(route => currentRoute() === route, route);
      assert.deepEqual(await p.locator('.content > .view:not(.hidden)').evaluateAll(nodes => nodes.map(n => n.id)), [page + 'View'], route);
      if (route !== 'userprefs') {
        assert.equal(await p.getAttribute('#sidebar .nav-link[aria-current=page]', 'data-view'), page);
      }
      const title = p.locator('.content > .view:not(.hidden) h1:visible').first();
      await title.waitFor();
      assert.ok((await title.innerText()).trim(), route);
      assert.equal(await p.locator('.content').evaluate(node => node.scrollTop), 0, route);
    };
    for (const route of routes) {
      if (route === 'commands') continue;
      await p.goto('/#' + route);
      await check(route);
      await p.goBack();
      await check('commands');
    }
  });
}

function testWave() {
  const pcm = Buffer.alloc(44 + 6 * 96000);
  pcm.write('RIFF', 0);
  pcm.writeUInt32LE(pcm.length - 8, 4);
  pcm.write('WAVEfmt ', 8);
  pcm.writeUInt32LE(16, 16);
  pcm.writeUInt16LE(1, 20);
  pcm.writeUInt16LE(1, 22);
  pcm.writeUInt32LE(48000, 24);
  pcm.writeUInt32LE(96000, 28);
  pcm.writeUInt16LE(2, 32);
  pcm.writeUInt16LE(16, 34);
  pcm.write('data', 36);
  pcm.writeUInt32LE(pcm.length - 44, 40);
  for (let i = 44; i < pcm.length; i += 2) pcm.writeInt16LE(5000 * Math.sin(i / 30), i);
  return { name: 'door-bell.wav', mimeType: 'audio/wav', buffer: pcm };
}

for (const engine of [undefined, webkit]) {
  const browser = engine ? 'WebKit' : 'Chromium';
  test('Soundboard previews play, switch and stop locally ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    const wav = testWave().buffer;
    wav.fill(0, 44);
    await p.route('**/fixture-preview.wav', route => route.fulfill({ contentType: 'audio/wav', body: wav }));
    await p.route('**/api/expressions{,?*}', async route => {
      const response = await route.fetch();
      const json = await response.json();
      for (const sound of json.sounds) sound.audioURL = '/fixture-preview.wav';
      await route.fulfill({ response, json });
    });
    await p.addInitScript(() => {
      window.previews = [];
      window.Audio = class extends Audio {
        constructor(url) {
          super(url);
          window.previews.push(this);
        }
      };
    });
    await p.goto('/#expressions');
    await p.click('#expr-soundboard');
    const buttons = p.locator('#exprResults [data-expr-play]');
    for (const index of [0, 1]) {
      await buttons.nth(index).click();
      await p.waitForFunction(i => window.previews[i]?.currentTime > 0, index);
      assert.equal(await buttons.nth(index).getAttribute('aria-label'), 'Stop preview');
    }
    assert.equal(await p.evaluate(() => window.previews[0].paused), true);
    await buttons.nth(1).click();
    assert.equal(await p.evaluate(() => window.previews.every(item => item.paused)), true);
    assert.equal(await p.locator('[data-expr-play].is-playing').count(), 0);
    assert.equal(p.writes.length, 0);
  });

  test('Expressions trim, preview, refused import and explicit publish ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.goto('/#expressions');
    await p.click('#expr-soundboard');
    await p.click('#exprUpload');
    await p.setInputFiles('#exprImportFile', testWave());
    await p.waitForSelector('#exprWave');
    assert.match(await p.innerText('#exprTime'), /5\.20 s/);
    assert.equal(await p.isDisabled('#exprFadeMs'), true);
    const snap = () => p.locator('#exprWave').evaluate(canvas => canvas.toDataURL());
    const beforeFade = await snap();
    await p.click('#exprFade');
    assert.equal(await p.isDisabled('#exprFadeMs'), false);
    const fade50 = await snap();
    assert.notEqual(fade50, beforeFade, 'waveform canvas should redraw when fade is enabled');
    for (const ms of ['25', '100', '250', '500']) {
      await p.selectOption('#exprFadeMs', ms);
      assert.notEqual(await snap(), beforeFade, `fade ${ms} ms should visibly render`);
    }
    await p.click('#exprFade');
    assert.equal(await p.isDisabled('#exprFadeMs'), true);
    assert.equal(await snap(), beforeFade, 'disabling fade should restore the waveform canvas');
    await p.click('#exprFade');
    await p.selectOption('#exprFadeMs', '250');
    await p.click('#exprListen');
    await p.click('#exprListen');
    await p.fill('#exprImportName', 'Doorbell');
    assert.match(await p.innerText('#exprBoardPreview'), /Doorbell/);
    // Raw playback must still export Edited audio.
    await p.click('#exprModeOriginal');
    assert.equal(await p.getAttribute('#exprModeOriginal', 'aria-pressed'), 'true');
    p.writeStatus = 409;
    await p.click('#exprPublish');
    await p.waitForSelector('#editorError');
    assert.equal(await p.inputValue('#exprImportName'), 'Doorbell');
    assert.equal(await p.isEnabled('#exprPublish'), true);
    const payload = p.writes[0].postDataJSON();
    assert.equal(payload.kind, 'sound');
    assert.equal(Buffer.from(payload.mediaBase64, 'base64').length, 499200);
    // First exported sample should be attenuated to 0 by the 250 ms fade-in.
    assert.equal(Buffer.from(payload.mediaBase64, 'base64').readInt16LE(0), 0);
    assert.equal(p.writes.length, 1);
    p.writeStatus = 0;
    await p.route('**/api/expressions/import', route => route.fulfill({ json: { savedID: 'sound-id' } }));
    await p.click('#exprPublish');
    await p.waitForSelector('#modalOverlay.active', { state: 'detached' });
    assert.equal(p.writes.length, 2);
    assert.deepEqual(p.writes.at(-1).postDataJSON(), { action: 'restoreVaultItem', guildID: payload.guildID, id: 'sound-id' });
  });

  test('Expressions emoji editor, submissions, review and packs ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.goto('/#expressions');
    await p.click('#exprUpload');
    const file = { name: 'bell.png', mimeType: 'image/png', buffer: Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=', 'base64') };
    await p.setInputFiles('#exprImportFile', [file, file]);
    await p.waitForSelector('#exprCrop');
    await p.click('#exprSkip');
    await p.waitForSelector('#exprTiny');
    await p.click('#exprImportSave');
    await p.waitForSelector('#expr-vault[aria-selected=true]');
    assert.match(p.writes[0].postDataJSON().mediaBase64, /^iVBOR/);
    await p.click('#expr-collections');
    await p.click('[data-pack="col-finals"]');
    await p.fill('#exprWhen', '2027-12-01T12:00');
    await p.click('#exprSendPack');
    await p.click('#confirmCancel');
    assert.equal(p.writes.length, 1);
    await p.keyboard.press('Escape');
    await p.click('#expr-submissions');
    await p.click('#exprPolicy');
    await p.fill('#exprLimit', '5');
    await p.click('#exprPolicySave');
    await p.waitForSelector('#modalOverlay.active', { state: 'detached' });
    assert.equal(p.writes.at(-1).postDataJSON().policy.dailyLimit, 5);
    await p.click('[data-reject]');
    await p.click('#modalFooter [data-action=hideModal]');
    await p.click('[data-review]');
    await p.waitForSelector('#exprTiny');
    await p.fill('#exprImportName', 'edited_bell');
    await p.click('#exprImportSave');
    await p.waitForSelector('#modalOverlay.active', { state: 'detached' });
    assert.equal(p.writes.at(-1).postDataJSON().action, 'approve');
    assert.equal(p.writes.length, 3);
    await p.goto('/auth/discord/login?as=member');
    await p.click('[data-member-app=expressions]');
    await p.click('[data-vote]');
    await p.click('[data-submit=emoji]');
    await p.setInputFiles('#exprImportFile', file);
    await p.waitForSelector('#exprTiny');
    await p.click('#exprImportSave');
    await p.waitForSelector('#modalOverlay.active', { state: 'detached' });
    assert.deepEqual(p.writes.slice(-2).map(r => r.postDataJSON().action), ['vote', 'submit']);
    assert.ok(p.writes.slice(-2).every(r => r.url().endsWith('/api/member/expressions')));
  });
}

test('Expression batch never repeats accepted files after a refusal', async t => {
  const { open } = await fixture(t);
  const p = await open(390);
  const writes = [];
  await p.route('**/api/expressions/import', route => {
    writes.push(route.request().postDataJSON().name);
    return writes.length === 2 ? route.fulfill({ status: 409, json: { error: 'Second file refused' } }) : route.fulfill({ json: { savedID: 'accepted' } });
  });
  await p.goto('/#expressions');
  await p.click('#exprUpload');
  const files = ['first', 'second'].map(name => ({
    name: name + '.png', mimeType: 'image/png',
    buffer: Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=', 'base64')
  }));
  await p.setInputFiles('#exprImportFile', files);
  await p.click('#exprBatch');
  await p.click('#confirmOK');
  await p.waitForSelector('#editorError');
  assert.equal(await p.inputValue('#exprImportName'), 'second');
  await p.click('#exprImportSave');
  await p.waitForSelector('#expr-vault[aria-selected=true]');
  assert.deepEqual(writes, ['first', 'second', 'second']);
  assert.equal(p.writes.length, 0);
});

for (const engine of [undefined, webkit]) {
  const browser = engine ? 'WebKit' : 'Chromium';
  test('Discovery isolates errors, filters, previews and keeps provider imports in the Vault ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    let fails = true;
    await p.route('**/api/expressions/discover?*', route => {
      if (fails && route.request().url().includes('provider=myinstants')) {
        fails = false;
        return route.fulfill({ status: 429, json: { error: 'Rate limited' } });
      }
      return route.fallback();
    });
    await p.goto('/#expressions');
    await p.click('#expr-discover');
    await p.click('#expr-all');
    await p.waitForSelector('#exprDiscoverResults .expr-bulk-actions:has-text("Rate limited")');
    await p.waitForSelector('text=happy_bell');
    await p.getByRole('button', { name: 'Retry', exact: true }).click();
    await p.waitForSelector('#exprDiscoverResults [data-expr-play]');
    await p.selectOption('#exprProvider', 'myinstants');
    await p.selectOption('#exprCategory', 'Applause');
    await p.click('#exprPopular');
    await p.focus('#exprDiscoverQuery');
    const queried = p.waitForRequest(r => r.url().includes('q=party') && r.url().includes('sort=popular'));
    await p.keyboard.type('party');
    await queried;
    assert.equal(await p.locator('#exprDiscoverQuery:focus').count(), 1);
    await p.getByRole('button', { name: 'Load more', exact: true }).click();
    await p.waitForSelector('.expr-discovery-list > div:nth-child(2)');
    assert.ok(await p.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1));
    await p.locator('#exprDiscoverResults [data-expr-play]').first().click();
    await p.waitForSelector('#exprDiscoverResults .is-playing');
    await p.locator('[data-discover-import]').first().click();
    await p.waitForSelector('#exprWave');
    assert.equal(await p.inputValue('#exprImportEmoji'), '👏');
    await p.click('#exprImportSave');
    await p.waitForSelector('#editorError');
    assert.equal(p.writes.length, 0);
    await p.check('#exprRights');
    await p.click('#exprImportSave');
    await p.waitForSelector('#expr-vault[aria-selected=true]');
    assert.equal(p.writes.length, 1);
    const payload = p.writes[0].postDataJSON();
    assert.equal(payload.discoveryID, 'sound');
    assert.equal(payload.rightsConfirmed, true);
    assert.equal(payload.source, undefined);
    assert.equal(Buffer.from(payload.mediaBase64, 'base64').length, 499200);
  });

  test('Discovery and local replacements stop for explicit swap confirmation ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    let saved;
    await p.route('**/api/expressions/import', route => {
      saved = route.request().postDataJSON();
      return route.fulfill({ json: { savedID: 'v-0001' } });
    });
    await p.goto('/#expressions');
    const swap = '[data-quick-swap-out="100000000000000004"]';
    await p.click(swap);
    await p.click('#exprSwapUpload');
    await p.waitForSelector('#exprImportFile');
    assert.equal(await p.locator('#exprPublish').count(), 0);
    await p.keyboard.press('Escape');
    await p.click(swap);
    await p.click('#exprSwapDiscover');
    assert.equal(await p.inputValue('#exprDiscoverQuery'), 'image 20261214');
    await p.click('[data-discover-import]');
    await p.waitForSelector('#exprCrop');
    await p.check('#exprRights');
    await p.click('#exprImportSave');
    await p.waitForSelector('#exprSwapConfirm');
    assert.equal(saved.discoveryID, 'bell');
    assert.equal(p.writes.length, 0);
    assert.equal(await p.inputValue('[name=exprSwapChoice]:checked'), 'v-0001');
    const confirmed = p.waitForRequest(r => r.url().endsWith('/api/expressions/action'));
    await p.click('#exprSwapConfirm');
    await confirmed;
    assert.equal(p.writes.length, 1);
    assert.equal(p.writes[0].postDataJSON().action, 'swapExpressions');
  });
}

test('Discovery stays optional and a full server still accepts a private import', async t => {
  const { open } = await fixture(t);
  const p = await open(390, 'dark');
  await p.goto('/#commands');
  let enabled = false;
  await p.route('**/api/expressions{,?*}', async route => {
    const response = await route.fetch();
    const json = await response.json();
    if (!enabled) json.providers = [];
    json.emojiCapacity.staticUsed = json.emojiCapacity.staticLimit;
    await route.fulfill({ response, json });
  });
  await p.goto('/#expressions');
  await p.click('#expr-discover');
  await p.waitForSelector('#exprResults .ub-empty');
  assert.match(await p.innerText('#exprResults'), /No providers enabled/);
  assert.equal(await p.isEnabled('#exprUpload'), true);
  enabled = true;
  await p.click('#exprRefreshBtn');
  await p.click('[data-discover-import]');
  await p.waitForSelector('#exprCrop');
  assert.equal(await p.isDisabled('#exprPublish'), true);
  await p.check('#exprRights');
  await p.click('#exprImportSave');
  await p.waitForSelector('#expr-vault[aria-selected=true]');
  assert.deepEqual(p.writes.map(r => r.postDataJSON().action), ['import']);
});

// This catalog exists only inside the intercepted Game Tracker response.
function orbitLeague(data, { empty = false, solo = false, sessionsOnly = false } = {}) {
  const game = { id: 'orbit', displayName: 'Orbit League', scoreUnit: 'MMR' };
  const provider = {
    id: 'orbitStats', displayName: 'Orbit Stats', supportedGames: ['orbit'], playerIDHint: 'Numeric racer ID',
    isConfigured: !empty && !sessionsOnly, hasCredential: !empty && !sessionsOnly,
    capabilities: sessionsOnly ? [] : ['rankedScore'],
    metrics: sessionsOnly ? [] : [{ id: 'rankedScore', displayName: 'Rating', canTrigger: true },
      { id: 'wins', displayName: 'Races won', canTrigger: false }]
  };
  const profile = { ...data.players[0], id: 'o1', game: game.id, gameDisplayName: game.displayName,
    provider: provider.id, playerID: '90213478', score: sessionsOnly ? null : 1640, rankName: null, season: null };
  if (solo) {
    data.catalog = { games: [], providers: [] };
    data.players = [];
    data.history = [];
    delete data.clubSync;
    delete data.clubRecap;
  }
  data.catalog.games.push(game);
  data.catalog.providers.push(provider);
  if (!empty) data.players.push(profile);
}

for (const engine of [undefined, webkit]) {
  const name = engine ? 'WebKit' : 'Chromium';
  test('Game Tracker creates profiles from the header and a game, retains refused drafts and retries only reads ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.goto('/#commands');
    await overrideRead(p, '/api/gametracker', data => orbitLeague(data, { empty: true }));
    await p.goto('/#gametracker');
    await p.click('#gametrackerAddPlayer');
    await p.fill('#gtPlayerID', 'Nova#1234');
    const channel = p.locator('#gtEditorBody [role=combobox]');
    await channel.fill('general');
    await p.locator('#gtEditorBody [role=option]').first().click();
    p.writeStatus = 503;
    await p.click('#gtEditorSave');
    await p.waitForSelector('#editorError');
    assert.equal(await p.inputValue('#gtPlayerID'), 'Nova#1234');
    p.writeStatus = 0;
    await p.route('**/api/gametracker', r => r.fulfill({ status: 503, json: {} }), { times: 1 });
    await p.click('#gtEditorSave');
    await p.click('#gametrackerPlayersReadNotice button');
    await p.waitForSelector('#gametrackerPlayersReadNotice', { state: 'detached' });
    assert.equal(p.writes.length, 2);
    assert.equal(p.writes[1].postDataJSON().player.game, 'theFinals');
    assert.equal(p.writes[1].postDataJSON().player.id, null);
    await p.focus('[data-gt-mode=players]');
    await p.keyboard.press('ArrowRight');
    await p.waitForSelector('[data-gt-mode=games]:focus');
    assert.equal(await p.locator('#gtModes [tabindex="0"]').count(), 1);
    await p.click('[data-add-game=orbit]');
    assert.equal(await p.inputValue('#gtProvider'), 'orbitStats');
    assert.equal(await p.getAttribute('#gtPlayerID', 'placeholder'), 'Numeric racer ID');
    await p.fill('#gtPlayerID', '90213478');
    await p.click('#gtConnectDraft');
    await p.keyboard.press('Escape');
    assert.equal(await p.inputValue('#gtPlayerID'), '90213478');
    await channel.fill('general');
    await p.locator('#gtEditorBody [role=option]').first().click();
    const refreshed = p.waitForResponse('**/api/gametracker');
    await p.click('#gtEditorSave');
    await p.waitForSelector('#modalOverlay.active', { state: 'detached' });
    assert.ok((await refreshed).ok());
    const update = p.writes[2].postDataJSON();
    assert.equal(update.action, 'upsertPlayer');
    assert.equal(update.player.game, 'orbit');
    assert.equal(update.player.provider, 'orbitStats');
    assert.equal(update.player.playerID, '90213478');
  });

  test('Game Tracker keeps game units, search, style stats and test destinations separate ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440, 'dark');
    await p.goto('/#commands');
    await overrideRead(p, '/api/gametracker', orbitLeague);
    await p.goto('/#gametracker');
    await p.waitForSelector('[data-game=orbit]');
    assert.match(await p.innerText('[data-game=orbit]'), /1,640 MMR/);
    await p.locator('#gtSearch').pressSequentially('9021');
    assert.equal(await p.locator('[data-player-edit]').count(), 1);
    assert.ok(await p.isVisible('#gtSearch:focus'));
    await p.fill('#gtSearch', '');
    await p.selectOption('#gtGameFilter', 'orbit');
    assert.equal(await p.locator('[data-player-edit]').count(), 1);
    await p.click('[data-gt-mode=games]');
    assert.equal(await p.locator('[data-game=orbit] :is(#gtClubTools,#gtEmojiServer)').count(), 0);
    await p.click('[data-gt-posts=orbitStats]');
    assert.deepEqual(await p.locator('[data-stat-list=sharedStats]').evaluateAll(xs => xs.map(x => x.value)), ['rankedScore', 'wins']);
    assert.equal(await p.locator('[data-insert="{rank}"]').count(), 0);
    assert.match(await p.innerText('#gtTestDestination'), /Swift Lounge.*general/);
    await p.click('#gtSendTest');
    await p.waitForSelector('#confirmOverlay.active');
    assert.match(await p.innerText('#confirmOverlay'), /Orbit League.*90213478.*Swift Lounge.*general/);
    await p.keyboard.press('Escape');
    const refreshed = p.waitForResponse('**/api/gametracker');
    await p.click('#gtStyleSave');
    await p.waitForSelector('#modalOverlay.active', { state: 'detached' });
    assert.ok((await refreshed).ok());
    const updates = p.writes.filter(r => r.url().endsWith('/update')).map(r => r.postDataJSON());
    assert.equal(updates.length, 1);
    assert.equal(updates[0].styleGame, 'orbit');
    assert.equal(updates[0].styleProvider, 'orbitStats');
    assert.deepEqual(updates[0].style.announceOn, ['rankedScore']);
    await p.click('[data-gt-posts=orbitStats]');
    await p.click('#gtSendTest');
    await p.click('#confirmOK');
    await p.waitForSelector('#gtStyleHint:text("Test posts sent")');
    const sent = p.writes.filter(r => r.url().endsWith('/update')).at(-1).postDataJSON();
    assert.equal(sent.action, 'sendTest');
    assert.equal(sent.playerID, 'o1');
    assert.equal(sent.testChannelID, 't100');
    await p.keyboard.press('Escape');
    await p.click('[data-gt-mode=players]');
    assert.equal(await p.inputValue('#gtGameFilter'), 'orbit');
  });

  test('Game Tracker resumes a connected draft and restores only the chosen game’s defaults ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.goto('/#commands');
    await overrideRead(p, '/api/gametracker', data => {
      orbitLeague(data, { empty: true });
      if (p.writes.some(r => r.url().endsWith('/credential'))) {
        Object.assign(data.catalog.providers.at(-1), { isConfigured: true, hasCredential: true });
      }
      if (!p.writes.some(r => r.postDataJSON().resetStyle)) {
        data.postStyles = { 'orbit/orbitStats': { ...data.announcementStyle, layout: 'compact' } };
      }
    });
    await p.goto('/#gametracker');
    await p.click('[data-gt-mode=games]');
    await p.click('[data-add-game=orbit]');
    await p.fill('#gtName', 'Nova');
    await p.fill('#gtPlayerID', '4312');
    await p.locator('#gtEditorBody [role=combobox]').fill('general');
    await p.locator('#gtEditorBody [role=option]').first().click();
    const channel = await p.inputValue('#gtChannel');
    await p.click('#gtConnectDraft');
    await p.fill('#gtKeyInput', 'fixture-only');
    await p.click('#gtKeySave');
    await p.waitForSelector('#gtEditorSave:enabled');
    assert.equal(p.writes[0].postDataJSON().provider, 'orbitStats');
    assert.ok(await p.isHidden('#gtConnectDraft'));
    assert.equal(await p.inputValue('#gtPlayerID'), '4312');
    assert.equal(await p.inputValue('#gtName'), 'Nova');
    assert.equal(await p.inputValue('#gtChannel'), channel);
    await p.keyboard.press('Escape');
    await p.click('[data-gt-posts=orbitStats]');
    assert.ok(await p.isDisabled('#gtSendTest'));
    await p.click('#gtResetStyle');
    await p.click('#confirmCancel');
    assert.equal(p.writes.length, 1);
    await p.click('#gtResetStyle');
    const refreshed = p.waitForResponse('**/api/gametracker');
    await p.click('#confirmOK');
    assert.ok((await refreshed).ok());
    await p.waitForSelector('[data-game=orbit] .ub-row-desc:text("Using defaults")');
    assert.deepEqual(p.writes[1].postDataJSON(), { action: 'updateStyle', styleGame: 'orbit', styleProvider: 'orbitStats', resetStyle: true });
  });

  test('Game Tracker supports presence-only catalogs and preserves unavailable profiles ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.goto('/#commands');
    await overrideRead(p, '/api/gametracker', data => {
      const old = data.players[0];
      orbitLeague(data, { solo: true, sessionsOnly: true });
      data.players.push(old);
    });
    await p.goto('/#gametracker');
    await p.click('[data-game=theFinals] [data-player-edit]');
    assert.equal(await p.inputValue('#gtGame'), 'theFinals');
    assert.equal(await p.inputValue('#gtProvider'), 'finalsID');
    assert.ok(await p.isDisabled('#gtEditorSave'));
    await p.selectOption('#gtGame', 'orbit');
    await p.click('#gtEditorSave');
    await p.waitForSelector('#confirmOverlay.active');
    assert.match(await p.innerText('#confirmOverlay'), /baseline/);
    await p.keyboard.press('Escape');
    await p.keyboard.press('Escape');
    assert.equal(p.writes.length, 0);
    await p.click('[data-gt-mode=games]');
    assert.doesNotMatch(await p.innerText('#gametrackerView'), /finals\.id|THE FINALS|rank badges|club sync/i);
    await p.click('[data-gt-posts=orbitStats]');
    assert.ok(await p.isHidden('[data-seg=sample]'));
    assert.ok(await p.isEnabled('#gtStyleSave'));
    await p.keyboard.press('Escape');
    await p.click('[data-gt-mode=defaults]');
    assert.ok(await p.isHidden('#gtDaily'));
    assert.ok(await p.isVisible('#gtSessions'));
  });
}

for (const engine of [undefined, webkit]) {
  const browser = engine ? 'WebKit' : 'Chromium';
  test('Expressions full swap review, cancellation and reuse of a saved source ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    let imports = 0;
    await p.route('**/api/expressions{,?*}', async route => {
      const response = await route.fetch();
      const json = await response.json();
      json.emojiCapacity.staticUsed = json.emojiCapacity.staticLimit;
      const template = json.vault.find(v => v.id === 'v-0001');
      for (const name of ['alpha', 'bravo', 'charlie', 'zebra']) {
        json.vault.push({ ...template, id: name, name, totalUses: 0, isFavourite: false, collectionIDs: [] });
      }
      if (imports) {
        json.vault.find(v => v.id === 'v-0001').source = {
          itemID: '1', provider: 'Emoji.gg', title: 'happy_bell', author: 'Fixture artist',
          page: 'https://emoji.gg/emoji/fixture', license: 'Check item licence'
        };
      }
      await route.fulfill({ response, json });
    });
    await p.route('**/api/expressions/import', route => {
      imports++;
      return route.fulfill({ json: { savedID: 'v-0001' } });
    });
    await p.goto('/#expressions');
    await p.click('#expr-discover');
    await p.click('[data-discover-import]');
    await p.waitForSelector('#exprCrop');
    await p.check('#exprRights');
    await p.click('#exprSaveSwap');
    await p.waitForSelector('#exprSwapConfirm:enabled');
    await p.keyboard.press('Escape');
    assert.equal(imports, 1);
    assert.equal(p.writes.length, 0);
    await p.click('#expr-server');
    await p.click('[data-quick-swap-out="100000000000000004"]');
    await p.fill('#exprSwapSearch', 'zebra');
    await p.fill('#exprSwapSearch', '');
    assert.equal(await p.inputValue('[name=exprSwapChoice]:checked'), 'zebra');
    assert.match(await p.innerText('#exprSwapSummary'), /with zebra/);
    await p.focus('[name=exprSwapChoice]:checked');
    await p.keyboard.press('ArrowUp');
    assert.equal(await p.locator('[name=exprSwapChoice]:focus:checked').count(), 1);
    assert.doesNotMatch(await p.innerText('#exprSwapSummary'), /with zebra/);
    await p.click('#exprSwapDiscover');
    await p.click('[data-discover-saved]');
    assert.equal(await p.inputValue('[name=exprSwapChoice]:checked'), 'v-0001');
    const refreshed = p.waitForResponse(response => new URL(response.url()).pathname === '/api/expressions');
    await p.click('#exprSwapConfirm');
    await (await refreshed).finished();
    await p.waitForSelector('#modalOverlay.active', { state: 'detached' });
    assert.equal(imports, 1);
    assert.deepEqual(p.writes.map(r => r.postDataJSON().action), ['swapExpressions']);
    assert.equal(p.writes[0].postDataJSON().targetVaultID, 'v-0001');
  });

  test('Expressions duration, related terms and manual trim ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.goto('/#expressions');
    await p.click('#expr-soundboard');
    await p.click('#expr-discover');
    assert.equal(await p.inputValue('#exprDuration'), 'reaction');
    await p.locator('#exprRelated button').filter({ hasText: 'Laugh' }).click();
    assert.match(await p.innerText('#exprRelated'), /giggle/);
    await p.selectOption('#exprDuration', 'quick');
    await p.waitForSelector('#exprDiscoverResults .ub-help:has-text("2.0s")');
    await p.selectOption('#exprDuration', 'all');
    await p.waitForSelector('#exprDiscoverResults .ub-help:has-text("Trim required")');
    await p.click('[data-discover-import]');
    await p.waitForSelector('#exprWave');
    await p.fill('#exprEndInput', '2.00');
    await p.locator('#exprEndInput').dispatchEvent('change');
    await p.check('#exprRights');
    await p.click('#exprImportSave');
    await p.waitForSelector('#expr-vault[aria-selected=true]');
    assert.equal(Buffer.from(p.writes[0].postDataJSON().mediaBase64, 'base64').length, 192000);
    assert.equal(p.writes.length, 1);
  });
}

test('Expressions expired editor and provider-free takeover preserve the Vault', async t => {
  const { open } = await fixture(t);
  const p = await open(390, 'dark');
  let disabled = false, attempts = 0;
  await p.route('**/api/expressions{,?*}', async route => {
    const response = await route.fetch();
    const json = await response.json();
    if (disabled) json.providers = [];
    await route.fulfill({ response, json });
  });
  await p.route('**/api/expressions/import', route => {
    disabled = true;
    attempts++;
    return route.fulfill({ status: 410, json: { error: 'discovery_expired', message: 'Result expired' } });
  });
  await p.goto('/#expressions');
  await p.click('#expr-discover');
  await p.click('[data-discover-import]');
  await p.waitForSelector('#exprCrop');
  await p.check('#exprRights');
  await p.fill('#exprImportName', 'my_edit');
  await p.click('#exprImportSave');
  await p.waitForSelector('#editorError');
  assert.equal(await p.inputValue('#exprImportName'), 'my_edit');
  await p.click('#exprDestination button');
  await p.waitForSelector('#exprResults .ub-empty');
  assert.match(await p.innerText('#exprResults'), /No providers enabled/);
  await p.click('#expr-vault');
  await p.fill('#exprSearch', 'crown');
  await p.waitForSelector('.expr-row');
  assert.equal(attempts, 1);
  assert.equal(p.writes.length, 0);
});

test('Expressions animated Discover import keeps GIF frames and filter selection stays accessible', async t => {
  const { open } = await fixture(t);
  const p = await open(390);
  const gif = 'R0lGODlhAQABAIAAAP8AAAAA/yH5BAAKAAAALAAAAAABAAEAAAICRAEAIfkEAAoAAAAsAAAAAAEAAQAAAgJMAQA7';
  await p.route('**/api/expressions/discover/media?*', route => route.fulfill({ contentType: 'image/gif', body: Buffer.from(gif, 'base64') }));
  await p.route('**/api/expressions/discover?*', async route => {
    const response = await route.fetch();
    const json = await response.json();
    json.results[0].animated = true;
    await route.fulfill({ response, json });
  });
  await p.goto('/#expressions');
  await p.locator('.expr-row-check:enabled').first().focus();
  await p.keyboard.press('Space');
  await p.waitForSelector('.expr-row-check:checked:focus');
  assert.ok(await p.locator('#exprSelectAll').evaluate(el => el.indeterminate));
  await p.fill('#exprSearch', 'missing fixture');
  await p.click('#exprResetFilters');
  assert.equal(await p.locator('.expr-row-check:checked').count(), 1);
  await p.click('#expr-discover');
  await p.click('[data-discover-import]');
  await p.waitForSelector('#exprCrop');
  await p.check('#exprRights');
  await p.click('#exprImportSave');
  await p.waitForSelector('#expr-vault[aria-selected=true]');
  assert.equal(p.writes[0].postDataJSON().mediaBase64, gif);
});

for (const engine of [undefined, webkit]) {
  test('Density previews change desktop spacing and keep sidebar destinations reachable ' + (engine ? 'WebKit' : 'Chromium'), async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(1440);
    await p.goto('/#userprefs');
    const group = p.getByRole('radiogroup', { name: 'Density' });
    await group.waitFor();
    assert.deepEqual(await group.locator('.prefs-density-list').evaluateAll(lists => lists.map(list => list.childElementCount)), [3, 4, 5]);
    for (const [label, inset, gap, card, height] of [
      ['Compact', 18, 16, 12, 34], ['Comfortable', 24, 20, 16, 38], ['Spacious', 32, 28, 20, 42]
    ]) {
      const choice = group.getByRole('radio', { name: label });
      await choice.click();
      assert.equal(await choice.getAttribute('aria-checked'), 'true');
      assert.equal(await group.locator('.is-selected').innerText(), label);
      const metrics = await p.evaluate(() => {
        const css = selector => getComputedStyle(document.querySelector(selector));
        return [css('#userPrefsView').paddingLeft, css('#userPrefsPanels .ub-settings').rowGap,
          css('#userPrefsPanels .ub-group-card').paddingLeft, css('#sidebar .nav-link').height,
          css('#sidebarUserSettings').height].map(parseFloat);
      });
      assert.deepEqual(metrics, [inset, gap, card, height, height]);
    }
    await p.setViewportSize({ width: 1280, height: 720 });
    await p.click('#sidebar [data-view=settings]');
    await p.waitForSelector('#settingsPanels .ub-row');
    await p.click('#sidebar [data-view=overview]');
    await p.waitForSelector('#overviewPanelActiveVoice');
    assert.equal(await p.locator('#overviewPanelActiveVoice').evaluate(el => getComputedStyle(el).padding), '20px');
    assert.equal(p.writes.length, 0);
  });

  test('Spacious density persists, fits small phones and resets to Comfortable ' + (engine ? 'WebKit' : 'Chromium'), async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(320);
    await p.goto('/#userprefs');
    const group = p.getByRole('radiogroup', { name: 'Density' });
    const selected = group.locator('[aria-checked=true]');
    await group.waitFor();
    assert.deepEqual(await group.getByRole('radio').allTextContents(), ['Spacious', 'Comfortable', 'Compact']);
    assert.equal(await selected.innerText(), 'Comfortable');
    const row = group.locator('..');
    const normal = await row.boundingBox();
    const control = await group.boundingBox();
    await selected.focus();
    await p.keyboard.press('ArrowLeft');
    assert.equal(await group.locator(':focus[aria-checked=true]').innerText(), 'Spacious');
    assert.equal(await group.locator('[tabindex="0"]').count(), 1);
    assert.ok((await row.boundingBox()).height > normal.height);
    assert.deepEqual(await group.evaluate(el => [el.scrollWidth <= el.clientWidth, el.offsetHeight]), [true, control.height]);
    await p.goto('/#commands');
    await p.reload();
    const first = p.locator('#commandsCatalog .ub-item').first();
    const spaciousHeight = (await first.boundingBox()).height;
    const switchSize = () => first.locator('.switch-track').evaluate(el => [el.offsetWidth, el.offsetHeight]);
    const spaciousSwitch = await switchSize();
    await p.goto('/#userprefs');
    assert.equal(await selected.innerText(), 'Spacious');
    await p.click('#prefsReset');
    assert.equal(await selected.innerText(), 'Comfortable');
    await p.goto('/#commands');
    assert.ok((await first.boundingBox()).height < spaciousHeight);
    assert.deepEqual(await switchSize(), spaciousSwitch);
    assert.equal(p.writes.length, 0);
  });

  test('Density keeps controls full-size and commands reflow in reading order ' + (engine ? 'WebKit' : 'Chromium'), async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(1280);
    await p.setViewportSize({ width: 1280, height: 800 });
    await p.goto('/#commands');
    const rows = p.locator('#commandsCatalog .ub-item');
    const measure = async () => {
      const first = await rows.first().boundingBox();
      const second = await rows.nth(1).boundingBox();
      const track = await rows.first().locator('.switch-track').boundingBox();
      return { first, second, switchSize: [track.width, track.height] };
    };
    const normal = await measure();
    assert.equal(normal.first.y, normal.second.y);
    assert.ok(normal.first.x + normal.first.width < normal.second.x);
    assert.ok(normal.first.y < 260);
    await p.goto('/#userprefs');
    await p.getByRole('radio', { name: 'Comfortable' }).focus();
    await p.keyboard.press('ArrowRight');
    await p.goto('/#commands');
    await p.reload();
    const compact = await measure();
    assert.ok(compact.first.height < normal.first.height);
    assert.deepEqual(compact.switchSize, normal.switchSize);
    await p.setViewportSize({ width: 390, height: 844 });
    const phone = await measure();
    assert.equal(phone.first.x, phone.second.x);
    assert.ok(phone.first.y + phone.first.height <= phone.second.y);
    assert.deepEqual(phone.switchSize, normal.switchSize);
    await p.locator('#commandsSearch').pressSequentially('music');
    assert.ok(await p.locator('#commandsSearch:focus').count());
    assert.ok(await p.locator('.music-watch-link:visible').count());
    assert.equal(p.writes.length, 0);
  });
}

for (const engine of [undefined, webkit]) {
  const browser = engine ? 'WebKit' : 'Chromium';
  test('Expressions keep Vault editing available while soundboard capacity is unknown ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    let unavailable = true;
    await p.route('**/api/expressions{,?*}', async route => {
      const response = await route.fetch();
      const json = await response.json();
      json.soundboardCapacity = { used: 0, limit: 8, available: !unavailable };
      json.sounds = [];
      if (unavailable) json.providers = json.providers.filter(provider => provider.kind === 'sound');
      await route.fulfill({ response, json });
    });
    await p.goto('/#expressions');
    await p.click('#expr-soundboard');
    assert.match(await p.innerText('#exprResults'), /Could not read the soundboard/);
    assert.equal(await p.innerText('#expr-server'), 'On server');
    assert.equal(await p.locator('#exprSearch, #exprCardInsights').count(), 0);
    await p.click('#expr-vault');
    assert.equal(await p.locator('[data-add-live], [data-quick-swap-in]').count(), 0);
    await p.click('#expr-discover');
    await p.click('[data-discover-import]');
    await p.waitForSelector('#exprWave');
    assert.ok(await p.isDisabled('#exprPublish'));
    assert.ok(await p.isEnabled('#exprImportSave'));
    assert.match(await p.innerText('#exprDestination'), /capacity unavailable/);
    await p.keyboard.press('Escape');
    unavailable = false;
    await p.click('#exprRefreshBtn');
    await p.waitForSelector('#expr-all');
    await p.click('#expr-vault');
    await p.waitForSelector('[data-add-live]');
    assert.equal(p.writes.length, 0);
  });

  test('Discovery keeps the remaining source and cancels pending media on a new search ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    let reduced = false;
    await p.route('**/api/expressions{,?*}', async route => {
      const response = await route.fetch();
      const json = await response.json();
      if (reduced) json.providers = json.providers.filter(provider => provider.kind === 'sound');
      await route.fulfill({ response, json });
    });
    await p.goto('/#expressions');
    await p.click('#expr-discover');
    await p.click('#expr-all');
    await p.waitForSelector('[data-expr-play="sound"]');
    reduced = true;
    await p.click('#exprRefreshBtn');
    await p.waitForSelector('#expr-soundboard[aria-selected="true"]');
    await p.waitForSelector('#expr-all', { state: 'detached' });
    let release;
    const held = new Promise(resolve => { release = resolve; });
    await p.route('**/api/expressions/discover/media?*', async route => {
      await held;
      await route.fulfill({ status: 410, body: '' }).catch(() => {});
    });
    const loading = p.waitForRequest(r => r.url().includes('/discover/media?'));
    await p.click('[data-discover-import]');
    await loading;
    const aborted = p.waitForEvent('requestfailed', r => r.url().includes('/discover/media?'));
    await p.fill('#exprDiscoverQuery', 'laugh');
    release();
    await aborted;
    await p.waitForSelector('[data-discover-import]:enabled');
    assert.equal(await p.locator('#modalOverlay.active').count(), 0);
    assert.equal(p.writes.length, 0);
  });
}

for (const engine of [undefined, webkit]) {
  const browser = engine ? 'WebKit' : 'Chromium';
  test('Settings follows an existing update and retries only the status read ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    let checking = true, fail = false;
    await p.route('**/api/updates', async route => {
      if (fail) return route.fulfill({ status: 503, json: {} });
      return route.fulfill({ json: { configured: true, automaticChecks: true, unattended: true,
        isChecking: checking, version: '2.2', build: '123', lastError: checking ? null : 'Missing installer' } });
    });
    await p.goto('/#settings');
    await p.waitForSelector('#updCheck:disabled');
    checking = false;
    await p.getByText('Update failed', { exact: true }).waitFor();
    assert.match(await p.innerText('#settingsPanels'), /Missing installer/);
    fail = true;
    await p.click('#updCheck');
    await p.waitForSelector('#updRetry');
    fail = false;
    await p.click('#updRetry');
    await p.waitForSelector('#updCheck:enabled');
    assert.deepEqual(p.writes.map(r => new URL(r.url()).pathname), ['/api/updates/check']);
    await p.goto('/#overview');
    await p.waitForSelector('#overviewView:not(.hidden)');
    assert.equal(await p.evaluate(() => SwiftBotLifecycle.activeTimerCount('settings')), 0);
  });

  test('Keyless clip discovery works without duration or sorting metadata ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.route('**/api/expressions{,?*}', async route => {
      const response = await route.fetch();
      const json = await response.json();
      const sound = json.providers.find(provider => provider.kind === 'sound');
      sound.categories = [];
      sound.capabilities = ['browse', 'search', 'preview', 'importing', 'pagination', 'separateSearch'];
      await route.fulfill({ response, json });
    });
    await p.route('**/api/expressions/discover?*', async route => {
      const response = await route.fetch();
      const json = await response.json();
      delete json.results[0].duration;
      await route.fulfill({ response, json });
    });
    await p.goto('/#expressions');
    await p.click('#expr-soundboard');
    await p.click('#expr-discover');
    const request = p.waitForRequest(r => r.url().includes('provider=myinstants') && r.url().includes('q=oof'));
    await p.focus('#exprDiscoverQuery');
    await p.keyboard.type('oof');
    assert.equal(new URL((await request).url()).searchParams.has('duration'), false);
    await p.waitForSelector('#exprDiscoverResults .ub-help:has-text("Sound clip")');
    assert.equal(await p.locator('#exprDuration, #exprPopular, #expr-all').count(), 0);
    assert.equal(await p.locator('#exprDiscoverQuery:focus').count(), 1);
    await p.click('[data-discover-import]');
    await p.waitForSelector('#exprWave');
    assert.equal(await p.isChecked('#exprRights'), false);
    assert.equal(p.writes.length, 0);
  });
}

for (const engine of [undefined, webkit]) {
  test('Soundboard browses full pages and switches between categories and search ' + (engine ? 'WebKit' : 'Chromium'), async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.route('**/api/expressions{,?*}', async route => {
      const json = await (await route.fetch()).json();
      const provider = json.providers.find(item => item.id === 'myinstants');
      provider.categories = ['Memes'];
      provider.capabilities = ['search', 'browse', 'browseCategories', 'preview', 'importing', 'pagination', 'separateSearch'];
      await route.fulfill({ json });
    });
    const pages = [];
    await p.route('**/api/expressions/discover?*', route => {
      const params = new URL(route.request().url()).searchParams;
      const page = Number(params.get('page'));
      pages.push([params.get('category'), params.get('q'), page]);
      const results = Array.from({ length: 36 }, (_, i) => {
        const id = String((page - 1) * 36 + i + 1);
        return { id, source: { provider: 'Myinstants', itemID: id, title: 'Clip ' + id, page: 'https://www.myinstants.com/en/instant/clip-' + id + '/' } };
      });
      return route.fulfill({ json: { results, more: page === 1 } });
    });
    await p.goto('/#expressions');
    await p.click('#expr-soundboard');
    await p.click('#expr-discover');
    await p.getByText('Myinstants · 36', { exact: true }).waitFor();
    const clips = p.locator('#exprDiscoverResults [data-expr-play]');
    assert.equal(await clips.count(), 36);
    if (!engine) assert.ok((await clips.nth(1).boundingBox()).x > (await clips.first().boundingBox()).x);
    await clips.last().scrollIntoViewIfNeeded();
    await p.getByText('Myinstants · 72', { exact: true }).waitFor();
    assert.equal(await clips.count(), 72);
    await p.selectOption('#exprCategory', 'Memes');
    await p.getByText('Myinstants · 36', { exact: true }).waitFor();
    await p.focus('#exprDiscoverQuery');
    await p.keyboard.type('oof');
    await p.getByText('Myinstants · 36', { exact: true }).waitFor();
    assert.equal(await p.inputValue('#exprCategory'), '');
    assert.deepEqual(pages, [['', '', 1], ['', '', 2], ['Memes', '', 1], ['', 'oof', 1]]);
    assert.ok(await p.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1));
  });
}

test('Myinstants keeps clips during a cooldown and retries only the requested page', async t => {
  const { open } = await fixture(t);
  const p = await open();
  const pages = [];
  await p.route('**/api/expressions/discover?*', route => {
    const page = new URL(route.request().url()).searchParams.get('page');
    pages.push(page);
    if (page === '2' && pages.length === 2) {
      return route.fulfill({ status: 429, json: { error: 'Request limit reached.', retryAfter: 1 } });
    }
    return route.fallback();
  });
  await p.goto('/#expressions');
  await p.click('#expr-soundboard');
  await p.click('#expr-discover');
  await p.getByRole('button', { name: 'Load more', exact: true }).click();
  const retry = p.locator('#exprDiscoverResults button', { hasText: 'Retry' });
  await p.getByText('Retry in 1s').waitFor();
  assert.ok(await retry.isDisabled());
  await p.getByRole('button', { name: 'Retry', exact: true }).waitFor();
  assert.equal(await p.locator('#exprDiscoverResults [data-expr-play]').count(), 1);
  assert.deepEqual(pages, ['1', '2']);
  await retry.click();
  await p.getByText('Myinstants · 2', { exact: true }).waitFor();
  assert.deepEqual(pages, ['1', '2', '2']);
});

for (const engine of [undefined, webkit]) {
  const browser = engine ? 'WebKit' : 'Chromium';
  test('Expressions combines filters and compares emoji locally in the same message ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.goto('/#expressions');
    await p.click('#exprFiltersToggle');
    await p.click('[data-filter-chip=animated]');
    assert.equal(await p.locator('.expr-row').count(), 2);
    await p.locator('[data-try]').first().click();
    const sentence = 'hello <b>world</b>';
    await p.fill('#exprSampleText', sentence);
    await p.click('#exprNext');
    assert.match(await p.innerText('#exprSample'), /gif_final_v2/);
    assert.equal(await p.innerText('#exprSentence'), sentence);
    await p.click('#exprNext');
    assert.match(await p.innerText('#exprSample'), /party_parrot/);
    await p.keyboard.press('Escape');
    await p.click('[data-filter-chip=unbacked]');
    assert.equal(await p.locator('.expr-row').count(), 1);
    await p.click('[data-filter-chip=static]');
    assert.equal(await p.getAttribute('[data-filter-chip=animated]', 'aria-pressed'), 'false');
    await p.fill('#exprSearch', ':image_20261214:');
    assert.match(await p.innerText('.expr-row'), /image_20261214/);
    await p.click('#exprClearFilters');
    assert.equal(await p.inputValue('#exprSearch'), ':image_20261214:');
    assert.equal(p.writes.length, 0);
  });

  test('Expressions blocks hidden changes and preserves a refused edit or swap ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.goto('/#expressions');
    await p.click('#exprSelectAll');
    await p.fill('#exprSearch', 'party');
    assert.ok(await p.isDisabled('[data-bulk=archive]'));
    await p.click('#exprVisibleOnly');
    await p.click('[data-bulk=backup]');
    assert.match(await p.innerText('#modalBody'), /party_parrot/);
    assert.doesNotMatch(await p.innerText('#modalBody'), /gif_final/);
    await p.keyboard.press('Escape');
    await p.click('[data-menu-toggle]');
    await p.click('[data-act=archive]:visible');
    assert.equal(await p.innerText(':focus'), 'Cancel');
    assert.match(await p.innerText('#modalBody'), /party_parrot.*Preview server/);
    await p.keyboard.press('Escape');
    assert.equal(p.writes.length, 0);
    p.writeStatus = 409;
    await p.click('[data-menu-toggle]');
    await p.click('[data-act=rename]:visible');
    await p.fill('#exprRenameInput', 'new_parrot');
    await p.click('#exprRenameSave');
    await p.waitForSelector('#editorError');
    assert.equal(await p.inputValue('#exprRenameInput'), 'new_parrot');
    await p.keyboard.press('Escape');
    await p.click('[data-quick-swap-out]');
    const chosen = await p.inputValue('[name=exprSwapChoice]:checked');
    await p.click('#exprSwapConfirm');
    await p.waitForSelector('#editorError');
    assert.equal(await p.inputValue('[name=exprSwapChoice]:checked'), chosen);
    assert.deepEqual(p.writes.map(r => r.postDataJSON().action), ['renameEmoji', 'swapExpressions']);
  });
}

for (const engine of [undefined, webkit]) {
  const browser = engine ? 'WebKit' : 'Chromium';
  test('Expressions reframes images and finds a loud section without sending files ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.goto('/#expressions');
    await p.click('#exprUpload');
    const png = await p.locator('.expr-row').first().screenshot();
    await p.setInputFiles('#exprImportFile', { name: 'crop.png', mimeType: 'image/png', buffer: png });
    await p.waitForSelector('#exprReaction');
    await p.locator('#exprZoom').press('End');
    const crop = p.locator('#exprCrop');
    await crop.scrollIntoViewIfNeeded();
    const rect = await crop.boundingBox();
    await p.mouse.move(rect.x + 64, rect.y + 64);
    await p.mouse.down();
    await p.mouse.move(rect.x + 90, rect.y + 40, { steps: 4 });
    await p.mouse.up();
    assert.ok(Number(await p.inputValue('#exprX')) < 50);
    assert.ok(Number(await p.inputValue('#exprY')) > 50);
    await p.click('#exprCropReset');
    assert.equal(await p.inputValue('#exprZoom'), '100');
    assert.equal(await p.inputValue('#exprX'), '50');
    await p.keyboard.press('Escape');
    await p.click('#expr-soundboard');
    await p.click('#exprUpload');
    const wav = testWave();
    wav.buffer.fill(0, 44, 44 + 96000);
    await p.setInputFiles('#exprImportFile', wav);
    await p.waitForSelector('#exprWave');
    await p.click('#exprSmartTrim');
    const smartStart = Number(await p.inputValue('#exprStartInput'));
    const smartEnd = Number(await p.inputValue('#exprEndInput'));
    assert.ok(smartStart > 0.7 && smartStart < 1.15, `expected Smart Trim to skip leading silence, got ${smartStart}`);
    assert.ok(smartEnd <= 6.0 && smartEnd - smartStart <= 5.21);
    // Adjust volume before Reset to verify Reset only resets trim selection.
    await p.fill('#exprVolText', '72%');
    await p.locator('#exprVolText').dispatchEvent('change');
    assert.equal(await p.inputValue('#exprImportVol'), '72');
    await p.click('#exprTrimReset');
    assert.equal(await p.inputValue('#exprStartInput'), '0.00');
    assert.equal(await p.inputValue('#exprImportVol'), '72');
    // Unsaved edits should prompt on Escape, Cancel keeps editor open, Discard closes it.
    await p.keyboard.press('Escape');
    await p.waitForSelector('#confirmOverlay.active');
    await p.click('#confirmCancel');
    assert.equal(await p.locator('#modalOverlay.active').count(), 1);
    await p.keyboard.press('Escape');
    await p.waitForSelector('#confirmOverlay.active');
    await p.click('#confirmOK');
    await p.waitForSelector('#modalOverlay.active', { state: 'detached' });
    assert.equal(p.writes.length, 0);
  });
}

test('Expressions keeps long collection names and swap search usable at phone width', async t => {
  const { open } = await fixture(t);
  const p = await open(320);
  await p.goto('/');
  const name = 'A'.repeat(40);
  await overrideRead(p, '/api/expressions', data => { data.collections[0].name = name; });
  await p.goto('/#expressions');
  await p.click('#expr-collections');
  const card = p.locator('.expr-collection-card').first();
  assert.match(await card.innerText(), new RegExp(name));
  assert.ok(await card.evaluate(el => el.scrollWidth <= el.clientWidth + 1));
  await p.click('#expr-server');
  await p.locator('[data-quick-swap-out]').first().click();
  const search = p.locator('#exprSwapSearch');
  await search.pressSequentially('part');
  await search.press('ArrowLeft');
  await search.press('x');
  assert.deepEqual(await search.evaluate(el => [el.value, el.selectionStart]), ['parxt', 4]);
  assert.equal(await p.isDisabled('#exprSwapConfirm'), true);
  await search.press('Backspace');
  assert.equal(await p.isEnabled('#exprSwapConfirm'), true);
  assert.equal(p.writes.length, 0);
});

test('Expressions suggests a name only for the chosen emoji and offers a swap when full', async t => {
  const { open } = await fixture(t);
  const p = await open(390);
  await p.goto('/');
  await overrideRead(p, '/api/expressions', data => { data.emojiCapacity.staticLimit = data.emojiCapacity.staticUsed; });
  await p.route('**/api/expressions/analyze-names', route => route.fulfill({ json: {
    suggestions: [{ targetID: '100000000000000004', currentName: 'image_20261214', suggestedNames: ['bronze', 'shield'], reason: 'Generated name' }]
  } }));
  await p.goto('/#expressions');
  const request = p.waitForRequest(r => r.url().endsWith('/expressions/analyze-names'));
  await p.locator('.expr-row').filter({ hasText: 'image_20261214' }).locator('[data-open-renames]').click();
  assert.equal((await request).postDataJSON().targetID, '100000000000000004');
  await p.click('[data-pick=shield]');
  assert.equal(await p.inputValue('.expr-rename-custom'), 'shield');
  await p.keyboard.press('Escape');
  const png = await p.locator('.expr-row').first().screenshot();
  await p.click('#exprUpload');
  await p.setInputFiles('#exprImportFile', { name: 'test.png', mimeType: 'image/png', buffer: png });
  await p.waitForSelector('#exprSaveSwap:enabled');
  assert.ok(await p.isHidden('#exprPublish'));
  assert.ok(await p.isEnabled('#exprImportSave'));
  assert.equal(p.writes.length, 0);
});

for (const engine of [undefined, webkit]) {
  const browser = engine ? 'WebKit' : 'Chromium';
  test('Soundboard refreshes observed plays without replacing the search or rereading Discord ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.clock.install({ time: Date.parse('2026-12-14T07:30:00Z') });
    let inventory = 0, plays = 0, refused = false;
    p.on('request', req => { if (new URL(req.url()).pathname === '/api/expressions') inventory++; });
    await p.route('**/api/expressions/sound-usage?*', async route => {
      if (refused) return route.fulfill({ status: 503, json: { error: 'busy' } });
      const url = new URL(route.request().url());
      assert.ok(url.searchParams.get('ids').split(',').includes('200000000000000001'));
      await route.fulfill({ json: {
        guildID: url.searchParams.get('guildId'), online: true, channelName: plays ? 'Music <room>' : null,
        sounds: { '200000000000000001': { totalUses: 57 + plays, uses30d: 22 + plays,
          uses60d: 39 + plays, uses90d: 51 + plays, lastUsedAt: '2026-12-14T07:29:00Z' } }
      } });
    });
    await p.goto('/#expressions');
    await p.click('#expr-soundboard');
    await p.locator('#exprTracking').filter({ hasText: 'Tracking paused' }).waitFor();
    await p.locator('.expr-row-check').first().check();
    await p.focus('#exprSearch');
    await p.keyboard.type('air');
    plays = 1;
    await p.clock.fastForward(5000);
    await p.locator('.expr-row').filter({ hasText: '23 plays in 30 days' }).waitFor();
    assert.match(await p.innerText('#exprTracking'), /Music <room> only/);
    assert.equal(await p.evaluate(() => document.activeElement.id), 'exprSearch');
    assert.equal(await p.inputValue('#exprSearch'), 'air');
    assert.equal(await p.isChecked('.expr-row-check'), true);
    assert.match(await p.textContent('.expr-bulk-actions .expr-totals'), /34 plays/);
    refused = true;
    await p.clock.fastForward(5000);
    await p.locator('#exprTracking').filter({ hasText: 'Couldn’t update' }).waitFor();
    assert.match(await p.innerText('.expr-row'), /23 plays/);
    await p.focus('.expr-row-check');
    refused = false;
    plays = 2;
    await p.clock.fastForward(5000);
    await p.locator('.expr-row').filter({ hasText: '24 plays' }).waitFor();
    assert.equal(await p.evaluate(() => document.activeElement.matches('.expr-row-check:checked')), true);
    await p.click('#expr-vault');
    assert.match(await p.innerText('#exprResults'), /24 plays/);
    assert.equal(inventory, 1);
    await p.click('#expr-emojis');
    assert.equal(await p.evaluate(() => SwiftBotLifecycle.activeTimerCount('expressions')), 0);
    assert.equal(p.writes.length, 0);
  });

  test('Soundboard isolates late plays by server and stops checks on exit ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(1440);
    let release;
    const delayed = new Promise(resolve => { release = resolve; });
    await p.route('**/api/expressions/sound-usage?*', async route => {
      const guildID = new URL(route.request().url()).searchParams.get('guildId');
      const first = guildID === '123456789012345678';
      if (first) await delayed;
      await route.fulfill({ json: { guildID, online: true, channelName: first ? 'Old room' : 'New room', sounds: {} } });
    });
    await p.goto('/#expressions');
    const read = p.waitForRequest('**/api/expressions/sound-usage?*');
    await p.click('#expr-soundboard');
    await read;
    await p.selectOption('#exprGuildSelect', '234567890123456789');
    await p.locator('#exprTracking').filter({ hasText: 'New room' }).waitFor();
    release();
    await p.click('#expr-vault');
    assert.match(await p.innerText('#exprTracking'), /New room/);
    assert.equal(await p.evaluate(() => SwiftBotLifecycle.activeTimerCount('expressions')), 1);
    await p.goto('/#commands');
    await p.waitForFunction(() => SwiftBotLifecycle.getActiveView() === 'commands');
    assert.equal(await p.evaluate(() => SwiftBotLifecycle.activeTimerCount('expressions')), 0);
    await p.goto('/#expressions');
    await p.locator('#exprTracking').filter({ hasText: 'New room' }).waitFor();
    assert.equal(p.writes.length, 0);
  });
}

for (const engine of [undefined, webkit]) {
  const browser = engine ? 'WebKit' : 'Chromium';
  test('Asset layouts share account preferences, sorting, filters and selection ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440);
    await p.goto('/#expressions');
    await p.focus('#exprGrid');
    await p.keyboard.press('ArrowRight');
    await p.waitForSelector('#exprList[aria-checked=true]:focus');
    assert.equal(await p.locator('#exprLayout [tabindex="0"]').count(), 1);
    await p.locator('.expr-row-check').first().check();
    await p.click('#exprGrid');
    assert.equal(await p.locator('.expr-row-check:checked').count(), 1);
    await p.click('#exprList');
    await p.reload();
    await p.waitForSelector('.expr-gallery.is-list .expr-row');
    await p.click('#exprFiltersToggle');
    await p.selectOption('#exprSort', 'type');
    assert.equal(await p.locator('.expr-type').first().innerText(), 'Static');
    await p.selectOption('#exprSort', 'backup');
    assert.equal(await p.locator('.expr-row').first().locator('[data-backup-one]').count(), 1);
    await p.click('[data-filter-chip=animated]');
    assert.equal(await p.locator('.expr-row').count(), 2);
    await p.click('#expr-soundboard');
    await p.click('#exprFiltersToggle');
    await p.selectOption('#exprSort', 'type');
    assert.match(await p.locator('.is-list .expr-row').first().innerText(), /Bruh/);
    await p.click('#expr-vault');
    assert.equal(await p.locator('.is-list .expr-row').count(), 2);
    await p.click('#exprGrid');
    assert.equal(await p.locator('.is-list .expr-row').count(), 0);
    await p.reload();
    await p.waitForSelector('#exprGrid[aria-checked=true]');
    assert.equal(p.writes.length, 0);
  });

  test('Asset recommendations preserve dismissal scope and require confirmation ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440, 'dark');
    await p.goto('/#expressions');
    await p.click('#exprCardInsights');
    const swap = p.locator('[data-recommendation=swap]');
    assert.match(await swap.innerText(), /image_20261214.*crown_react/s);
    await swap.locator('[data-dismiss-recommendation]').click();
    assert.equal(await swap.count(), 0);
    await p.keyboard.press('Escape');
    await p.reload();
    await p.click('#expr-soundboard');
    await p.click('#exprCardInsights');
    assert.match(await swap.innerText(), /sound_001.*Xmas Bells/s);
    await swap.locator('[data-review-recommendation]').click();
    assert.match(await p.innerText('#exprSwapSummary'), /sound_001 with Xmas Bells/);
    assert.match(await p.innerText('#modalBody'), /Needs backup.*plays in 30 days.*same slot/s);
    await p.keyboard.press('Escape');
    await p.click('#expr-emojis');
    await p.click('#exprCardInsights');
    assert.equal(await swap.count(), 0);
    await p.click('#exprRestoreIdeas');
    await swap.locator('[data-review-recommendation]').click();
    assert.equal(await p.inputValue('[name=exprSwapChoice]:checked'), 'v-0001');
    await p.keyboard.press('Escape');
    await p.click('#exprCardInsights');
    await p.locator('[data-recommendation=archive] [data-review-recommendation]').first().click();
    await p.waitForSelector('#confirmDestructive');
    assert.match(await p.innerText('#modalBody'), /Preview server/);
    await p.keyboard.press('Escape');
    assert.equal(p.writes.length, 0);
    await p.click('#exprCardInsights');
    await p.locator('[data-recommendation=backup] [data-review-recommendation]').first().click();
    await p.waitForSelector('#modalOverlay.active', { state: 'detached' });
    assert.deepEqual(p.writes.map(r => r.postDataJSON().action), ['backupEmoji']);
  });
}

test('Asset library distinguishes visible from all matching results and blocks hidden actions', async t => {
  const { open } = await fixture(t);
  const p = await open(430);
  await p.goto('/');
  await overrideRead(p, '/api/expressions', data => {
    data.emojis = Array.from({ length: 55 }, (_, i) => ({
      ...data.emojis[2], id: String(i + 1), name: 'sample_' + i, isBackedUp: false, vaultID: null
    }));
  });
  await p.goto('/#expressions');
  await p.click('#exprSelectAll');
  assert.equal(await p.locator('.expr-row-check:checked').count(), 48);
  await p.click('#exprSelectMatching');
  assert.equal(await p.locator('.expr-row-check:checked').count(), 55);
  await p.fill('#exprSearch', 'sample_54');
  assert.match(await p.innerText('.expr-bulk-label'), /54 hidden/);
  assert.equal(await p.isDisabled('[data-bulk=archive]'), true);
  await p.click('#exprVisibleOnly');
  await p.click('[data-bulk=archive]');
  assert.match(await p.innerText('#modalBody'), /sample_54/);
  await p.keyboard.press('Escape');
  assert.equal(p.writes.length, 0);
});

test('Asset library recovers from initial failure and empty results without enabling viewer writes', async t => {
  const { open } = await fixture(t);
  const p = await open(320);
  let retries = 0;
  await p.route('**/api/expressions', async route => {
    if (!retries++) return route.fulfill({ status: 503, json: { error: 'Unavailable' } });
    const response = await route.fetch();
    const json = await response.json();
    json.isFailoverManagedNode = true;
    await route.fulfill({ json });
  });
  await p.goto('/#expressions');
  await p.click('#expressionsWorkspaceReadNotice button');
  await p.waitForSelector('.expr-row');
  await p.click('#exprList');
  assert.equal(await p.locator('#exprUpload, [data-menu-toggle], [data-backup-one], .expr-row-check').count(), 0);
  await p.fill('#exprSearch', 'no-matches-in-this-library');
  await p.click('#exprResetFilters');
  await p.click('#exprCardInsights');
  assert.equal(await p.locator('[data-recommendation=archive], [data-recommendation=swap], [data-recommendation=names], [data-recommendation=backup]').count(), 0);
  assert.equal(p.writes.length, 0);
});

test('Asset name review keeps the current sound volume and reset restores grid preferences', async t => {
  const { open } = await fixture(t);
  const p = await open(390, 'dark');
  await p.route('**/api/expressions/analyze-names', route => route.fulfill({ json: {
    suggestions: [{ targetID: '200000000000000003', currentName: 'sound_001', suggestedNames: ['crickets'],
      reason: 'Generic filename', source: 'heuristic' }]
  } }));
  await p.goto('/#expressions');
  await p.click('#expr-soundboard');
  await p.click('#exprList');
  await p.click('#exprCardInsights');
  await p.click('[data-recommendation=names] [data-review-recommendation]');
  await p.waitForSelector('.expr-rename-custom');
  assert.doesNotMatch(await p.innerText('#modalBody'), /Apple Intelligence/);
  assert.equal(p.writes.length, 0);
  await p.fill('.expr-rename-custom', 'night sounds');
  await p.click('.expr-rename-apply');
  await p.waitForSelector('#modalOverlay.active', { state: 'detached' });
  assert.deepEqual(p.writes.map(r => r.postDataJSON()), [{
    action: 'updateSound', guildID: '123456789012345678', id: '200000000000000003', name: 'night sounds', volume: 0.65
  }]);
  await p.goto('/#userprefs');
  await p.click('#prefsReset');
  await p.goto('/#expressions');
  await p.waitForSelector('#exprGrid[aria-checked=true]');
});

for (const engine of [undefined, webkit]) {
  const browser = engine ? 'WebKit' : 'Chromium';
  test('Sweep manual rows simulate directly and confirm live candidates without opening the editor ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1194, 'dark');
    const preview = {id:'fresh', dryRun:true, scanned:300, matched:17, suppressed:4, executed:0};
    const runs = [];
    await p.route('**/api/sweep/policy/preview', r => r.fulfill({json:{report:{...preview, ...r.request().postDataJSON()}}}));
    await p.route('**/api/sweep/policy/run', r => {
      const body = r.request().postDataJSON();
      runs.push(body);
      return r.fulfill({json:{report:{...preview, dryRun:!body.simulationID, executed:body.simulationID ? 17 : 0}}});
    });
    await p.goto('/#sweep');
    await p.waitForLoadState('networkidle');
    const manual = p.locator('[data-sweep-run]');
    await manual.first().focus();
    await p.keyboard.press('Enter');
    await p.waitForSelector('#confirmCancel:focus');
    assert.match(await p.innerText('#confirmOverlay'), /Permanently delete 17/);
    assert.equal(await p.isVisible('#sweepEditorBody'),false);
    await p.keyboard.press('Escape');
    assert.equal(runs.length,0);
    await manual.first().click();
    await p.click('#confirmOK');
    await p.waitForSelector('#message.success');
    assert.equal(runs[0].simulationID,'fresh');
    await manual.last().click();
    await p.getByText(/Simulation complete/).waitFor();
    assert.equal(runs.length,2);
    assert.equal(runs[1].simulationID,undefined);
    assert.equal(await p.isVisible('#modalOverlay'),false);
  });

  test('Sweep offers one confirmed live run for a saved simulation and supports scheduled rows ' + browser, async t => {
    const {open} = await fixture(t, {engine});
    const p = await open(engine ? 390 : 1440);
    await p.goto('/components');
    await overrideRead(p, '/api/sweep', data => {
      const clear = data.policies.at(-1);
      clear.strategies = [{kind:'clearAll', target:{source:'everyone', pattern:'any'}}];
      clear.revision = 'r1';
    });
    const runs = [];
    await p.route('**/api/sweep/policy/run', route => {
      const body = route.request().postDataJSON();
      runs.push(body);
      return route.fulfill({json:{report:{id:'sample-' + runs.length, policyID:body.policyID, revision:'r1',
        channelID:'t102', scanned:10, matched:7, suppressed:3, dryRun:!body.liveOnce, executed:body.liveOnce ? 7 : 0}}});
    });
    await p.goto('/#sweep');
    const buttons = p.locator('#sweepRulesList [data-sweep-run]');
    await buttons.first().waitFor();
    assert.equal(await buttons.count(), 4);
    assert.ok(await buttons.nth(1).isDisabled());
    const clear = buttons.last();
    const policyID = await clear.getAttribute('data-sweep-run');
    await clear.focus();
    await p.keyboard.press('Enter');
    await p.waitForSelector('#confirmCancel:focus');
    const prompt = await p.innerText('#confirmOverlay');
    assert.match(prompt, /Run live once/);
    assert.match(prompt, /Swift Lounge · #stream-chat/);
    assert.match(prompt, /Permanently delete 7/);
    assert.match(prompt, /Simulation only/);
    await p.keyboard.press('Escape');
    await p.waitForSelector('#message.success');
    assert.deepEqual(runs, [{policyID}]);
    await clear.click();
    await p.click('#confirmOK');
    await p.getByText('7 messages deleted.', {exact:true}).waitFor();
    assert.deepEqual(runs, [{policyID}, {policyID}, {policyID, simulationID:'sample-2', confirmChannelID:'t102', liveOnce:true}]);
    assert.equal(p.writes.length, 0);
    assert.match(await clear.locator('..').innerText(), /Simulation/);
  });

  test('Sweep rejects a stale simulation and never retries a refused live run ' + browser, async t => {
    const {open} = await fixture(t, {engine});
    const p = await open(834);
    const runs = [];
    await p.route('**/api/sweep/policy/run', route => {
      const body = route.request().postDataJSON();
      runs.push(body);
      if (body.liveOnce) return route.fulfill({status:400, json:{message:'Simulation expired.'}});
      return route.fulfill({json:{report:{id:'sample-' + runs.length, policyID:body.policyID,
        channelID:runs.length === 1 ? 'other' : 't102', dryRun:true, scanned:6, matched:0,
        suppressed:2, groups:[{kind:'keep',count:4}]}}});
    });
    await p.goto('/#sweep');
    const run = p.locator('[data-sweep-run]').last();
    await run.click();
    await p.waitForSelector('#message.error');
    assert.equal(await p.isVisible('#confirmOverlay'), false);
    await p.waitForLoadState('networkidle');
    await run.click();
    await p.waitForSelector('#confirmCancel:focus');
    assert.match(await p.innerText('#confirmMessage'), /2 protected · 4 retained/);
    assert.match(await p.innerText('#confirmMessage'), /No messages will be deleted/);
    await p.click('#confirmOK');
    await p.getByText('Simulation expired.', {exact:true}).waitFor();
    await p.waitForLoadState('networkidle');
    assert.ok(await run.isEnabled());
    assert.equal(runs.length, 3);
    assert.equal(runs[2].simulationID, 'sample-2');
    assert.equal(runs[2].liveOnce, true);
    assert.equal(p.writes.length, 0);
  });

  test('Sweep keeps the recommended project and source through edits and simulates again before saving ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 834 : 1440);
    const previews = [], saves = [];
    await p.route('**/api/sweep/draft/preview', route => {
      const body = route.request().postDataJSON();
      previews.push(body);
      return route.fulfill({json:{report:{id:'simulation-'+previews.length,policyID:body.id,policyName:body.name,
        scanned:300,dryRun:true,matched:42-body.strategies[0].keepCount,suppressed:0,groups:[
          {kind:'outside',count:258,reason:'Other projects'},{kind:'deferred',reason:'Limit',count:1}
        ]}}});
    });
    await p.route('**/api/sweep/policy/update', r => { saves.push(r.request().postDataJSON()); return r.fulfill({json:{ok:true}}); });
    await p.goto('/#sweep');
    await p.click('[data-suggestion-review]');
    assert.equal(await p.locator('[data-suggestion-review]').count(),1);
    await p.fill('#seName','Keep two CI updates');
    await p.click('#sweepEditorTry');
    await p.waitForSelector('#sweepReportBack');
    assert.match(await p.innerText('#modalBody'),/41 deletion candidates/);
    await p.click('#sweepReportBack');
    assert.equal(await p.inputValue('#seName'),'Keep two CI updates');
    await p.fill('#seKeep0','2');
    await p.click('#sweepEditorSave');
    await p.waitForSelector('#sweepConfirmSave');
    assert.match(await p.innerText('#modalBody'),/40 deletion candidates/);
    assert.equal(saves.length,0);
    await p.click('#sweepConfirmSave');
    await p.waitForSelector('#modalOverlay',{state:'hidden'});
    assert.equal(saves[0].simulationID,'simulation-2');
    assert.equal(saves[0].safety.dryRunOnly,true);
    assert.deepEqual(saves[0].strategies[0].target,{source:'webhook',sourceID:'887766554433221100',pattern:'numbered',value:'ShipHook SwiftBot build #'});
    assert.deepEqual(saves[0].strategies,previews[1].strategies);
  });

  test('Sweep separates stale, failed, paused and scanning states from empty results ' + browser, async t => {
    const {open} = await fixture(t,{engine});
    const p = await open(1194);
    await p.setViewportSize({width:1194,height:834});
    await p.goto('/components');
    await overrideRead(p,'/api/sweep', data => {
      data.observations.t100.error = 'Missing Read Message History';
      data.pausedGuildIDs = ['1001'];
      data.isScanningSuggestions = true;
      data.scanProgressTotal = 8;
      data.scanProgressDone = 4;
    });
    await p.goto('/#sweep');
    await p.waitForSelector('[data-sweep-run]:disabled');
    assert.match(await p.innerText('#sweepScan'),/4\/8/);
    await p.click('[data-sweep-section=analysis]');
    assert.match(await p.innerText('#sweepSuggestions'),/Stale/);
    assert.match(await p.innerText('#sweepSuggestions'),/Missing Read Message History/);
    await p.click('[data-observation=t100]');
    await p.waitForSelector('#sweepRescan');
    await p.keyboard.press('Escape');
    await p.click('[data-sweep-section=history]');
    await p.waitForSelector('[data-report-id]:visible');
    const empty = await open(390);
    await empty.goto('/components');
    await overrideRead(empty,'/api/sweep', data => Object.assign(data,{policies:[],observations:{},suggestions:[],recentReports:[],lastSuggestionScanAt:null}));
    await empty.goto('/#sweep');
    await empty.getByText('No Sweep rules yet').waitFor();
    assert.equal(await empty.locator('[data-sweep-run]').count(),0);
  });
}

for (const engine of [undefined, webkit]) {
  const browser = engine ? 'WebKit' : 'Chromium';
  test('Execution history keeps one cooldown, focus, filters and open details through refresh ' + browser, async t => {
    const {open} = await fixture(t,{engine});
    const p = await open(engine ? 390 : 1194,'dark');
    await p.goto('/#automations');
    const host = p.locator('#automationHistory');
    const rows = host.locator('[data-run]');
    await rows.first().waitFor();
    assert.equal(await rows.count(),5);
    assert.equal(await host.locator('summary,details').count(),0);
    assert.match(await rows.first().innerText(),/Message sent to #announcements/);
    await rows.first().focus();
    await p.keyboard.press('Enter');
    assert.match(await host.innerText(),/At least one condition matched/);
    await host.getByRole('button',{name:'Edit rule'}).click();
    await p.waitForSelector('#automationEditorBody');
    await p.keyboard.press('Escape');
    await host.locator('[data-all]').click();
    assert.equal(await rows.count(),9);
    assert.equal(await rows.filter({hasText:'Cooldown active'}).count(),1);
    assert.equal(await host.locator('.run-date').count(),3);
    assert.equal(await host.locator('.run-state').evaluateAll(es => new Set(es.map(e=>e.textContent)).size),6);
    const filter = host.getByLabel('Run status');
    await filter.selectOption('Failed');
    const search = host.getByRole('searchbox');
    await search.pressSequentially('highlights');
    assert.equal(await rows.count(),1);
    const row = rows.first();
    await row.focus();
    await p.keyboard.press('Space');
    assert.match(await host.innerText(),/Branch inactive/);
    assert.match(await host.innerText(),/No longer available/);
    assert.equal(await host.getByText('Edit rule').count(),0);
    await host.locator('[data-diagnostic]').click();
    const copy = host.locator('[data-copy]');
    await copy.focus();
    const before = await copy.evaluate(e => e.getBoundingClientRect().top);
    await p.evaluate(() => {
      const data = automationData.automation;
      data.diagnostics.unshift({...data.diagnostics[0],id:'arrival',updatedAt:new Date().toISOString()});
      renderAutomationsView('automation');
    });
    await host.locator('[data-updates]').waitFor();
    assert.ok(await copy.evaluate(e => e === document.activeElement));
    assert.equal(await copy.evaluate(e => e.getBoundingClientRect().top),before);
    await host.locator('[data-updates]').click();
    assert.equal(await search.inputValue(),'highlights');
    assert.equal(await filter.inputValue(),'Failed');
    assert.equal(await row.getAttribute('aria-expanded'),'true');
    await search.fill('missing rule');
    await host.getByText('Reset filters').click();
    assert.equal(await rows.count(),10);
    assert.equal(await p.locator('.content').evaluate(e=>e.scrollWidth > e.clientWidth),false);
    assert.equal(p.writes.length,0);
  });

  test('Execution history handles legacy, empty, private and high-volume samples ' + browser, async t => {
    const {open} = await fixture(t,{engine});
    const p = await open(320);
    await p.goto('/components');
    await overrideRead(p,'/api/automations?category=automation',data => {
      data.diagnostics = Array.from({length:99},(_,i) => ({...data.diagnostics[0],id:'batch-' + i,
        updatedAt:new Date(Date.parse(data.diagnostics[0].updatedAt) - i * 3600000).toISOString()}));
      Object.assign(data.diagnostics[0],{ruleName:'<img src=x> '+ 'Long'.repeat(60),status:'Failed',
        errors:['Request failed https://example.invalid/private-path Bearer private-key ' + 'error'.repeat(120)],
        event:{content:'private-message'},aiOutput:'private-output',traces:[]});
    });
    await p.goto('/#automations');
    const host = p.locator('#automationHistory');
    await host.locator('[data-all]').click();
    assert.equal(await host.locator('[data-run]').count(),100);
    await host.locator('[data-run]').first().click();
    await host.locator('[data-diagnostic]').click();
    assert.doesNotMatch(await host.textContent(), /private-|Invalid Date/);
    assert.equal(await host.locator('img').count(),0);
    await p.evaluate(() => Object.defineProperty(navigator,'clipboard',{value:{
      writeText: async text => { window.fixtureCopy = text; }
    }}));
    await host.getByRole('button',{name:'Copy diagnostics'}).click();
    const copied = await p.evaluate(() => window.fixtureCopy);
    assert.equal(copied, await host.locator('pre').innerText());
    assert.doesNotMatch(copied,/private-/);
    const position = await host.locator('pre').evaluate(el => el.getBoundingClientRect().top);
    await p.evaluate(() => {
      automationData.automation.diagnostics.pop();
      renderAutomationsView('automation');
    });
    await host.getByRole('button',{name:'Show updates'}).waitFor();
    assert.equal(await host.locator('pre').evaluate(el => el.getBoundingClientRect().top),position);
    assert.equal(await p.locator('.content').evaluate(e=>e.scrollWidth > e.clientWidth),false);
    await p.click('#hub-events');
    await p.waitForSelector('#eventsHistory .ub-empty');
    await p.click('#hub-moderation');
    await p.waitForSelector('#moderationHistory [data-run]');
    assert.match(await p.innerText('#moderationHistory'),/Message deleted/);
    assert.equal(p.writes.length,0);
  });

  test('Sweep history separates simulated candidates and confirmed deletions ' + browser, async t => {
    const {open} = await fixture(t,{engine});
    const p = await open(834);
    await p.goto('/#sweep');
    await p.click('[data-sweep-section=history]');
    const host = p.locator('#sweepAuditList');
    const simulation = host.locator('[data-run]').filter({hasText:'Simulation'}).first();
    await simulation.click();
    assert.match(await simulation.innerText(),/2 deletion candidates/);
    assert.doesNotMatch(await simulation.innerText(),/deleted/);
    await host.locator('[data-diagnostic]').click();
    assert.doesNotMatch(await host.locator('pre').innerText(),/author|preview|content|actions|summary/i);
    await host.getByText('View report').click();
    await p.waitForSelector('#modalOverlay.active');
    await p.keyboard.press('Escape');
    assert.match(await host.innerText(),/31 messages deleted/);
    assert.equal(p.writes.length,0);
  });
}

for (const engine of [undefined, webkit]) {
  const browser = engine ? 'WebKit' : 'Chromium';
  test('Suggestion inspection keeps the draft, isolates switches and restores focus ' + browser, async t => {
    const { open } = await fixture(t, {engine});
    const p = await open(1580);
    await p.goto('/components');
    await overrideRead(p, '/api/sweep', data => {
      data.suggestions[1].createdAt = data.suggestions[0].createdAt;
      data.suggestions[1].projection = null;
      data.suggestions[1].title = 'Review another channel';
      data.suggestions[1].channelName = 'long-discord-channel-'.repeat(8);
    });
    await p.goto('/#sweep');
    const buttons = p.locator('[data-suggestion-review]');
    await buttons.first().focus();
    await p.evaluate(() => loadSweep());
    assert.ok(await buttons.first().evaluate(el => el === document.activeElement));
    await p.keyboard.press('Enter');
    await p.waitForSelector('#detailInspector[role=region]');
    assert.equal(await buttons.first().getAttribute('aria-expanded'), 'true');
    assert.match(await p.innerText('#detailInspector'), /Deletion candidates\s+39/);
    await p.fill('#seName', 'My draft');
    await p.selectOption('#suggestionSchedule', {label:'Every 3 hours'});
    await buttons.last().click();
    assert.match(await p.innerText('#detailInspector'), /Preview unavailable/);
    assert.equal(await buttons.first().getAttribute('aria-expanded'), 'false');
    await buttons.first().click();
    assert.equal(await p.inputValue('#seName'), 'My draft');
    assert.equal(await p.innerText('#suggestionSchedule option:checked'), 'Every 3 hours');
    for (const width of [1200,1199,1081,1079,1024,881,879,821,819,768,641,639,390,320]) {
      await p.setViewportSize({width,height:780});
      await p.waitForSelector('#detailInspector[role=' + (width < 1200 ? 'dialog' : 'region') + ']');
      assert.equal(await p.locator('#appShell').evaluate(el => el.inert), width < 1200);
      assert.equal(await p.inputValue('#seName'), 'My draft');
      assert.ok(await p.locator('.detail-content').evaluate(el => el.scrollWidth <= el.clientWidth));
    }
    await p.focus('[data-close-detail]');
    await p.keyboard.press('Shift+Tab');
    await p.waitForSelector('#sweepDismiss:focus');
    await p.keyboard.press('Escape');
    assert.ok(await buttons.first().evaluate(el => el === document.activeElement));
    assert.equal(p.writes.length, 0);
    p.writeStatus = 503;
    const toggle = p.locator('[data-policy-enabled]').first();
    await toggle.press('Space');
    await p.waitForSelector('#saveStatusPill[data-state=error]');
    assert.ok(await toggle.isChecked());
    assert.equal(await p.locator('#detailInspector,#modalOverlay.active').count(), 0);
    await buttons.first().click();
    await p.click('#sweepDismiss');
    await p.waitForSelector('#detailInspector [role=alert]:not(:empty)');
    assert.equal(await p.inputValue('#seName'), 'My draft');
    await p.click('[data-continue]');
    assert.equal(await p.inputValue('#modalBody #seName'), 'My draft');
    assert.equal(await p.inputValue('#seInterval'), '180');
    await p.keyboard.press('Escape');
    await buttons.first().click();
    assert.equal(await p.locator('#seName').count(), 1);
    assert.equal(await p.inputValue('#seName'), 'My draft');
    assert.equal(p.writes.length, 2);
  });

  test('Automation editor switches retain the draft and keyboard focus ' + browser, async t => {
    const {open} = await fixture(t,{engine});
    const p = await open(320);
    await p.goto('/#automations');
    await p.locator('#automationsRules .ub-item-main').first().click();
    await p.fill('#autoName','Local changes');
    await p.press('#autoEnabled', 'Space');
    const embed = p.locator('[data-embed-toggle]').first();
    await embed.press('Space');
    await p.waitForSelector('[data-embed-toggle]:focus');
    assert.equal(await p.inputValue('#autoName'), 'Local changes');
    assert.equal(await p.isChecked('#autoEnabled'), false);
    await p.keyboard.press('Escape');
    assert.equal(p.writes.length, 0);
  });

  test('Sweep keeps a stale draft safe and retries only the read after dismissal ' + browser, async t => {
    const {open} = await fixture(t,{engine});
    const p = await open(1440);
    await p.goto('/#sweep');
    const review = p.locator('[data-suggestion-review]').first();
    for (let i = 0; i < 6; i++) {
      await review.click();
      await p.keyboard.press('Escape');
      assert.equal(await p.locator('.detail-layer').count(), 0);
    }
    await review.click();
    await p.fill('#seName', 'Retained');
    await p.evaluate(() => loadSweep());
    assert.equal(await p.inputValue('#seName'), 'Retained');
    await p.route('**/api/sweep', route => route.fulfill({status:503, json:{error:'offline'}}), {times:1});
    await p.click('#sweepDismiss');
    await p.waitForSelector('#sweepRulesListReadNotice button');
    assert.equal(await p.locator('#detailInspector').count(), 0);
    await overrideRead(p, '/api/sweep', data => {
      for (const s of data.suggestions) s.createdAt = '2020-01-01T00:00:00Z';
    });
    await p.click('#sweepRulesListReadNotice button');
    await p.waitForSelector('#sweepFindings:has-text("expired")');
    assert.equal(await review.count(), 0);
    assert.equal(p.writes.length, 1);
  });

  test('Activity follows a rotating log and leaves focus in search on expiry ' + browser, async t => {
    const {open} = await fixture(t,{engine});
    const p = await open(1440);
    await p.goto('/components');
    let rotation = 0;
    await overrideRead(p, '/api/activity?limit=400', data => {
      const entry = {...data.entries[0], id:'log-3', title:'Gateway connected'};
      data.entries = rotation === 0 ? [entry] : [{...entry, title:'Disconnected'}];
      if (rotation === 1) data.entries.push({...entry, id:'log-2'});
    });
    await p.goto('/#activity');
    await p.click('[data-activity-id]');
    rotation++;
    await p.evaluate(() => refreshActivity());
    assert.match(await p.innerText('[data-activity-id][aria-expanded=true]'), /Gateway connected/);
    rotation++;
    await p.focus('#activitySearch');
    await p.evaluate(() => refreshActivity());
    assert.equal(await p.locator('#detailInspector').count(),0);
    assert.ok(await p.isVisible('#activitySearch:focus'));
  });

  test('Lost read access removes cached details and allows a scoped retry ' + browser, async t => {
    const {open} = await fixture(t,{engine});
    const p = await open(1440);
    for (const [view, row, path, action] of [
      ['activity','[data-activity-id]','**/api/activity?*','#activityClear'],
      ['sweep','[data-suggestion-review]','**/api/sweep','#sweepNewRule']
    ]) {
      await p.goto('/#'+view);
      await p.locator(row).first().click();
      if (view === 'sweep') await p.fill('#seName', 'Private draft');
      await p.route(path, r => r.fulfill({status:403,json:{error:'forbidden'}}), {times:1});
      await p.evaluate(v => v === 'activity' ? refreshActivity() : loadSweep().catch(() => {}), view);
      assert.equal(await p.locator('#detailInspector, '+row).count(),0);
      assert.equal(await p.isVisible(action), false);
      await p.locator('.access-denied [role=alert]').filter({hasText:'access'}).getByText('Retry').click();
      await p.locator(row).first().click();
      assert.ok(await p.isVisible(action));
      if (view === 'sweep') assert.notEqual(await p.inputValue('#seName'), 'Private draft');
      await p.keyboard.press('Escape');
    }
    assert.equal(p.writes.length,0);
  });

  test('A late Activity refresh preserves the selected ID, query and route ' + browser, async t => {
    const {open} = await fixture(t,{engine});
    const p = await open(1440);
    await p.goto('/#activity');
    const failed = '[data-activity-id=a6]';
    await p.click(failed);
    let resume;
    const held = new Promise(resolve => { resume = resolve; });
    await p.route('**/api/activity?*', async route => {
      const json = await (await route.fetch()).json();
      await held;
      await route.fulfill({json:{...json, entries:json.entries.reverse()}});
    }, {times:1});
    const started = p.waitForRequest('**/api/activity?*');
    const refreshing = p.evaluate(() => refreshActivity());
    await started;
    await p.click('[data-activity-id=a1]');
    await p.locator('#activitySearch').pressSequentially('announce');
    resume();
    await refreshing;
    assert.equal(await p.inputValue('#activitySearch:focus'), 'announce');
    assert.match(await p.innerText('#detailInspector h3'), /announce join/);
    assert.equal(await p.getAttribute('[data-activity-id=a1]', 'aria-expanded'), 'true');
    await p.fill('#activitySearch','spacesuit');
    assert.match(await p.innerText('#detailInspector'), /outside the current filters/);
    await p.click(failed);
    await p.click('#sidebar [data-view=sweep]');
    assert.equal(await p.locator('#detailInspector').count(), 0);
    await p.goBack();
    await p.waitForSelector(failed);
    assert.equal(await p.inputValue('#activitySearch'), 'spacesuit');
    await p.click(failed);
    await p.route('**/api/test/expired', r => r.fulfill({status:401,json:{error:'unauthorized'}}));
    await p.evaluate(() => SwiftBotAPI.getJSON('/api/test/expired').catch(() => {}));
    await p.waitForSelector('#authNotice:visible');
    assert.equal(await p.locator('#detailInspector, [data-activity-id]').count(),0);
  });

  test('Expressions keeps the same toolbar across modes and clears live selections ' + browser, async t => {
    const {open} = await fixture(t,{engine});
    const p = await open(1440);
    await p.goto('/#expressions');
    await p.waitForSelector('#exprSelectAll');
    const geometry = () => p.evaluate(() => ['#exprGuildSelect','#exprUpload','.expr-overview','.expr-cap-bars',
      '.expr-destinations','#exprSearch','#exprSort','#exprFiltersToggle','#exprLayout','#exprSelectAll'].map(selector => {
      const {x,y,width,height} = document.querySelector(selector).getBoundingClientRect();
      return [selector,...[x,y,width,height].map(Math.round)];
    }));
    for (const width of [1440,1024,768,390,320]) {
      await p.setViewportSize({width,height:900});
      await p.click('[data-dest=emojis]');
      const before = await geometry();
      await p.click('#exprSelectAll');
      await p.waitForSelector('#exprBulkClear');
      await p.click('[data-dest=soundboard]');
      await p.waitForSelector('#exprTracking:has-text("only")');
      assert.equal(await p.locator('.expr-row-check:checked, #exprBulkClear').count(), 0);
      assert.deepEqual(await geometry(), before, 'mode geometry at ' + width);
    }
    assert.equal(p.writes.length, 0);
  });
}

function makeWav(name, durationSec, generator) {
  const sr = 48000;
  const n = Math.round(sr * durationSec);
  const pcm = Buffer.alloc(44 + n * 2);
  pcm.write('RIFF', 0);
  pcm.writeUInt32LE(pcm.length - 8, 4);
  pcm.write('WAVEfmt ', 8);
  pcm.writeUInt32LE(16, 16);
  pcm.writeUInt16LE(1, 20);
  pcm.writeUInt16LE(1, 22);
  pcm.writeUInt32LE(sr, 24);
  pcm.writeUInt32LE(sr * 2, 28);
  pcm.writeUInt16LE(2, 32);
  pcm.writeUInt16LE(16, 34);
  pcm.write('data', 36);
  pcm.writeUInt32LE(n * 2, 40);
  for (let i = 0; i < n; i++) {
    const s = Math.max(-1, Math.min(1, generator(i / sr, i, sr)));
    pcm.writeInt16LE(Math.round(s * 32767), 44 + i * 2);
  }
  return { name, mimeType: 'audio/wav', buffer: pcm };
}

for (const engine of [undefined, webkit]) {
  const browser = engine ? 'WebKit' : 'Chromium';
  test('Sound editor saves exactly the typed interval and moves it intact ' + browser, async t => {
    const {open} = await fixture(t, {engine});
    const p = await open(390, 'dark');
    await p.goto('/#expressions');
    await p.click('#expr-soundboard');
    assert.match(await p.innerText('.expr-used'), /3 of 24 used/);
    assert.match(await p.locator('[data-edit-sound]').first().innerText(), /Name & volume/);
    await p.selectOption('#exprScopeJump', 'vault');
    await p.click('[data-edit-sound]');
    await p.click('#exprRevision');
    await p.waitForSelector('#exprWave');
    assert.equal(await p.innerText('#exprImportSave'), 'Save new version');
    assert.match(await p.innerText('#exprDestination'), /Live sounds stay unchanged/);
    await p.keyboard.press('Escape');
    await p.click('#exprUpload');
    const clip = makeWav('long.wav', 60, time => time >= 2 && time < 4 ? 0.4 : -0.4);
    await p.setInputFiles('#exprImportFile', clip);
    await p.waitForSelector('#exprWave');
    assert.match(await p.innerText('#modalSubtitle'), /Preview server/);
    assert.match(await p.innerText('#exprDestination'), /private.*Preview server/);
    assert.equal(await p.innerText('#exprPublish'), 'Add to server');
    assert.ok((await p.locator('#exprImportVol').boundingBox()).height >= 24);
    const bounds = () => Promise.all(['#exprStartInput', '#exprEndInput'].map(id => p.inputValue(id)));
    await p.focus('#exprMove');
    await p.keyboard.press('End');
    assert.deepEqual(await bounds(), ['54.80', '60.00']);
    await p.keyboard.press('Shift+ArrowLeft');
    assert.deepEqual(await bounds(), ['54.70', '59.90']);
    await p.click('#exprTrimReset');
    const rect = await p.locator('#exprWave').boundingBox();
    const x = rect.x + 8 + (rect.width - 16) * 2.6 / 60;
    await p.mouse.move(x, rect.y + 50);
    await p.mouse.down();
    await p.mouse.move(x + 60, rect.y + 50, {steps: 4});
    await p.mouse.up();
    const [start, end] = (await bounds()).map(Number);
    assert.ok(start > 0 && Math.abs(end - start - 5.2) < 0.01);
    await p.click('#exprTrimReset');
    const enter = async (id, value) => {
      await p.fill(id, value);
      await p.keyboard.press('Enter');
      assert.equal(await p.evaluate(() => document.activeElement.id), id.slice(1));
    };
    await enter('#exprStartInput', '23.00');
    assert.match(await p.innerText('#exprTrimNotice'), /Start unchanged/);
    await enter('#exprStartInput', '1,75');
    assert.equal(await p.inputValue('#exprStartInput'), '1.75');
    await enter('#exprStartInput', '2.00');
    await enter('#exprEndInput', '4.00');
    assert.deepEqual(await bounds(), ['2.00', '4.00']);
    assert.equal(await p.innerText('#exprTime'), '0.00 / 2.00 s');
    await p.focus('#exprModeEdited');
    await p.keyboard.press('ArrowLeft');
    assert.equal(await p.locator('#exprPreviewMode [tabindex="0"]').count(), 1);
    assert.equal(await p.getAttribute('#exprModeOriginal', 'aria-pressed'), 'true');
    await p.click('#exprBoardPreview');
    assert.equal(await p.getAttribute('#exprModeEdited', 'aria-pressed'), 'true');
    await p.click('#exprImportSave');
    await p.waitForSelector('#modalOverlay.active', {state:'detached'});
    const pcm = Buffer.from(p.writes.at(-1).postDataJSON().mediaBase64, 'base64');
    assert.equal(pcm.length, 2 * 48000 * 2);
    assert.ok(pcm.readInt16LE(0) > 0 && pcm.readInt16LE(pcm.length - 2) > 0);
  });

  test('Sound editor guards replacement, skip and pending input without false discards ' + browser, async t => {
    const {open} = await fixture(t, {engine});
    const p = await open(390);
    await p.goto('/#expressions');
    await p.click('#expr-soundboard');
    const first = makeWav('first.wav', 2, () => 0.2);
    const second = makeWav('second.wav', 1, () => 0.1);
    await p.click('#exprUpload');
    await p.setInputFiles('#exprImportFile', [first, second]);
    await p.waitForSelector('#exprWave');
    await p.fill('#exprVolText', '65');
    await p.keyboard.press('Escape');
    await p.click('#confirmCancel');
    assert.equal(await p.inputValue('#exprImportVol'), '65');
    await p.fill('#exprImportName', 'Keep this');
    const drop = bytes => p.locator('#exprDrop').evaluate((el, bytes) => {
      const dataTransfer = new DataTransfer();
      if (bytes) dataTransfer.items.add(new File([new Uint8Array(bytes)], 'new.wav', {type:'audio/wav'}));
      else dataTransfer.setData('text/plain', 'just text');
      el.dispatchEvent(new DragEvent('drop', {dataTransfer, bubbles:true, cancelable:true}));
    }, bytes);
    await drop(null);
    assert.equal(await p.inputValue('#exprImportName'), 'Keep this');
    await drop([1,2,3]);
    await p.waitForSelector('#editorError');
    assert.equal(await p.inputValue('#exprImportName'), 'Keep this');
    await drop(Array.from(makeWav('tiny.wav', 0.1, () => 0).buffer));
    await p.click('#confirmCancel');
    assert.equal(await p.inputValue('#exprImportName'), 'Keep this');
    await p.click('#exprSkip');
    await p.click('#confirmCancel');
    assert.equal(await p.inputValue('#exprImportName'), 'Keep this');
    await p.click('#exprSkip');
    await p.click('#confirmOK');
    await p.waitForSelector('#exprWave');
    assert.equal(await p.inputValue('#exprImportName'), 'second');
    await p.fill('#exprStartInput', '0.3');
    await p.keyboard.press('Tab');
    await p.click('#exprTrimReset');
    await p.keyboard.press('Escape');
    assert.equal(await p.isVisible('#modalOverlay'), false);
    assert.equal(p.writes.length, 0);
  });

  test('Sound editor handles audio edge cases, Smart Trim, emoji picker and controls ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(engine ? 390 : 1440, engine ? 'dark' : 'light');
    await p.goto('/#expressions');
    await p.click('#expr-soundboard');

    // 1. Very short clip (0.2s) + fade clamping + emoji picker + soundboard preview + repeated open/close
    await p.click('#exprUpload');
    await p.setInputFiles('#exprImportFile', makeWav('tiny.wav', 0.2, t => 0.4 * Math.sin(t * 2 * Math.PI * 440)));
    await p.waitForSelector('#exprWave');
    assert.equal(await p.inputValue('#exprStartInput'), '0.00');
    assert.equal(await p.inputValue('#exprEndInput'), '0.20');
    await p.click('#exprFade');
    await p.selectOption('#exprFadeMs', '500');
    assert.match(await p.innerText('#exprFadeLimit'), /100 ms per side/);
    await p.click('#exprEmojiTrigger');
    await p.fill('#exprEmojiCustom', 'é');
    assert.equal(await p.getAttribute('#exprEmojiCustom', 'aria-invalid'), 'true');
    assert.equal(await p.inputValue('#exprImportEmoji'), '');
    await p.fill('#exprEmojiCustom', '👨‍👩‍👧‍👦');
    assert.equal(await p.inputValue('#exprImportEmoji'), '👨‍👩‍👧‍👦');
    await p.fill('#exprEmojiCustom', '');
    assert.equal(await p.inputValue('#exprImportEmoji'), '');
    await p.click('[data-pick-emoji="🔥"]');
    assert.equal(await p.inputValue('#exprImportEmoji'), '🔥');
    assert.match(await p.innerText('#exprBoardPreview'), /🔥/);
    await p.click('#exprEmojiTrigger');
    await p.click('#exprEmojiClear');
    assert.equal(await p.inputValue('#exprImportEmoji'), '');
    await p.click('#exprEmojiTrigger');
    await p.keyboard.press('Escape');
    // Closing popover via Escape must leave the sound editor open.
    assert.equal(await p.locator('#modalOverlay.active').count(), 1);
    await p.click('#exprBoardPreview');
    await p.click('#exprLoop');
    assert.equal(await p.getAttribute('#exprLoop', 'aria-pressed'), 'true');
    // Invalid timestamp recovers cleanly without corrupting state.
    await p.fill('#exprStartInput', 'abc');
    await p.locator('#exprStartInput').dispatchEvent('change');
    assert.equal(await p.inputValue('#exprStartInput'), '0.00');
    // Close via Cancel -> discard confirm
    await p.click('#modalFooter [data-action="hideModal"]');
    await p.waitForSelector('#confirmOverlay.active');
    await p.click('#confirmOK');
    await p.waitForSelector('#modalOverlay.active', { state: 'detached' });

    // 2. Speech-like clip shorter than 5.2s with leading and trailing silence
    await p.click('#exprUpload');
    const speech = makeWav('speech.wav', 3.4, t => (t > 0.7 && t < 2.4) ? 0.55 * Math.sin(t * 2 * Math.PI * 280) : 0);
    await p.setInputFiles('#exprImportFile', speech);
    await p.waitForSelector('#exprWave');
    await p.click('#exprSmartTrim');
    const ss = Number(await p.inputValue('#exprStartInput'));
    const se = Number(await p.inputValue('#exprEndInput'));
    assert.ok(ss >= 0.55 && ss <= 0.85, `speech start should trim leading silence, got ${ss}`);
    assert.ok(se >= 2.25 && se <= 2.60, `speech end should trim trailing silence, got ${se}`);
    // Dragging selected region preserves duration.
    const origDur = se - ss;
    const box = await p.locator('#exprWave').boundingBox();
    const midX = box.x + 8 + (box.width - 16) * (((ss + se) / 2) / 3.4);
    await p.mouse.move(midX, box.y + 60);
    await p.mouse.down();
    await p.mouse.move(midX + 40, box.y + 60, { steps: 3 });
    await p.mouse.up();
    const movedStart = Number(await p.inputValue('#exprStartInput'));
    const movedEnd = Number(await p.inputValue('#exprEndInput'));
    assert.ok(movedStart > ss, 'dragging region right should increase start');
    assert.ok(Math.abs((movedEnd - movedStart) - origDur) < 0.03, 'dragging region should preserve duration');
    // Discard edits
    await p.keyboard.press('Escape');
    await p.click('#confirmOK');
    await p.waitForSelector('#modalOverlay.active', { state: 'detached' });

    // 3. Long clip (8.0s) with isolated loud spike + sustained audio section -> Smart Trim picks sustained section
    await p.click('#exprUpload');
    const spikeClip = makeWav('spike.wav', 8.0, t => {
      if (t >= 0.30 && t < 0.308) return 0.99; // 8 ms isolated spike
      if (t >= 3.2 && t <= 7.0) return 0.5 * Math.sin(t * 2 * Math.PI * 360);
      return 0;
    });
    await p.setInputFiles('#exprImportFile', spikeClip);
    await p.waitForSelector('#exprWave');
    await p.click('#exprSmartTrim');
    const spStart = Number(await p.inputValue('#exprStartInput'));
    const spEnd = Number(await p.inputValue('#exprEndInput'));
    assert.ok(spStart > 2.5, `Smart Trim should pick sustained section instead of isolated spike, got ${spStart}`);
    assert.ok(spEnd - spStart <= 5.21);
    await p.keyboard.press('Escape');
    await p.click('#confirmOK');
    await p.waitForSelector('#modalOverlay.active', { state: 'detached' });

    // 4. Silent clip & quiet clip + save/export verification (normalise leaves silence safe)
    await p.click('#exprUpload');
    await p.setInputFiles('#exprImportFile', makeWav('silent.wav', 2.0, () => 0));
    await p.waitForSelector('#exprWave');
    await p.click('#exprSmartTrim');
    assert.equal(await p.inputValue('#exprStartInput'), '0.00');
    assert.equal(await p.inputValue('#exprEndInput'), '2.00');
    await p.click('#exprImportSave');
    await p.waitForSelector('#expr-vault[aria-selected=true]');
    const silentPcm = Buffer.from(p.writes[0].postDataJSON().mediaBase64, 'base64');
    assert.equal(silentPcm.length, 192000);
    assert.equal(silentPcm.readInt16LE(1000), 0);

    // Quiet clip gets safely normalised upward on export.
    await p.click('#exprUpload');
    await p.setInputFiles('#exprImportFile', makeWav('quiet.wav', 1.0, t => 0.08 * Math.sin(t * 2 * Math.PI * 440)));
    await p.waitForSelector('#exprWave');
    await p.click('#exprImportSave');
    await p.waitForSelector('#modalOverlay.active', { state: 'detached' });
    const quietPcm = Buffer.from(p.writes[1].postDataJSON().mediaBase64, 'base64');
    let maxAbs = 0;
    for (let i = 0; i < quietPcm.length; i += 2) maxAbs = Math.max(maxAbs, Math.abs(quietPcm.readInt16LE(i)));
    assert.ok(maxAbs > 25000 && maxAbs <= 32767, `quiet clip should normalise safely, got peak ${maxAbs}`);

    // 5. Invalid/corrupted audio fails gracefully without closing or crashing
    await p.click('#exprUpload');
    await p.setInputFiles('#exprImportFile', { name: 'broken.wav', mimeType: 'audio/wav', buffer: Buffer.from('not a valid wav') });
    await p.waitForSelector('#exprProgress:has-text("decode")');
    assert.equal(await p.isDisabled('#exprImportSave'), true);
    await p.keyboard.press('Escape');
    await p.waitForSelector('#modalOverlay.active', { state: 'detached' });
    // No horizontal overflow
    assert.ok(await p.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1));
  });
}

for (const engine of [undefined, webkit]) {
  test('Auto-hide sidebar keeps the workspace and keyboard focus stable ' + (engine ? 'WebKit' : 'Chromium'), async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(1024);
    await p.goto('/#userprefs');
    const toggle = p.getByRole('checkbox', { name: 'Auto-hide sidebar' });
    const reveal = p.locator('#sidebarReveal');
    const sidebar = p.locator('#sidebar');
    const content = p.locator('#appShell > .content');
    const closed = () => p.locator('#sidebar[inert]:not(.open)').waitFor({ state: 'attached' });
    assert.equal(await toggle.isChecked(), false);
    assert.equal(await reveal.isVisible(), false);
    assert.ok((await content.boundingBox()).x > 0);
    const track = p.locator('#prefsAutoHideSidebar + .switch-track');
    const size = () => track.evaluate(el => [el.offsetWidth, el.offsetHeight]);
    const normal = await size();
    await toggle.focus();
    await p.keyboard.press('Space');
    await closed();
    assert.deepEqual(await size(), normal);
    assert.ok(await toggle.evaluate(el => el === document.activeElement));
    assert.equal((await content.boundingBox()).width, 1024);
    await p.reload();
    await reveal.waitFor();
    assert.equal(await toggle.isChecked(), true);
    await reveal.focus();
    await p.keyboard.press('Enter');
    await p.keyboard.press('Tab');
    assert.ok(await sidebar.locator(':focus').count());
    assert.ok(await content.evaluate(el => el.inert));
    await p.keyboard.press('Escape');
    assert.ok(await reveal.evaluate(el => el === document.activeElement));
    await p.mouse.move(1, 400);
    await p.waitForSelector('#sidebar.open');
    await p.click('#sidebar [data-view=commands]');
    await closed();
    assert.ok(await p.locator('#commandsView h1:focus').count());
    await p.click('#commandsSearch');
    await p.keyboard.type('pin');
    const bounds = await content.boundingBox();
    await p.mouse.move(1, 420);
    await p.waitForSelector('#sidebar.open');
    await p.mouse.move(100, 420);
    assert.deepEqual(await content.boundingBox(), bounds);
    assert.ok(await p.locator('#commandsSearch:focus').count());
    assert.equal(await sidebar.evaluate(el => getComputedStyle(el).transitionDuration), '0s');
    await p.mouse.move(810, 450);
    await closed();
    await p.keyboard.type('g');
    assert.equal(await p.inputValue('#commandsSearch'), 'ping');
    await p.setViewportSize({ width: 880, height: 800 });
    await p.click('#mobileMenu');
    assert.equal(await reveal.isVisible(), false);
    await p.click('#sidebarUserSettings');
    await closed();
    await p.setViewportSize({ width: 881, height: 800 });
    await reveal.waitFor();
    await p.click('#prefsReset');
    assert.equal(await toggle.isChecked(), false);
    assert.equal(await sidebar.evaluate(el => el.inert), false);
    assert.equal(await reveal.isVisible(), false);
    await p.reload();
    assert.equal(await toggle.isChecked(), false);
    assert.equal(p.writes.length, 0);
  });
}

for (const engine of [undefined, webkit]) {
  const browser = engine ? 'WebKit' : 'Chromium';
  test('Channel names and IDs render as text and shell polling stops at logout ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open();
    await p.goto('/#patchy');
    await p.waitForSelector('#patchyView .ub-item');
    const option = { id: 'abc" data-extra="xyz', name: '<b>Game & events</b>' };
    assert.deepEqual(await p.evaluate(opt => {
      const select = document.createElement('select');
      select.innerHTML = asOptions([opt], opt.id);
      return { id: select.value, name: select.options[0].textContent, extra: select.options[0].hasAttribute('data-extra') };
    }, option), { ...option, extra: false });
    const timers = () => p.evaluate(() => SwiftBotLifecycle.activeTimerCount('admin'));
    assert.equal(await timers(), 1);
    await p.evaluate(() => selectView('commands'));
    assert.equal(await timers(), 1);
    await p.evaluate(() => endSession(true));
    assert.equal(await timers(), 0);
  });
}

for (const engine of [undefined, webkit]) {
  const browser = engine ? 'WebKit' : 'Chromium';
  test('Settings cancels bot status follow-up on navigation ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open();
    await p.goto('/#settings');
    await p.click('#botStop');
    await p.click('#confirmOK');
    await p.waitForSelector('#message:has-text("Bot stopped")');
    assert.equal(await p.evaluate(() => SwiftBotLifecycle.activeTimerCount('settings') > 0), true);
    await p.click('#sidebar [data-view=commands]');
    assert.equal(await p.evaluate(() => SwiftBotLifecycle.activeTimerCount('settings')), 0);
    await p.route('**/api/status', route => route.fulfill({ json: { botStatus: 'stopped' } }));
    await p.click('#sidebar [data-view=settings]');
    await p.waitForSelector('#botStart:enabled');
    assert.equal(p.writes.filter(r => new URL(r.url()).pathname === '/api/bot/stop').length, 1);
  });

  test('Expiring a member session also closes the active Replay ' + browser, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open();
    await p.emulateMedia({ reducedMotion: 'no-preference' });
    await p.goto('/auth/discord/login?as=member');
    await p.click('[data-member-app=replay]');
    await p.click('#memberPlay');
    await p.waitForSelector('.rs-overlay');
    await p.evaluate(() => endSession(true));
    assert.equal(await p.locator('.rs-overlay').count(), 0);
    assert.equal(await p.evaluate(() => SwiftBotLifecycle.activeTimerCount(null)), 0);
  });
}
