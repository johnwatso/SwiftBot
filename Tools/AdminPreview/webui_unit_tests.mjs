#!/usr/bin/env node
// Lightweight zero-dependency behavioural unit tests for SwiftBot WebUI shared modules.
// Run with: node --test Tools/AdminPreview/webui_unit_tests.mjs

import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, existsSync, readdirSync } from 'node:fs';
import { createRequire } from 'node:module';
import vm from 'node:vm';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ADMIN_DIR = path.resolve(__dirname, '../../Sources/SwiftBot/Resources/admin');
const require = createRequire(import.meta.url);

const { SwiftBotStore } = require(path.join(ADMIN_DIR, 'js/state.js'));
const { SwiftBotLifecycle } = require(path.join(ADMIN_DIR, 'js/lifecycle.js'));

function loadBrowserScript(relPath, extraGlobals = {}) {
  const code = readFileSync(path.join(ADMIN_DIR, relPath), 'utf8');
  const ctx = vm.createContext({
    URL, location: new URL('http://localhost/'),
    console,
    setTimeout,
    clearTimeout,
    setInterval,
    clearInterval,
    Object,
    String,
    Number,
    Math,
    Array,
    Map,
    Set,
    Error,
    Promise,
    JSON,
    ...extraGlobals
  });
  vm.runInContext(code, ctx, { filename: relPath });
  return ctx;
}

test('SwiftBotStore enforces known keys, notifies subscribers, and guards stale request tokens', () => {
  assert.throws(() => SwiftBotStore.set('unknownKey', 123), /unknown application state key/);

  const observed = [];
  const unsub = SwiftBotStore.subscribe('connectionLost', (val, prev) => observed.push([val, prev]));
  SwiftBotStore.set('connectionLost', true);
  SwiftBotStore.set('connectionLost', true); // no-op when unchanged
  SwiftBotStore.set('connectionLost', false);
  unsub();
  SwiftBotStore.set('connectionLost', true); // unsubscribed
  SwiftBotStore.set('connectionLost', false);

  assert.deepEqual(observed, [[true, false], [false, true]]);
  assert.ok(Object.isFrozen(SwiftBotStore.snapshot()));

  const t1 = SwiftBotStore.nextRequestToken('analytics');
  const t2 = SwiftBotStore.nextRequestToken('analytics');
  assert.equal(SwiftBotStore.isLatestRequest('analytics', t1), false);
  assert.equal(SwiftBotStore.isLatestRequest('analytics', t2), true);

  SwiftBotStore.resetOnLogout();
  assert.equal(SwiftBotStore.isLatestRequest('analytics', t2), false);
});

