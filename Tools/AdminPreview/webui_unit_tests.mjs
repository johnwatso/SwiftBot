#!/usr/bin/env node
// Lightweight zero-dependency behavioural unit tests for SwiftBot WebUI shared modules.
// Run with: node --test Tools/AdminPreview/webui_unit_tests.mjs

import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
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
