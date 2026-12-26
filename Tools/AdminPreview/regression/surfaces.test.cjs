const test = require('node:test');
const assert = require('node:assert/strict');
const { fixture, webkit } = require('./fixture.cjs');

for (const engine of [undefined, webkit]) {
  const name = engine ? 'WebKit' : 'Chromium';
  test('Overview retries only weekly data and labels cached results accurately ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    let weekly = 0, overview = 0;
    p.on('request', request => { if (new URL(request.url()).pathname === '/api/overview') overview++; });
    await p.route('**/api/analytics?period=7d', route => ++weekly % 2
      ? route.fulfill({ status: 503, json: {} }) : route.fallback());
    await p.goto('/');
    const retry = '#weeklyMetricsReadNotice button';
    await p.waitForSelector(retry);
    assert.doesNotMatch(await p.innerText('#weeklyPeriod'), /cached/);
    await p.click(retry);
    await p.waitForSelector('.weekly-metric');
    assert.equal(overview, 1);
    await p.evaluate(() => loadOverviewUsage());
    assert.match(await p.innerText('#weeklyPeriod'), /cached/);
    assert.ok(await p.isVisible('.weekly-metric'));
    await p.click(retry);
    await p.waitForSelector('#weeklyMetricsReadNotice', { state: 'detached' });
    assert.doesNotMatch(await p.innerText('#weeklyPeriod'), /cached/);
    assert.equal(weekly, 4);
    assert.equal(overview, 1);
    assert.equal(p.writes.length, 0);
  });

  test('Overview keeps service severity, keyboard focus and expanded details on refresh ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open();
    await p.route('**/api/overview', async route => {
      const data = await (await route.fetch()).json();
      data.health.state = 'healthy';
      data.health.attention = [];
      await route.fulfill({ json: data });
    });
    await p.goto('/');
    await p.waitForSelector('#opsAttentionInline [data-review-view=patchy]');
    await p.click('#opsDiagnostics summary');
    await p.focus('[data-activity-filter=all]');
    await p.keyboard.press('ArrowRight');
    await p.evaluate(() => loadOverview());
    assert.equal(await p.getAttribute('#opsOverall', 'data-state'), 'critical');
    assert.match(await p.innerText('#opsOverallTitle'), /Needs attention/);
    assert.equal(await p.locator('#opsDiagnostics[open]').count(), 1);
    assert.equal(await p.locator('[data-activity-filter=voice]:focus[aria-pressed=true]').count(), 1);
    assert.equal(await p.locator('#overviewActivityFilters [tabindex="0"]').count(), 1);
    assert.equal(await p.locator('#opsRow, #weeklyInsights').count(), 0);
    assert.equal(p.writes.length, 0);
  });

  test('A refused logout keeps the active surface usable until sign-out succeeds ' + name, async t => {
    const { open } = await fixture(t, { engine });
    for (const member of [false, true]) {
      const p = await open(member ? 390 : 1440);
      const logout = member ? '#memberLogout' : '#sidebarLogout';
      const content = member ? '#memberPeriod' : '#cmdMaster';
      await p.goto(member ? '/auth/discord/login?as=member' : '/#commands');
      if (member) await p.click('[data-member-app=replay]');
      await p.waitForSelector(content);
      p.writeStatus = 503;
      await p.click(logout);
      await p.waitForSelector('#message:has-text("confirm sign-out")');
      assert.ok(await p.isVisible(content));
      assert.ok(await p.isEnabled(logout));
      assert.equal(await p.isVisible('#authScreen'), false);
      assert.equal(p.writes.length, 1);
      p.writeStatus = 0;
      await p.click(logout);
      await p.waitForSelector('#authScreen:visible');
      assert.equal(await p.locator('#memberContent > *').count(), 0);
      assert.equal(await p.locator('#appShell.active, #memberHome:visible').count(), 0);
      assert.deepEqual(p.writes.map(r => new URL(r.url()).pathname), ['/auth/logout', '/auth/logout']);
      assert.equal(await p.evaluate(() => SwiftBotLifecycle.getActiveView()), null);
      await p.close();
    }
  });

  test('Sign-in options recover locally without writing or changing the requested page ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    let attempts = 0;
    await p.route('**/api/me', r => r.fulfill({ status: 401, json: { error: 'unauthorized' } }));
    await p.route('**/api/auth/options', r => r.fulfill(++attempts === 1
      ? { status: 503, json: {} } : { json: { discordEnabled: true, localEnabled: true } }));
    await p.goto('/#activity');
    await p.click('#authFeedbackReadNotice button');
    await p.click('#authShowPassword');
    assert.ok(await p.isVisible('#localAuthForm'));
    assert.equal(await p.evaluate(() => document.activeElement.id), 'localAuthUsername');
    assert.equal(await p.locator('#authFeedbackReadNotice').count(), 0);
    await p.click('#localAuthSubmit');
    assert.match(await p.innerText('#authFeedback'), /Enter the username/);
    assert.equal(new URL(p.url()).hash, '#activity');
    assert.equal(attempts, 2);
    assert.equal(p.writes.length, 0);
  });

  test('Removing a fixture passkey names it, defaults to Cancel and permits a deliberate retry ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    let removed = false;
    await p.route('**/auth/passkeys/list', r => r.fulfill({ json: { credentials: removed ? [] :
      [{ id: 'fixture', name: 'Preview Mac', createdAt: '2026-12-01T00:00:00Z' }] } }));
    await p.goto('/#userprefs');
    await p.click('#prefsManagePasskeys');
    const remove = '[data-remove-passkey]';
    await p.click(remove);
    await p.waitForSelector('#confirmCancel:focus');
    assert.match(await p.innerText('#confirmMessage'), /Preview Mac/);
    await p.keyboard.press('Escape');
    await p.waitForSelector('#confirmOverlay:not(.active)', { state: 'attached' });
    assert.equal(p.writes.length, 0);
    p.writeStatus = 503;
    await p.click(remove);
    await p.click('#confirmOK');
    await p.waitForSelector('#prefsPasskeyFeedback:has-text("503")');
    assert.ok(await p.isEnabled(remove));
    assert.equal(p.writes.length, 1);
    p.writeStatus = 0;
    removed = true;
    await p.click(remove);
    await p.click('#confirmOK');
    await p.waitForSelector('#prefsPasskeys .prefs-chip:has-text("Not set up")');
    assert.equal(await p.locator(remove).count(), 0);
    assert.deepEqual(p.writes.map(r => new URL(r.url()).pathname), ['/auth/passkeys/remove', '/auth/passkeys/remove']);
    assert.deepEqual(p.writes[0].postDataJSON(), { id: 'fixture' });
  });

  test('Member tile labels preserve focus and share pending Replay, and Back ignores a late failure ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    let release, calls = 0;
    const delayed = new Promise(resolve => { release = resolve; });
    await p.route('**/api/member/replay*', async r => {
      calls++;
      await delayed;
      await r.fallback();
    });
    await p.goto('/auth/discord/login?as=member');
    const tile = '[data-member-app=replay]';
    await p.focus(tile);
    await p.waitForFunction(() => document.querySelector('[data-member-app=clips] .member-app-sub').textContent !== 'Clips you’re in');
    assert.ok(await p.isVisible(tile + ':focus'));
    await p.keyboard.press('Enter');
    await p.waitForSelector('#memberContent[aria-busy=true]');
    release();
    await p.waitForSelector('#memberPeriod');
    assert.equal(calls, 1);
    let finish;
    const held = new Promise(resolve => { finish = resolve; });
    await p.route('**/api/member/replay?*', async r => {
      await held;
      await r.fulfill({ status: 503, json: {} });
    }, { times: 1 });
    const response = p.waitForResponse('**/api/member/replay?*');
    await p.selectOption('#memberGuild', '1002');
    await p.click('#memberBack');
    finish();
    await (await response).finished();
    await p.waitForLoadState('networkidle');
    assert.ok(await p.isVisible(tile + ':focus'));
    assert.equal(await p.locator('#memberContentReadNotice').count(), 0);
    assert.equal(p.writes.length, 0);
  });

  test('Replay shows games, ranks and emoji only for members who have them ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const story = async page => {
      const cards = [];
      while (await page.locator('.rs-overlay').count()) {
        cards.push((await page.innerText('.rs-content')).replace(/\s+/g, ' '));
        await page.click('.rs-next');
      }
      return cards.join('\n');
    };
    // Gabe plays on console: a rank from Game Tracker, no game from Discord.
    const member = await open(390);
    await member.goto('/auth/discord/login?as=member');
    await member.click('[data-member-app=replay]');
    const facts = member.locator('.rw-me-facts');
    await facts.waitFor();
    assert.match(await facts.innerText(), /Climbed from Silver 1 to Gold 3 in THE FINALS since November/);
    assert.match(await facts.innerText(), /Favourite emoji: 😂 in 117 messages ·\s+in 31 messages/);
    assert.match(await facts.innerText(), /Mostly with: jonwatso · 1d 9h together/);
    // Voice fell and messages rose: only the rise is mentioned, as in the DM.
    assert.match(await facts.innerText(), /25% more messages than 2025/);
    assert.doesNotMatch(await facts.innerText(), /Mostly playing|less|time in voice/);
    assert.doesNotMatch(await member.innerText('.rw-me-grid'), /commands/);
    const pictures = await facts.locator('img').evaluateAll(all => all.map(e => [e.alt, e.src]));
    assert.deepEqual(pictures, Array(2).fill([':finals_gg:', 'https://cdn.discordapp.com/emojis/900000000000000001.webp?size=96']));
    assert.match(await facts.innerText(), /Most liked message: “who parked the\s+on the roof” · 9 people reacted · Open in Discord/);
    assert.equal(await facts.getByRole('link', { name: 'Open in Discord' }).getAttribute('href'), 'https://discord.com/channels/1001/2001/900000000000000102');
    await member.click('#memberPlay');
    const own = await story(member);
    assert.match(own, /Gold 3 You climbed from Silver 1 since November\./i);
    assert.match(own, /Your emoji 😂 in 117 messages\./i);
    assert.match(own, /Your most liked message “who parked the on the roof” 9 people reacted\./i);
    assert.match(own, /Mostly with jonwatso 1d 9h together in voice\./i);
    assert.match(own, /Compared with 2025 \+25% more messages\./i);
    assert.doesNotMatch(own, /Mostly playing/i);

    // The preview keeps one sign-in, so switch it back before the admin half.
    await member.route('**/api/member/replay?*', async r => {
      const response = await r.fetch(), data = await response.json();
      data.replay.previousMessages = data.replay.messages * 2;
      data.replay.topMessage = { text: '<img src=x onerror=alert(1)> <b>hi</b>', kind: 'a message', people: 3, url: 'javascript:alert(1)' };
      await r.fulfill({ response, json: data });
    });
    await member.selectOption('#memberGuild', '1002');
    await member.waitForSelector('.member-kicker:has-text("Dev Bunker")');
    assert.doesNotMatch(await facts.innerText(), /than 2025/);
    // Someone's message is only ever text, and only Discord links are followed.
    assert.match(await facts.innerText(), /“<img src=x onerror=alert\(1\)> <b>hi<\/b>” · 3 people reacted$/m);
    assert.equal(await facts.locator('a, b, img[src="x"]').count(), 0);
    await member.click('#memberPlay');
    assert.doesNotMatch(await story(member), /Compared with|fewer/i);

    const admin = await open();
    await admin.goto('/auth/discord/login');
    await admin.goto('/#rewind');
    const row = title => admin.locator('#rewindBody [data-member]', { hasText: title }).first();
    for (const [title, shown, hidden] of [
      ['jonwatso', /Mostly playing: THE FINALS · 2d since November\s+Reached Platinum 3 in THE FINALS since November[\s\S]+Most liked message: a picture · 11 people reacted · Open in Discord/, /Climbed/],
      ['Alex', /Most liked message: a message in a private channel · 5 people reacted/, /Open in Discord/],
      ['Taylor', /Biggest day/, /playing|Climbed|Reached|emoji|Mostly with|liked/]
    ]) {
      await row(title).click();
      const modal = admin.locator('#modalBody .rw-me-facts');
      await modal.waitFor();
      assert.match(await modal.innerText(), shown);
      assert.doesNotMatch(await modal.innerText(), hidden);
      await admin.keyboard.press('Escape');
      await modal.waitFor({ state: 'hidden' });
    }
    // Server emoji are pictures, never ":name:" text.
    assert.deepEqual(await admin.locator('#rewindBody .rw-emoji').evaluateAll(all => all.map(e => e.alt)), [':sadcat:', ':finals_gg:', ':party_bird:', ':sadcat:']);
    assert.match(await admin.innerText('#rewindBody'), /Most liked message\s+“nobody touch the vault, I left my sandwich in there\s+”\s+Sam · 14 people reacted · Open in Discord/);
    assert.doesNotMatch(await admin.innerText('#rewindBody'), /:finals_gg:|<a?:/);
    await admin.click('#rwPlay');
    const server = await story(admin);
    assert.match(server, /Server emoji of the year used 1,480 times, in messages and reactions\./i);
    assert.match(server, /Most liked message “nobody touch the vault, I left my sandwich in there ” Sam · 14 people reacted\./i);
    // Until the year has been read back, say so rather than name the wrong one.
    await admin.route('**/api/rewind/replay?*', async r => {
      const response = await r.fetch(), data = await response.json();
      delete data.topMessage;
      await r.fulfill({ response, json: { ...data, topMessagePending: true } });
    });
    await admin.reload();
    await admin.getByText('SwiftBot is still reading older reactions from Discord.').waitFor();
    assert.equal(member.writes.length + admin.writes.length, 0);
  });

  test('Member Replay retains the displayed server on failure and retries that selection ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    await p.goto('/auth/discord/login?as=member');
    await p.click('[data-member-app=replay]');
    await p.waitForSelector('#memberGuild');
    await p.route('**/api/member/replay?guild=1002', r => r.fulfill({ status: 503, json: {} }), { times: 1 });
    await p.selectOption('#memberGuild', '1002');
    await p.waitForSelector('#memberContentReadNotice button:focus');
    assert.equal(await p.inputValue('#memberGuild'), '1001');
    assert.equal(await p.textContent('.member-kicker'), 'Swift Lounge');
    await p.click('#memberContentReadNotice button');
    await p.waitForSelector('.member-kicker:has-text("Dev Bunker")');
    assert.equal(await p.inputValue('#memberGuild'), '1002');
    assert.equal(await p.locator('#memberContentReadNotice').count(), 0);
    assert.equal(p.writes.length, 0);
  });

  test('Member Clips keep page one on refusal, retry page two once and restore the tile on Back ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    const pages = [];
    let items;
    await p.route('**/api/member/clips?*', async r => {
      const page = Number(new URL(r.request().url()).searchParams.get('page'));
      if (!page) return r.fallback();
      pages.push(page);
      if (pages.length === 2) return r.fulfill({ status: 503, json: {} });
      if (!items) items = (await (await r.fetch()).json()).items;
      await r.fulfill({ json: { items: [items[page - 1]], page, totalItems: 2, totalPages: 2, gameSummaries: [] } });
    });
    await p.goto('/auth/discord/login?as=member');
    await p.click('[data-member-app=clips]');
    await p.click('[data-clip-layout=recent]');
    await p.click('#memberMoreClips');
    await p.waitForSelector('#memberContentReadNotice button');
    assert.equal(await p.locator('[data-clip-index]').count(), 1);
    await p.click('#memberContentReadNotice button');
    await p.waitForSelector('[data-clip-index="1"]');
    assert.equal(await p.locator('[data-clip-index]').count(), 2);
    assert.deepEqual(pages, [1, 2, 2]);
    await p.click('#memberBack');
    await p.waitForSelector('[data-member-app=clips]:focus');
    assert.equal(p.writes.length, 0);
  });

  test('Member session expiry clears the portal and leaves no admin polling ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open(390);
    const reads = [];
    p.on('request', r => reads.push(new URL(r.url()).pathname));
    await p.goto('/auth/discord/login?as=member');
    await p.click('[data-member-app=replay]');
    await p.waitForSelector('#memberGuild');
    await p.route('**/api/member/replay?*', r => r.fulfill({ status: 401, json: { error: 'unauthorized' } }));
    await p.selectOption('#memberGuild', '1002');
    await p.waitForSelector('#authNotice:has-text("Your session ended")');
    await p.evaluate(() => window.dispatchEvent(new Event('online')));
    assert.equal(await p.locator('#memberContent > *, #memberContentReadNotice').count(), 0);
    assert.equal(await p.evaluate(() => SwiftBotLifecycle.getActiveView()), null);
    assert.equal(reads.includes('/api/overview'), false);
    assert.equal(p.writes.length, 0);
  });

  test('A late fixture media response cannot restore access after member logout ' + name, async t => {
    const { open } = await fixture(t, { engine });
    const p = await open();
    await p.goto('/auth/discord/login?as=member');
    await p.waitForSelector('[data-member-app=clips]');
    let release;
    const held = new Promise(resolve => { release = resolve; });
    await p.route('**/api/media/access-token', async route => {
      await held;
      await route.fulfill({ json: { token: 'fixture-only', expiresAt: '2030-01-01T00:00:00Z' } });
    });
    const started = p.waitForRequest('**/api/media/access-token');
    const settled = p.evaluate(async () => (await ensureMediaAccessToken()) === null);
    await started;
    await p.click('#memberLogout');
    await p.waitForSelector('#authScreen:visible');
    release();
    assert.ok(await settled);
    assert.ok(await p.evaluate(() => mediaAccessQuery() === ''));
    assert.deepEqual(p.writes.map(r => new URL(r.url()).pathname), ['/auth/logout']);
  });
}