test('SwiftBotAPI rejects stale out-of-order responses, handles non-JSON errors, and triggers 401 hook', async () => {
  let unauthorizedCount = 0;
  let callIndex = 0;
  const resolvers = [];

  const mockFetch = () => new Promise((resolve) => {
    const idx = callIndex++;
    resolvers[idx] = resolve;
  });

  const ctx = loadBrowserScript('js/state.js', {});
  vm.runInContext(readFileSync(path.join(ADMIN_DIR, 'js/api.js'), 'utf8'), ctx);
  ctx.fetch = mockFetch;
  const api = vm.runInContext('SwiftBotAPI', ctx);

  api.setUnauthorizedHandler(() => { unauthorizedCount += 1; });

  // Fire two concurrent requests on the same channel; resolve the 2nd before the 1st.
  const p1 = api.getJSON('/api/analytics?period=7d', { channel: 'analytics' });
  const p2 = api.getJSON('/api/analytics?period=30d', { channel: 'analytics' });

  resolvers[1]({ ok: true, status: 200, text: async () => JSON.stringify({ period: '30d' }) });
  const r2 = await p2;
  assert.equal(r2.period, '30d');

  resolvers[0]({ ok: true, status: 200, text: async () => JSON.stringify({ period: '7d' }) });
  await assert.rejects(p1, (err) => err && err.stale === true);

  // Non-JSON 404 error must produce a clean Error, not raw JSON.parse SyntaxError.
  ctx.fetch = async () => ({ ok: false, status: 404, text: async () => 'Not found' });
  await assert.rejects(
    api.getJSON('/auth/passkeys/list', { fallbackError: 'Passkeys unavailable' }),
    (err) => err.status === 404 && err.message === 'Passkeys unavailable'
  );

  // A machine code is not display text: the caller's fallback is shown and the code kept on err.code.
  ctx.fetch = async () => ({ ok: false, status: 404, text: async () => '{"error":"not_found"}' });
  await assert.rejects(
    api.getJSON('/api/settings', { fallbackError: 'Settings unavailable' }),
    (err) => err.message === 'Settings unavailable' && err.code === 'not_found'
  );
  ctx.fetch = async () => ({ ok: false, status: 403, text: async () => '{"error":"forbidden","message":"You do not have permission to perform this action."}' });
  await assert.rejects(
    api.getJSON('/api/access', { fallbackError: 'Access settings unavailable' }),
    (err) => err.message === 'You do not have permission to perform this action.' && err.code === 'forbidden'
  );

  // index.html's postJSON throws the response body; these read the server's explanation back out.
  const errorBody = vm.runInContext('requestErrorBody', ctx);
  const errorText = vm.runInContext('requestErrorText', ctx);
  assert.equal(errorBody(new Error('{"error":"not_primary"}')).error, 'not_primary');
  assert.equal(errorBody(new Error('Internal error')), null);
  assert.equal(errorBody(new Error('null')), null);
  assert.equal(errorText(new Error('{"message":"Saved elsewhere."}')), 'Saved elsewhere.');
  assert.equal(errorText(new Error('{"error":"bad_code"}')), 'bad_code');
  assert.equal(errorText(new Error('<html>'), 'Fallback'), 'Fallback');

  // 401 triggers unauthorized callback.
  ctx.fetch = async () => ({ ok: false, status: 401, text: async () => '{"error":"unauthorized"}' });
  await assert.rejects(api.postJSON('/api/config', { autoStart: true }));
  assert.equal(unauthorizedCount, 1);
});

test('SwiftBotLifecycle clears view-scoped timers and calls deactivate when transitioning views', () => {
  let deactivated = 0;
  let activated = 0;
  SwiftBotLifecycle.registerView('swiftmesh', {
    activate: () => { activated += 1; },
    deactivate: () => { deactivated += 1; }
  });

  SwiftBotLifecycle.transitionTo('swiftmesh');
  assert.equal(activated, 1);
  SwiftBotLifecycle.setViewInterval('swiftmesh', () => {}, 60_000);
  SwiftBotLifecycle.setViewTimeout('swiftmesh', () => {}, 60_000);
  assert.equal(SwiftBotLifecycle.activeTimerCount('swiftmesh'), 2);

  SwiftBotLifecycle.transitionTo('overview');
  assert.equal(deactivated, 1);
  assert.equal(SwiftBotLifecycle.activeTimerCount('swiftmesh'), 0);
  assert.equal(SwiftBotLifecycle.getActiveView(), 'overview');
});

test('Operational status taxonomy normalizes all 6 semantic states and formats Overview health', () => {
  const ctx = loadBrowserScript('js/status.js', { escapeHTML: (s) => String(s) });
  assert.equal(ctx.normalizeOperationalStatus('running'), 'healthy');
  assert.equal(ctx.normalizeOperationalStatus('warning'), 'degraded');
  assert.equal(ctx.normalizeOperationalStatus('critical'), 'failed');
  assert.equal(ctx.normalizeOperationalStatus('paused'), 'disabled');
  assert.equal(ctx.normalizeOperationalStatus('unconfigured'), 'not_configured');
  assert.equal(ctx.normalizeOperationalStatus('mystery'), 'unknown');

  assert.equal(ctx.readableOverviewOverall({ state: 'healthy' }, 0), 'Working normally');
  assert.equal(ctx.readableOverviewOverall({ state: 'warning' }, 2), 'Needs attention · 2 issues');
  assert.equal(ctx.readableOverviewOverall({ state: 'warning' }, 1), 'Needs attention · 1 issue');
});

test('Shared utils handle media URLs, durations, and trigger-compatible action defaults safely', () => {
  const ctx = loadBrowserScript('js/utils.js', { mediaAccessQuery: () => '&token=abc' });
  assert.equal(ctx.mediaMP4URL({ streamURL: '' }), '');
  assert.equal(ctx.mediaMP4URL({ streamURL: '/api/media/stream?id=m1' }), '/api/media/stream?id=m1&quality=original&token=abc');
  assert.equal(ctx.mediaMP4URL({ streamURL: '/api/media/stream' }), '/api/media/stream?quality=original&token=abc');

  assert.equal(ctx.anDuration(3443 * 3600 + 1800), '3,443h');
  assert.equal(ctx.anDuration(2 * 3600 + 300), '2h 5m');

  assert.equal(ctx.defaultSendTargetForTrigger('userJoinedVoice'), 'sameChannel');
  assert.equal(ctx.defaultSendTargetForTrigger('messageCreated'), 'replyToTrigger');
  assert.equal(ctx.defaultSendTargetForTrigger('memberJoined'), 'directMessage');
  assert.equal(ctx.defaultSendTargetForTrigger('schedule'), 'specificChannel');

  const voiceTargets = ctx.allowedSendTargetsForTrigger('userJoinedVoice').map(([k]) => k);
  assert.ok(!voiceTargets.includes('replyToTrigger'), 'Voice triggers must not allow replyToTrigger');
});

test('Design system tokens, primitives, and anti-drift guards remain intact', () => {
  const ds = readFileSync(path.join(ADMIN_DIR, 'css/design-system.css'), 'utf8');
  const base = readFileSync(path.join(ADMIN_DIR, 'css/base.css'), 'utf8');
  const comps = readFileSync(path.join(ADMIN_DIR, 'css/components.css'), 'utf8');
  const exprCSS = readFileSync(path.join(ADMIN_DIR, 'css/expressions.css'), 'utf8');
  const exprJS = readFileSync(path.join(ADMIN_DIR, 'js/views/expressions.js'), 'utf8');

  // Authoritative tokens on :root
  for (const token of [
    '--control-height:', '--control-compact:', '--control-radius:', '--panel-radius:',
    '--ub-fill:', '--ub-stroke:', '--ub-divider:', '--ub-chevron:',
    '--status-healthy:', '--status-degraded:', '--status-failed:', '--danger-fill:', '--danger-ink:', '--focus-color:'
  ]) {
    assert.ok(ds.includes(token), `design-system.css must define ${token}`);
  }

  // Shared component primitives
  for (const selector of [
    '.primary-action', '.secondary-action', '.tertiary-action', '.mini-btn', '.icon-btn',
    '.search-field', '.segmented', '.tab-strip', '.filter-chip',
    '.op-status-badge', '.badge', '.data-table', '.ub-item', '.ub-empty', '[data-tooltip]'
  ]) {
    assert.ok(ds.includes(selector), `design-system.css must style ${selector}`);
  }

  // Prevent ID-specificity overrides in base.css / components.css from breaking inputs, selects, and search fields
  assert.ok(!base.includes('#appShell input[type="search"]'), 'base.css must not override #appShell input[type="search"] over design-system.css');
  assert.ok(!base.includes('#appShell select,'), 'base.css must not override #appShell select over design-system.css');
  assert.ok(!comps.includes('#appShell button:focus-visible'), 'components.css must not override design-system.css button focus rings');

  // Prevent feature stylesheets from reinventing shared primitives
  for (const legacy of ['.expr-dest-bar', '.expr-dest-btn', '.expr-quick-btn', '.expr-chip {', '.expr-bot-pill', '.expr-backup-pill']) {
    assert.ok(!exprCSS.includes(legacy), `expressions.css must not reintroduce custom primitive ${legacy}`);
  }
  assert.ok(exprJS.includes('class="segmented"'), 'expressions.js must use shared .segmented');
  assert.ok(exprJS.includes('class="tab-strip"'), 'expressions.js must use shared .tab-strip');
  assert.ok(exprJS.includes('class="search-field'), 'expressions.js must use shared .search-field');
  assert.ok(exprJS.includes('class="filter-chip'), 'expressions.js must use shared .filter-chip');
  assert.ok(exprJS.includes('class="mini-btn"'), 'expressions.js must use shared .mini-btn');

  // Dev-only component gallery must stay outside production Resources/admin
  assert.ok(existsSync(path.join(__dirname, 'components.html')), 'Tools/AdminPreview/components.html must exist');
  assert.ok(!existsSync(path.join(ADMIN_DIR, 'components.html')), 'components.html must never be placed inside Resources/admin');
});

test('Standard 6-region page anatomy and uniform page headers remain intact', () => {
  const ds = readFileSync(path.join(ADMIN_DIR, 'css/design-system.css'), 'utf8');
  const html = readFileSync(path.join(ADMIN_DIR, 'index.html'), 'utf8');

  for (const token of ['--page-header-height:', '--page-region-gap:', '.page-toolbar', '.page-filters', '.page-filters-stack']) {
    assert.ok(ds.includes(token), `design-system.css must define page layout primitive ${token}`);
  }

  // Commands and Activity must place search in .page-filters, never inside .section-sticky-row
  const commandsSticky = html.match(/<section id="commandsView"[\s\S]*?<div class="section-sticky">([\s\S]*?)<\/div>\s*<div id="commandsTop"/)?.[1] || '';
  const activitySticky = html.match(/<section id="activityView"[\s\S]*?<div class="section-sticky">([\s\S]*?)<\/div>\s*<section id="logsTop"/)?.[1] || '';
  assert.ok(!commandsSticky.includes('search-field'), 'commandsView header must not contain .search-field');
  assert.ok(!activitySticky.includes('search-field'), 'activityView header must not contain .search-field');

  // Settings and Preferences must wrap their page header in .section-sticky-row
  assert.match(html, /<section id="settingsView"[\s\S]{0,160}<div class="section-sticky-row">/, 'settingsView must use .section-sticky-row');
  assert.match(html, /<section id="userPrefsView"[\s\S]{0,160}<div class="section-sticky-row">/, 'userPrefsView must use .section-sticky-row');

  // Check the loaded view module for both the loading and library headings.
  assert.ok(html.includes('src="/js/views/recordings.js"'));
  const recordings = readFileSync(path.join(ADMIN_DIR, 'js/views/recordings.js'), 'utf8');
  assert.ok(recordings.includes('<h1 class="section-mini-title" tabindex="-1"><i class="lucide" data-lucide="film"></i> Recordings</h1>'), 'recordingsView header must include its feature icon');
});

test('Audit contracts: one implementation per shared control (C1, H1, H2, H5, M4, M7)', () => {
  const read = rel => readFileSync(path.join(ADMIN_DIR, rel), 'utf8');
  const html = read('index.html');
  const css = ['base', 'design-system', 'components', 'refinements', 'expressions'].map(n => read(`css/${n}.css`));
  const expressions = read('js/views/expressions.js');
  const utils = read('js/utils.js');
  // Code moves from index.html into js/ modules, so the "must not return" checks read everything shipped.
  const scripts = ['js', 'js/components', 'js/views'].flatMap(dir => readdirSync(path.join(ADMIN_DIR, dir)).filter(f => f.endsWith('.js')).map(f => read(`${dir}/${f}`)));
  const shipped = [html, ...scripts].join('\n');
  for (const sheet of css) {
    assert.doesNotMatch(sheet, /!\s*important\b/i, 'Hidden and reduced-motion states must work through the cascade');
  }
  // H1: the disclosure menu is a shared primitive, defined once in design-system.css.
  assert.equal(css.filter(c => /\.action-popover\s*\{/.test(c)).length, 1, '.action-popover must be defined once');
  assert.ok(/\.action-popover\s*\{/.test(css[1]), '.action-popover belongs in design-system.css');
  assert.ok(!/\.expr-menu\s*\{/.test(css.join('\n')), 'Retired .expr-menu must not return');
  // C1 / H9: bulk Vault deletion and collection removal always confirm first.
  assert.match(expressions, /data-bulk[\s\S]{0,1800}confirmDestructive\(deleting \? 'Delete from Vault\?'/, 'Bulk Vault deletion must go through confirmDestructive');
  assert.match(expressions, /\[data-del-col\][\s\S]{0,400}confirmDestructive\('Delete collection\?'/, 'Collection removal must confirm');
  // H5: one switch row helper with a visible-title accessible name.
  assert.equal((utils.match(/function switchRow\(/g) || []).length, 1);
  assert.ok(!/const switchRow\s*=/.test(shipped), 'Use the shared switchRow helper from js/utils.js');
  // H2: specialist Automations routes stay navigable.
  assert.match(html, /concat\('userprefs', 'moderation', 'welcome', 'events'\)/);
  // M4: no two-click "armed" confirmations.
  assert.ok(!/armed\.has\(/.test(shipped), 'Use confirmDialog/confirmDestructive instead of armed second clicks');
  // M7: semantic outcome colours come from tokens, not literals.
  assert.ok(!/style="color:#(?:22c55e|ef4444)/.test(shipped), 'Use .inline-result for validation outcomes');
  for (const token of ['healthy', 'degraded', 'failed', 'info']) {
    assert.ok(css[1].includes('--status-' + token + '-fill:'));
  }
  assert.doesNotMatch([shipped, ...css].join('\n'), /var\(--(?:success|error)\)/);
  assert.doesNotMatch(shipped, /style="(?:margin|padding|display|grid-template|font-size|flex:|text-align|white-space|color:#)/);
  assert.equal(css.filter(c => /\.switch-track\s*\{/.test(c)).length, 1);
  assert.match(css[1], /\.switch-track\s*\{/);
  // #modalBody outlives every dialog: a listener added to it on open keeps running in every later dialog.
  assert.ok(!/getElementById\('modalBody'\)\.addEventListener/.test(shipped), 'Listen on the dialog content, not the shared #modalBody');
});

test('Drift guard treats a narrowed selector list as a removal, and still flags real additions', { skip: !existsSync(path.join(__dirname, 'regression/node_modules/postcss')) && 'run npm ci in Tools/AdminPreview/regression first' }, () => {
  const { additions } = require('./regression/drift.cjs');
  const flagged = (before, after) => additions('css/base.css', before, after);
  for (const rule of ['.switch-track { border-radius: 0 }', '[role="switch"] { background: var(--accent) }',
    '#commandsView input[type=search] { width: 42px }', '#appShell .field-input { max-inline-size: 4rem }']) {
    assert.ok(flagged('', rule).length, rule);
  }
  assert.ok(additions('css/design-system.css', '.primary-action {}', '.primary-action.is-special { padding: 0 }').length);
  assert.ok(additions('css/design-system.css', '', '.special-switch { background: var(--accent) }').length);
  assert.ok(flagged('', '.editor .ac-tint-choice { width: 16px }').length);
  assert.ok(additions('css/design-system.css', '', '.editor-swatch { padding: 0 }').length);
  assert.deepEqual(additions('css/design-system.css', '', '.ac-tint-choice { width: 26px }', '.ac-tint-choice { width: 26px }'), []);
  const button = '.primary-action { padding: 2px }';
  assert.ok(flagged('@media(max-width:400px){' + button + '}', button).length);
  assert.ok(flagged('@media print{@supports(display:grid){' + button + '}}', '@supports(display:grid){' + button + '}').length);
  const list = '.a .x,\n.a .dead { color: #fff; }';
  assert.deepEqual(flagged(list, '.a .x { color: #fff; }'), [], 'Dropping a list member adds nothing');
  assert.deepEqual(flagged('.a, .b, .c { color: #fff; }', '.a, .c { color: #fff; }'), []);
  assert.equal(flagged(list, '.a .x, .a .dead, .a .new { color: #fff; }').length, 1, 'Adding a member is new');
  assert.equal(flagged(list, '.a .other { color: #fff; }').length, 1, 'A selector that was not in the list is new');
  assert.equal(flagged(list, '.a .x { color: #000; }').length, 1, 'A changed value is new');
  assert.equal(flagged(list, '@media (max-width: 600px) { .a .x { color: #fff; } }').length, 1, 'Moving into a media query is new');
  assert.equal(flagged(':is(.a, .dead) { color: #fff; }', ':is(.a) { color: #fff; }').length, 1, 'Narrowing inside :is() can change specificity');
  assert.equal(flagged(list, list + '\n.a .x { color: #fff; }').length, 1, 'A copy beside the unchanged list is new');
});

test('Design drift guard: no new control variants, literal colours, field overrides or stylesheets', { skip: !existsSync(path.join(__dirname, 'regression/node_modules/postcss')) && 'run npm ci in Tools/AdminPreview/regression first' }, async () => {
  const { execFileSync } = await import('node:child_process');
  try {
    execFileSync(process.execPath, [path.join(__dirname, 'regression/drift.cjs')], { encoding: 'utf8', stdio: 'pipe' });
  } catch (error) {
    assert.fail('New design drift. Reuse the shared primitive, or add a justified entry to regression/exceptions.json:\n' + error.stderr);
  }
});

test('The shell loads each shipped feature script exactly once and leaves its functions in the feature', () => {
  const html = readFileSync(path.join(ADMIN_DIR, 'index.html'), 'utf8');
  const directory = path.join(ADMIN_DIR, 'js/views');
  const shipped = readdirSync(directory).filter(name => name.endsWith('.js')).sort();
  const loaded = Array.from(html.matchAll(/<script\b[^>]*\bsrc="\/js\/views\/([^"]+)"/g), match => match[1]);
  assert.deepEqual(loaded.sort(), shipped);
  const shell = new Set(Array.from(html.matchAll(/^    (?:async )?function (\w+)\(/gm), match => match[1]));
  for (const name of shipped) {
    const source = readFileSync(path.join(directory, name), 'utf8');
    for (const [, fn] of source.matchAll(/^    (?:async )?function (\w+)\(/gm)) {
      assert.ok(!shell.has(fn), name + ' and the shell both declare ' + fn);
    }
  }
});

test('Completed view timeouts release their tracking entry before the handler runs', async () => {
  SwiftBotLifecycle.transitionTo('announcer');
  await new Promise(resolve => SwiftBotLifecycle.setViewTimeout('announcer', resolve, 0));
  assert.equal(SwiftBotLifecycle.activeTimerCount('announcer'), 0);
});

test('Feature controllers have one owner and retired views cannot return to the shell', () => {
  const read = file => readFileSync(path.join(ADMIN_DIR, file), 'utf8');
  const html = read('index.html');
  const views = readdirSync(path.join(ADMIN_DIR, 'js/views')).filter(file => file.endsWith('.js'));
  const sources = new Map(views.map(name => [name, read('js/views/' + name)]));
  const owners = {
    'automations-hub.js': ['loadAutomations', 'renderAutomationRules', 'openAutomationEditor', 'runAutomationSimulation'],
    'commands.js': ['loadCommandsCatalog', 'renderCommandsView', 'openMusicLinkWatchEditor'],
    'settings.js': ['renderSettingsView', 'loadAccess', 'openAccessEditor', 'openAITestConversation'],
    'sweep.js': ['loadSweep', 'renderSweepView'],
    'overview.js': ['loadOverview', 'renderOverviewActivity', 'renderOverviewHealth', 'renderOverviewWeekly'],
    'auth.js': ['showSurface', 'showAuthScreen', 'loginLocal', 'logout', 'loadPasskeyPreferences'],
    'member.js': ['showMemberHome', 'renderMemberLauncher', 'loadMemberReplay', 'readMemberPage'],
    'recordings.js': ['loadMemberClips', 'renderMemberClips', 'openMemberClip']
  };
  for (const [owner, functions] of Object.entries(owners)) {
    for (const name of functions) {
      const declaration = new RegExp('\\bfunction\\s+' + name + '\\s*\\(', 'g');
      const found = [...sources, ['index.html', html]].flatMap(([file, source]) =>
        Array.from(source.matchAll(declaration), () => file));
      assert.deepEqual(found, [owner], name + ' belongs in ' + owner);
    }
  }
  for (const [file, source] of sources) {
    assert.doesNotMatch(source, /\bsetInterval\s*\(/, file + ' must use SwiftBotLifecycle.setViewInterval for polling');
  }
  const shipped = [html, ...sources.values()].join('\n');
  assert.doesNotMatch(shipped, /\.currentTarget\.disabled\s*=\s*false\b/,
    'Capture the button before awaiting a request or pass it directly to commitEditor');
  assert.doesNotMatch(shipped, /\b(?:sectionView|diagnosticsView|renderSectionView|renderDiagnosticsView|overviewHiddenPlumbing|overviewEditToggle|opsRow|weeklyInsights|makeAuthSymbol|prefsMotion)\b/);
  assert.doesNotMatch(shipped, /swiftbot\.webui\.overview\.layout\.|['"]\/api\/settings['"]/);
});

test('Cancellation respects timer type and owner, including repeated navigation', t => {
  const intervals = t.mock.method(globalThis, 'clearInterval');
  const timeouts = t.mock.method(globalThis, 'clearTimeout');
  SwiftBotLifecycle.transitionTo('swiftmesh');
  const pending = SwiftBotLifecycle.setViewTimeout('swiftmesh', () => assert.fail('cancelled timer ran'), 60000);
  const poll = SwiftBotLifecycle.setViewInterval('swiftmesh', () => {}, 60000);
  try {
    SwiftBotLifecycle.cancelViewTimer('moderation', pending);
    assert.equal(SwiftBotLifecycle.activeTimerCount('swiftmesh'), 2);
    SwiftBotLifecycle.cancelViewTimer('swiftmesh', pending);
    SwiftBotLifecycle.cancelViewTimer('swiftmesh', pending);
    assert.equal(SwiftBotLifecycle.activeTimerCount('swiftmesh'), 1);
    SwiftBotLifecycle.transitionTo('swiftmesh');
    assert.equal(SwiftBotLifecycle.activeTimerCount('swiftmesh'), 1);
  } finally {
    SwiftBotLifecycle.transitionTo(null);
  }
  assert.equal(SwiftBotLifecycle.activeTimerCount('swiftmesh'), 0);
  assert.deepEqual(intervals.mock.calls.map(c => c.arguments[0]), [poll.id]);
  assert.deepEqual(timeouts.mock.calls.map(c => c.arguments[0]), [pending.id]);
});

test('Shared API owns the transport and dialog helpers own editor templates', () => {
  const read = file => readFileSync(path.join(ADMIN_DIR, file), 'utf8');
  const scripts = readdirSync(path.join(ADMIN_DIR, 'js'), { recursive: true })
    .filter(name => name.endsWith('.js')).map(name => 'js/' + name);
  const transport = /\bfetch\s*\(|\b(?:window|globalThis)\.fetch\b|\bXMLHttpRequest\b/;
  for (const file of ['index.html', ...scripts]) {
    const source = read(file);
    if (file !== 'js/api.js') assert.doesNotMatch(source, transport, file + ' must use SwiftBotAPI');
    if (file.startsWith('js/views/')) {
      assert.doesNotMatch(source, /ac-toggle-(?:text|title|desc)\b/, file + ' must use editorToggle');
      assert.doesNotMatch(source, /const row = .*automation-editor-row.*<div>\$\{html\}|const section = .*\(icon, title, (body|inner)/,
        file + ' must use editorRow and editorSection');
    }
  }
  assert.equal(read('js/api.js').match(/\bfetch\s*\(/g)?.length, 1);
  const views = ['announcer', 'gametracker', 'patchy', 'sweep', 'welcome', 'wikibridge'];
  for (const name of views) {
    const source = read('js/views/' + name + '.js');
    for (const helper of ['editorRow', 'editorSection', 'editorToggle']) assert.ok(source.includes(helper + '('), name + ' uses ' + helper);
  }
});

test('Raw stream responses survive session checks and JSON writes keep their request options', async () => {
  const calls = [];
  const ctx = loadBrowserScript('js/api.js', {
    fetch: async (url, init) => {
      calls.push({ url, init });
      return new Response('{"error":"unauthorized"}', { status: 401 });
    }
  });
  const api = vm.runInContext('SwiftBotAPI', ctx);
  let expired = 0;
  api.setUnauthorizedHandler(() => expired++);
  for (const url of ['/auth/local/login', 'https://elsewhere.invalid/api/status', '/api/../auth/check']) {
    const response = await api.request(url);
    assert.equal((await response.json()).error, 'unauthorized');
  }
  assert.equal(expired, 0);
  const signal = new AbortController().signal;
  await assert.rejects(api.postJSON('/api/media/playback', { event: 'pause' },
    { csrfToken: 'fixture', signal, keepalive: true }), e => e.code === 'unauthorized');
  assert.equal(expired, 1);
  assert.equal(calls.length, 4);
  const { init } = calls.at(-1);
  assert.equal(init.signal, signal);
  assert.equal(init.keepalive, true);
  assert.equal(init.headers['X-Admin-CSRF'], 'fixture');
  assert.deepEqual(JSON.parse(init.body), { event: 'pause' });
});

test('JSON deadlines release timers on success, error, caller cancellation and timeout', async () => {
  const timers = new Map();
  const ctx = loadBrowserScript('js/api.js', {
    AbortController, AbortSignal, DOMException,
    setTimeout(fn, delay) { timers.set(0, { fn, delay }); return 0; },
    clearTimeout(id) { timers.delete(id); },
    fetch(url, { signal }) {
      if (url === '/api/pending') return new Promise((_, reject) => {
        signal.addEventListener('abort', () => reject(signal.reason), { once: true });
      });
      return new Response('{}', { status: url.endsWith('/error') ? 503 : 200 });
    }
  });
  const api = vm.runInContext('SwiftBotAPI', ctx);
  await api.getJSON('/api/ok', { timeoutMs: 12000 });
  assert.equal(timers.size, 0);
  await assert.rejects(api.getJSON('/api/error', { timeoutMs: 12000 }), e => e.status === 503);
  assert.equal(timers.size, 0);
  const caller = new AbortController();
  const read = api.getJSON('/api/pending', { signal: caller.signal, timeoutMs: 30000 });
  caller.abort();
  await assert.rejects(read, { name: 'AbortError' });
  assert.equal(timers.size, 0);
  const late = api.getJSON('/api/pending', { timeoutMs: 12000 });
  assert.equal(timers.get(0).delay, 12000);
  timers.get(0).fn();
  await assert.rejects(late, { name: 'TimeoutError' });
  assert.equal(timers.size, 0);
});

test('Shared notices, scope and dialog switches keep one style owner', () => {
  const read = file => readFileSync(path.join(ADMIN_DIR, 'css', file + '.css'), 'utf8');
  const shared = read('design-system');
  const other = ['base', 'components', 'refinements', 'expressions'].map(read).join('\n');
  for (const name of ['scope-pill', 'connection-lost-banner', 'save-status-pill', 'ac-toggle-text']) {
    const rule = new RegExp('^\\s*\\.' + name + '\\s*\\{', 'gm');
    assert.equal(shared.match(rule)?.length, 1, name);
    assert.doesNotMatch(other, rule);
  }
  assert.doesNotMatch(read('base'), /\.automation-editor-row\s*>|\.ac-toggle\s*>\s*input/);
});

test('Recording streams never pass access tokens to a different origin', () => {
  const ctx = loadBrowserScript('js/utils.js', { mediaAccessQuery: () => '&token=abc' });
  for (const streamURL of ['//outside.invalid/stream', 'https://outside.invalid/api/media/stream?id=1',
    '/\\outside.invalid/test', 'data:text/plain,test', 'blob:http://localhost/id', '/api/media/stream#fragment']) {
    assert.equal(ctx.mediaMP4URL({ streamURL }), '');
  }
});
