#!/usr/bin/env node
//
// Dev-only preview server for the admin WebUI.
//
// Serves Sources/SwiftBot/Resources/admin/index.html straight from disk and
// answers /api/* with the fixtures in fixtures.js, so admin UI work can be
// checked in a browser without building and running the macOS app.
//
//   node Tools/AdminPreview/server.js        → http://127.0.0.1:4179
//   RANK_ARTWORK=1 PORT=4188 node Tools/AdminPreview/server.js
//                                            → official rank artwork + sample links
//   SHOWCASE=1 PORT=4180 node Tools/AdminPreview/server.js
//                                            → tidy data for website screenshots
//   HOST=0.0.0.0 PORT=4180 node Tools/AdminPreview/server.js
//                                            → preview from other Macs on the LAN
//                                              (showcase.js, screenshots.mjs)
//
// Announcer writes are applied to the in-memory fixtures, so add/edit/toggle/
// delete round-trip for the session. Restart to reset. This never touches
// Discord, settings, or anything the real AdminWebServer persists.

const http = require('http');
const fs = require('fs');
const path = require('path');
const fixtures = require('./fixtures');
// SHOWCASE=1 swaps the dev fixtures for a tidy server to screenshot (showcase.js).
const SHOWCASE = !!process.env.SHOWCASE;
// Local-only artwork demo: no guild emoji IDs or Discord writes required.
const RANK_ARTWORK = process.env.RANK_ARTWORK === '1';
const SAMPLE_DISCORD_IDS = ['999999999999999991', '999999999999999992'];
if (RANK_ARTWORK) fixtures.gametracker.members.push(
  { id: SAMPLE_DISCORD_IDS[0], name: 'max_example' },
  { id: SAMPLE_DISCORD_IDS[1], name: 'sam_example' }
);
const showcase = SHOWCASE ? require('./showcase') : null;
if (showcase) showcase(fixtures);
const { execFile, execFileSync } = require('child_process');

const ROOT = path.resolve(__dirname, '../../Sources/SwiftBot/Resources/admin');
const PORT = Number(process.env.PORT || 4179);
const HOST = process.env.HOST || '127.0.0.1';
// Isolated standby preview. A test-owned file can change the runtime role
// without adding promotion controls to the production status page.
const STANDBY = process.env.STANDBY === '1';
const NODE_ROLE_FILE = process.env.NODE_ROLE_FILE;
function previewNodeStatus() {
  if (!STANDBY) return { ...fixtures.status, isFailoverManagedNode: !!fixtures.status.isFailoverManagedNode };
  let role = 'standby';
  if (NODE_ROLE_FILE) {
    try { role = fs.readFileSync(NODE_ROLE_FILE, 'utf8').trim(); } catch {}
  }
  return { ...fixtures.status, clusterMode: 'Standby', runtimeState: role === 'paused' ? 'recovering' : 'idle',
    isFailoverManagedNode: role !== 'primary', botStatus: role === 'offline' ? 'stopped' : 'running' };
}

const MIME = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.svg': 'image/svg+xml',
  '.json': 'application/json',
  '.woff2': 'font/woff2'
};

// ---- Live Game Tracker post preview ----------------------------------
// Compiles the app's real GameAnnouncementRenderer (plus a tiny CLI in
// GamePostRenderer/) with swiftc, so the style editor previews exactly what
// the bot would post. Rebuilt when any of the Swift sources change; until it
// is ready, or without swiftc, the pre-rendered fixtures stand in.
const RENDERER_DIR = path.join(__dirname, 'GamePostRenderer');
const RENDERER_BIN = path.join(__dirname, '.build', `game-post-renderer-${PORT}`);
const APP_SOURCES = path.resolve(__dirname, '../../Sources/SwiftBot');
const RENDERER_SOURCES = [
  ...fs.readdirSync(RENDERER_DIR).filter((f) => f.endsWith('.swift')).map((f) => path.join(RENDERER_DIR, f)),
  ...['Models/GameTrackingModels.swift', 'Models/GameMetrics.swift', 'Models/GameRankTiers.swift',
    'Models/GameAnnouncementStyle.swift', 'Services/GameAnnouncementRenderer.swift',
    'Services/GameSessionSummaryBuilder.swift', 'Models/FinalsIDModels.swift', 'Services/FinalsIDRuntime.swift']
    .map((f) => path.join(APP_SOURCES, f))
];
let rendererReady = false;

function buildGamePostRenderer() {
  try {
    const built = fs.statSync(RENDERER_BIN).mtimeMs;
    if (RENDERER_SOURCES.every((f) => fs.statSync(f).mtimeMs < built)) { rendererReady = true; return; }
  } catch {}
  fs.mkdirSync(path.dirname(RENDERER_BIN), { recursive: true });
  console.log('[gametracker] compiling the post renderer for live previews…');
  execFile('swiftc', ['-O', '-o', RENDERER_BIN, ...RENDERER_SOURCES], (error, _out, stderr) => {
    if (error) {
      console.log('[gametracker] renderer build failed; previews use fixtures.\n' + String(stderr).split('\n').filter((l) => l.includes('error')).slice(0, 5).join('\n'));
      return;
    }
    rendererReady = true;
    console.log('[gametracker] live post previews ready');
  });
}
// Regression fixtures always use canned previews and need no filesystem polling.
if (!process.env.FIXED_NOW) {
  buildGamePostRenderer();
  RENDERER_SOURCES.forEach((f) => fs.watchFile(f, { interval: 1500 }, () => { rendererReady = false; buildGamePostRenderer(); }));
}

function renderGamePostPreview(style) {
  if (rendererReady) {
    const player = gametracker.players?.find(p => p.id === style.previewPlayerID)
      || (gametracker.players || []).find((p) => p.isEnabled && p.score) || gametracker.players?.[0];
    try {
      return JSON.parse(execFileSync(RENDERER_BIN, [], {
        input: JSON.stringify({ style, rankEmojis: RANK_ARTWORK ? Object.fromEntries(fs.readdirSync(path.join(ROOT, 'assets/ranks/the-finals')).filter(file => file.endsWith('-1.png') || file === 'ruby.png').map((file, i) => { const name = 'swiftbot_tf_' + file.slice(0, -4).split('-')[0]; return [name, `<:${name}:${String(900000000000000000n + BigInt(i))}>`]; })) : {}, sampleDiscordIDs: RANK_ARTWORK ? SAMPLE_DISCORD_IDS : [], player: player && { displayName: player.displayName, score: player.score, rankName: player.rankName, season: player.season, discordUserID: player.discordUserID } }),
        timeout: 3000
      }).toString());
    } catch (error) {
      console.log('[gametracker] renderer failed:', error.message);
    }
  }
  return fixtures.gametrackerStylePreviews[style?.layout] || fixtures.gametrackerStylePreviews.card;
}

// Synthetic audio for the local soundboard and Announcer fixtures.
function previewWave(res, duration) {
  const wave = Buffer.alloc(44 + 16000 * duration);
  wave.write('RIFF'); wave.writeUInt32LE(wave.length - 8, 4); wave.write('WAVEfmt ', 8);
  wave.writeUInt32LE(16, 16); wave.writeUInt16LE(1, 20); wave.writeUInt16LE(1, 22);
  wave.writeUInt32LE(8000, 24); wave.writeUInt32LE(16000, 28); wave.writeUInt16LE(2, 32);
  wave.writeUInt16LE(16, 34); wave.write('data', 36); wave.writeUInt32LE(wave.length - 44, 40);
  for (let i = 44; i < wave.length; i += 2) wave.writeInt16LE(Math.sin(i / 6) * 300, i);
  res.writeHead(200, { 'Content-Type': 'audio/wav' });
  return res.end(wave);
}

// Mutable session copy so the editor's save/toggle/delete round-trip.
let announcer = JSON.parse(JSON.stringify(fixtures.announcer));
let patchy = JSON.parse(JSON.stringify(fixtures.patchy));
let wikibridge = JSON.parse(JSON.stringify(fixtures.wikibridge));
let config = JSON.parse(JSON.stringify(fixtures.config));
let automationRules = JSON.parse(JSON.stringify(fixtures.automationRules));
let welcomeFlow = JSON.parse(JSON.stringify(fixtures.welcomeFlow));
let gametracker = JSON.parse(JSON.stringify(fixtures.gametracker));
let sweep = JSON.parse(JSON.stringify(fixtures.sweep));

function sendJSON(res, body, statusCode = 200) {
  const payload = JSON.stringify(body);
  res.writeHead(statusCode, {
    'Content-Type': 'application/json; charset=utf-8',
    'Cache-Control': 'no-store'
  });
  res.end(payload);
}

function readBody(req) {
  return new Promise((resolve) => {
    let raw = '';
    req.on('data', (chunk) => { raw += chunk; });
    req.on('end', () => {
      try { resolve(JSON.parse(raw || '{}')); } catch { resolve({}); }
    });
  });
}

// Same idea as RecordingSteamArtworkService: proxy Steam's portrait library
// art so the page only ever loads same-origin images.
const STEAM_APP_IDS = { 'the finals': 2073850, 'apex legends': 1172470, 'helldivers 2': 553850, 'counter-strike 2': 730 };
const posterCache = new Map();
function sendGameArt(res, game) {
  const appID = STEAM_APP_IDS[String(game || '').toLowerCase()];
  // Steam first; Twitch box art by name for games Steam doesn't carry.
  // A 302 from Twitch means its "404_boxart" placeholder, so treat as none.
  const url = appID
    ? `https://cdn.cloudflare.steamstatic.com/steam/apps/${appID}/library_600x900.jpg`
    : `https://static-cdn.jtvnw.net/ttv-boxart/${encodeURIComponent(String(game || ''))}-600x800.jpg`;
  const send = (buf) => { res.writeHead(200, { 'Content-Type': 'image/jpeg', 'Cache-Control': 'private, max-age=86400' }); res.end(buf); };
  if (posterCache.has(url)) return send(posterCache.get(url));
  require('https').get(url, (up) => {
    if (up.statusCode !== 200) { up.resume(); return sendJSON(res, { error: 'artwork_unavailable' }, 404); }
    const chunks = [];
    up.on('data', c => chunks.push(c));
    up.on('end', () => { const buf = Buffer.concat(chunks); posterCache.set(url, buf); send(buf); });
  }).on('error', () => sendJSON(res, { error: 'artwork_unavailable' }, 404));
}

// Mirrors AdminWebAnalyticsPeriodPayload with plausible, deterministic numbers.
function analyticsPeriodFixture(period) {
  const p = ['7d', '30d', '365d'].includes(period) ? period : '7d';
  const now = new Date();
  const wave = (i, base, amp) => Math.max(0, Math.round(base + amp * Math.sin(i * 1.3) + (i % 3) * amp * 0.2));
  let buckets;
  if (p === '365d') {
    buckets = Array.from({ length: 12 }, (_, i) => {
      const d = new Date(now.getFullYear(), now.getMonth() - (11 - i), 1);
      return { label: d.toLocaleDateString('en', { month: 'short' }), start: d.toISOString(), voiceSessions: wave(i, 380, 90), voiceMinutes: wave(i, 16000, 4000), commands: wave(i, 900, 250), messages: wave(i, 14000, 3500), joins: wave(i, 22, 9), leaves: wave(i, 8, 5) };
    });
  } else {
    const n = p === '7d' ? 7 : 30;
    buckets = Array.from({ length: n }, (_, i) => {
      const d = new Date(now.getFullYear(), now.getMonth(), now.getDate() - (n - 1 - i));
      const label = n === 7 ? d.toLocaleDateString('en', { weekday: 'short' }) : d.toLocaleDateString('en', { day: 'numeric', month: 'short' });
      return { label, start: d.toISOString(), voiceSessions: wave(i, 14, 8), voiceMinutes: wave(i, 600, 250), commands: wave(i, 40, 18), messages: wave(i, 480, 160), joins: wave(i, 1, 1.5), leaves: i % 4 === 0 ? 1 : 0 };
    });
  }
  const sum = key => buckets.reduce((t, b) => t + b[key], 0);
  const scale = { '7d': 1, '30d': 4, '365d': 50 }[p];
  buckets.forEach((bucket, i) => {
    bucket.recordings = p === '7d' ? [1, 2, 0, 2, 1, 1, 3][i] : wave(i, scale, scale / 2);
  });
  const rankPoints = (start, deltas) => deltas.map((d, i) => ({ date: new Date(now.getTime() - (deltas.length - i) * 86400000 * (p === '365d' ? 20 : p === '30d' ? 3 : 1)).toISOString(), score: start += d, rankName: 'Gold' }));
  return {
    period: p, label: { '7d': 'last 7 days', '30d': 'last 30 days', '365d': 'last 12 months' }[p], buckets,
    hourlyVoice: [6,3,1,0,0,0,1,2,3,4,5,6,8,9,10,12,15,19,24,30,36,41,33,14].map(v => v * scale),
    hourlyMessages: [20,8,3,1,0,1,4,12,25,30,34,40,52,48,45,50,58,66,72,80,90,95,70,40].map(v => v * scale),
    totals: { voiceSessions: sum('voiceSessions'), voiceSeconds: sum('voiceMinutes') * 60, averageSessionSeconds: 2460, commands: sum('commands'), failedCommands: 3 * scale,
      messages: sum('messages'), joins: sum('joins'), leaves: sum('leaves'), previousVoiceSessions: Math.round(sum('voiceSessions') * 0.88),
      previousVoiceSeconds: Math.round(sum('voiceMinutes') * 60 * 1.05), previousMessages: Math.round(sum('messages') * 0.9),
      previousCommands: Math.round(sum('commands') * 0.92), previousRecordings: 8 * scale },
    topVoiceUsers: [['sam', 50400, true], ['jonwatso', 41000, true], ['alex', 34860, false], ['jordan', 21900, true], ['Taylor', 9100, false]]
      .map(([name, s, live]) => ({ name, seconds: s * scale, sessions: Math.round(s / 2400) * scale, inVoiceNow: live })),
    voiceChannels: [['General Voice', 1900], ['Stream Room', 760], ['AFK', 40]].map(([title, c]) => ({ title, count: c * scale })),
    topCommands: [['/announce', 41], ['/rank', 27], ['/timestamp', 15], ['/music', 9], ['/roll', 6]].map(([title, c]) => ({ title, count: c * scale })),
    topCommandUsers: [['jonwatso', 38], ['Sam', 30], ['Alex', 17], ['Jordan', 8]].map(([title, c]) => ({ title, count: c * scale })),
    topPosters: [['Sam', 1240], ['jonwatso', 980], ['Alex', 610], ['Jordan', 330], ['Taylor', 120]].map(([title, c]) => ({ title, count: c * scale })),
    messageChannels: [['#general', 2100], ['#game-chat', 1240], ['#stream-chat', 380], ['#announcements', 60]].map(([title, c]) => ({ title, count: c * scale })),
    topWords: [['finals', 212], ['tonight', 140], ['ranked', 131], ['gg', 120], ['stream', 96], ['patch', 77], ['cashout', 70], ['lol', 64], ['squad', 51], ['vault', 40]].map(([title, c]) => ({ title, count: c * scale })),
    topEmoji: [['😂', 220], ['🔥', 140], ['💀', 96], ['👀', 71], ['🎉', 44], ['❤️', 30]].map(([title, c]) => ({ title, count: c * scale })),
    streak: { name: 'sam', days: 5 },
    rankSeries: [
      { name: 'jonwatso', game: 'THE FINALS', points: rankPoints(27100, [0, 420, 380, -210, 816, -183, -674]) },
      { name: 'sam', game: 'THE FINALS', points: rankPoints(17600, [0, 300, 120, 400]) }
    ],
    clipsByGame: [['THE FINALS', 3], ['Minecraft', 3], ['Helldivers 2', 2], ['Apex Legends', 2]].map(([title, c]) => ({ title, count: c * scale })),
    featureUses: { announcer: 72 * scale, patchy: 8 * scale, gametracker: 12 * scale, sweep: 140 * scale },
    messagesAvailable: true, rewindEnabled: true
  };
}

function textChannelsForPreview() {
  return (fixtures.sweep.textChannelsByServer['1001'] || []).slice(0, 12);
}

// Replay fixtures, mirroring ServerReplay / PersonalReplay / the recap APIs.
const replayMembers = [['412378964087275541', 'jonwatso'], ['280129381292318720', 'Sam'], ['280129381292318721', 'Alex'], ['280129381292318722', 'Jordan'], ['280129381292318723', 'Taylor'], ['280129381292318724', 'Morgan']];
const recapState = { channelID: 't101', monthly: true, yearly: false, lastMonthlyKey: null, lastYearlyKey: null, personalDMs: false };
let dmProgress = null;
// Operators, shaped like AdminWebOperatorsPayload.
const operatorState = {
  byNode: { [config.swiftMesh.nodeName]: '412378964087275541' },
  alerts: { discordDisconnected: true, nodeOffline: true, recordingsUnreachable: true, errorBurst: true, roleChanges: false }
};
const operatorAlertTitles = { discordDisconnected: 'Discord disconnected', nodeOffline: 'Mac went offline', recordingsUnreachable: 'Recordings folder unreachable', errorBurst: 'Errors piling up', roleChanges: 'Role changes' };
function operatorsFixture() {
  const names = [config.swiftMesh.nodeName, 'Studio', 'Old MacBook'];
  return {
    thisNode: config.swiftMesh.nodeName,
    nodes: names.map(name => ({ name, operatorID: operatorState.byNode[name] || null, isThisNode: name === config.swiftMesh.nodeName })),
    alerts: Object.keys(operatorAlertTitles).map(id => ({ id, title: operatorAlertTitles[id], enabled: !!operatorState.alerts[id] })),
    members: fixtures.config.userTimezones.members
  };
}
// Who was in each sample clip, as AppModel.clipPeopleIndex would work out.
const clipCrew = [['300000000000000003', 'Gabe'], ['280129381292318720', 'Sam'], ['280129381292318721', 'Alex'], ['412378964087275541', 'jonwatso'], ['280129381292318722', 'Jordan']];
const sourceOwners = { clips: '412378964087275541' };
function withClipPeople(item, i) {
  const recordedByID = sourceOwners.clips || null;
  const people = clipCrew.filter(([id], j) => id === recordedByID || (j === 0 ? i % 3 !== 2 : (i + j) % 3 === 0)).map(([id, name]) => ({ id, name }));
  return withGameFix({ ...item, people, recordedByID });
}
// Fix Match, as AppModel.resolvedMediaGameName: this clip's fix, then one
// for every clip detected as the same game, then the filename's game.
const gameFixes = { clip: {}, detected: {} };
function withGameFix(item) {
  const detected = item.gameName;
  const clipFix = gameFixes.clip[item.id];
  const gameName = clipFix || gameFixes.detected[detected.toLowerCase()] || detected;
  return { ...item, gameName, detectedGameName: detected, gameMatch: clipFix ? 'clip' : gameName !== detected ? 'detected' : null };
}
const previewSteamGames = ['Call of Duty®: Black Ops 6', 'Call of Duty®: Modern Warfare® III', 'THE FINALS', 'Apex Legends™', 'Counter-Strike 2', 'Marvel Rivals', 'Helldivers™ 2', 'Overwatch® 2']
  .map((name, i) => ({ name, steamAppID: String(2_000_000 + i) }));
// SwiftMesh: a Primary with one Fail Over, mirroring AdminWebSwiftMeshPayload.
const meshState = { handoverScheduledAt: null, handoverEndsAt: null, lastRunAt: new Date(Date.now() - 3 * 86400000).toISOString(), lastRunOK: true, forgotten: new Set(SHOWCASE ? ['Old MacBook'] : []), icons: {} };
function swiftMeshFixture() {
  const cfg = config.swiftMesh;
  const mode = { leader: 'Leader', standby: 'Standby', standalone: 'Standalone' }[String(cfg.mode).toLowerCase()] || cfg.mode;
  const now = Date.now();
  if (meshState.handoverScheduledAt && new Date(meshState.handoverScheduledAt).getTime() <= now) {
    meshState.handoverScheduledAt = null;
    meshState.handoverEndsAt = new Date(now + 60000).toISOString();
  }
  if (meshState.handoverEndsAt && new Date(meshState.handoverEndsAt).getTime() <= now) {
    meshState.handoverEndsAt = null;
    meshState.lastRunAt = new Date().toISOString();
    meshState.lastRunOK = true;
  }
  const nodes = mode === 'Standalone' ? [] : [
    { id: 'n1', displayName: cfg.nodeName, hostname: 'preview-mac.local', role: mode === 'Leader' ? 'leader' : 'standby', status: 'healthy', hardwareModel: 'Mac16,10', cpuName: 'Apple M4 Pro', memoryBytes: 48 * 1073741824, uptimeSeconds: 4 * 86400 + 7200, jobsActive: 1, latencyMs: 3, isThisNode: true, follower: null },
    { id: 'n2', displayName: 'Studio', hostname: 'studio.local', role: mode === 'Leader' ? 'standby' : 'leader', status: 'healthy', hardwareModel: 'Mac14,13', cpuName: 'Apple M2 Max', memoryBytes: 64 * 1073741824, uptimeSeconds: 12 * 86400, jobsActive: 0, latencyMs: 18,
      isThisNode: false, follower: mode === 'Leader' ? { mode: 'standby', gatewayConnected: false, outputAllowed: false, lastEventAt: null, activeVoiceMembers: 4, discordLatencyMs: 61, collectedAt: new Date().toISOString() } : null },
    { id: 'n3', displayName: 'Old MacBook', hostname: 'macbook.local', role: 'standby', status: 'disconnected', hardwareModel: 'MacBookPro18,3', cpuName: 'Apple M1 Pro', memoryBytes: 16 * 1073741824, uptimeSeconds: 0, jobsActive: 0, latencyMs: null, isThisNode: false, follower: null }
  ].filter(n => !meshState.forgotten.has(n.displayName));
  return {
    configuredMode: mode, runtimeMode: meshState.handoverEndsAt && mode === 'Leader' ? 'Standby' : mode, runtimeState: 'idle',
    nodeName: cfg.nodeName, leaderAddress: cfg.leaderAddress || 'studio.local', leaderPort: cfg.leaderPort, listenPort: cfg.listenPort, leaderTerm: 7,
    workerOffloadEnabled: cfg.workerOffloadEnabled, offloadAIReplies: cfg.offloadAIReplies, offloadWikiLookups: cfg.offloadWikiLookups,
    autoReclaimAfterHours: cfg.autoReclaimAfterHours, autoReclaimRemainingSeconds: mode === 'Standby' ? 5 * 3600 + 720 : null,
    server: { state: mode === 'Standalone' ? 'inactive' : 'listening', text: mode === 'Standalone' ? 'Disabled' : `Listening on ${cfg.listenPort}` },
    worker: { state: mode === 'Standalone' ? 'inactive' : 'connected', text: mode === 'Leader' ? '1 follower registered' : mode === 'Standby' ? 'Synced with Primary 8s ago' : 'Local only' },
    diagnostics: mode === 'Standalone' ? 'No diagnostics yet' : 'Mesh sync healthy. Last pull from Studio 8s ago (14 files, 0 conflicts).',
    lastJobRoute: 'remote', lastJobNode: 'Studio', lastJobSummary: 'AI reply via worker',
    registeredWorkers: mode === 'Leader' ? nodes.filter(n => !n.isThisNode && n.status !== 'disconnected').length : 0,
    localGatewayLatencyMs: 42,
    handover: { isActive: !!meshState.handoverEndsAt, scheduledAt: meshState.handoverScheduledAt, endsAt: meshState.handoverEndsAt, lastRunAt: meshState.lastRunAt, lastRunOK: meshState.lastRunOK,
      canRun: mode === 'Leader' && !meshState.handoverScheduledAt && !meshState.handoverEndsAt },
    nodes
  };
}
function replayFixture(periodKey) {
  const isYear = /^\d{4}$/.test(periodKey);
  const now = new Date();
  const year = Number(periodKey.slice(0, 4));
  const month = isYear ? null : Number(periodKey.slice(5, 7));
  const scale = isYear ? 1 : 1 / 10;
  const n = (v) => Math.max(0, Math.round(v * scale));
  const timeline = isYear
    ? Array.from({ length: 12 }, (_, i) => ({ label: new Date(year, i, 1).toLocaleDateString('en', { month: 'short' }), messages: year === now.getFullYear() && i > now.getMonth() ? 0 : 9000 + Math.round(6000 * Math.sin(i * 0.9 + 1)) + i * 300, voiceMinutes: 0 }))
    : Array.from({ length: new Date(year, month, 0).getDate() }, (_, i) => ({ label: String(i + 1), messages: 120 + Math.round(240 * Math.abs(Math.sin(i * 0.7))) + (i % 7 === 5 ? 260 : 0), voiceMinutes: 0 }));
  const messages = timeline.reduce((t, b) => t + b.messages, 0);
  const title = isYear ? String(year) : new Date(year, month - 1, 1).toLocaleDateString('en', { month: 'long', year: 'numeric' });
  return {
    guildID: '1001', guildName: 'Swift Lounge', periodKey, periodTitle: title, isYear,
    isComplete: isYear ? year < now.getFullYear() : (year < now.getFullYear() || month < now.getMonth() + 1),
    messages, words: messages * 7, activeDays: isYear ? 274 : timeline.length - 2, chattingMembers: isYear ? 64 : 31,
    busiestDay: isYear ? `${year}-03-14` : `${periodKey}-${String(Math.min(timeline.length, 13)).padStart(2, '0')}`, busiestDayMessages: isYear ? 2412 : 640, peakHour: 21,
    timeline, hourly: [20,8,3,1,0,1,4,12,25,30,34,40,52,48,45,50,58,66,72,80,90,95,70,40],
    topMembers: replayMembers.slice(0, 6).map(([id, title], i) => ({ id, title, count: n([24100, 19880, 12004, 8810, 5020, 2400][i]), signature: ['cashout', 'ranked', 'vault', 'patch', 'stream', null][i] || undefined })),
    topChannels: [['#general', 61000], ['#game-chat', 38400], ['#stream-chat', 9100], ['#memes', 6200]].map(([title, c]) => ({ title, count: n(c) })),
    // Ranked against the rest of the archive, as AppModel.serverReplay does
    // once there's history: each term carries its "new" / "4× usual" note.
    wordsAreDistinctive: true,
    topWords: [['finals', 4821, '6× usual'], ['cashout', 1702, 'new'], ['ranked', 3544, '2.4× usual'], ['vault', 990, 'new'], ['patch', 1980, '3× usual'], ['stream', 2104, '1.8× usual'], ['gabe', 760, '2.1× usual'], ['tonight', 3902, '1.6× usual']].map(([title, c, note]) => ({ title, count: n(c), note })),
    topPhrases: [['gg guys', 812, '2× usual'], ['world tour', 640, 'new'], ['ranked grind', 410, '4.5× usual']].map(([title, c, note]) => ({ title, count: n(c), note })),
    topEmoji: [['😂', 5210], ['🔥', 2410], ['💀', 1890], [':finals_gg:', 1310], ['👀', 1200], ['🎉', 1044]].map(([title, c]) => ({ title, count: n(c) })),
    serverEmoji: [['<:finals_gg:900000000000000001>', 1480], ['<a:party_bird:900000000000000002>', 610], ['<:sadcat:900000000000000003>', 240]].map(([title, c]) => ({ title, count: n(c) })),
    topMessage: { text: 'nobody touch the vault, I left my sandwich in there <:sadcat:900000000000000003>', kind: 'a message', author: 'Sam', people: isYear ? 14 : 6, url: 'https://discord.com/channels/1001/2001/900000000000000101' },
    voiceSeconds: n(1_840_000), voiceSessions: n(2900),
    topVoiceMembers: replayMembers.slice(0, 5).map(([id, title], i) => ({ id, title, count: n([402000, 351000, 219000, 140000, 92000][i]) })),
    topVoiceChannels: [['General Voice', 1_200_000], ['Stream Room', 520_000], ['AFK', 40_000]].map(([title, c]) => ({ title, count: n(c) })),
    commands: n(11716), topCommands: [{ title: '/announce', count: n(4100) }, { title: '/rank', count: n(2700) }],
    joins: n(181), leaves: n(64),
    clipsByGame: [{ title: 'THE FINALS', count: n(120) }, { title: 'Helldivers 2', count: n(64) }],
    rankChanges: [{ name: 'jonwatso', game: 'THE FINALS', from: 21002, to: 28160, rankName: 'Gold' }, { name: 'sam', game: 'THE FINALS', from: 15100, to: 18420, rankName: 'Gold' }]
  };
}

// Discord sees jonwatso's games. Sam and Gabe play on console, so only Game
// Tracker's rank covers them. The rest haven't been gaming and get neither.
function personalExtras(id, isYear) {
  const since = isYear ? 'November' : undefined;
  const game = 'THE FINALS', serverEmoji = { title: '<:finals_gg:900000000000000001>', count: 31 };
  const liked = (people, message) => ({ kind: 'a message', people, url: 'https://discord.com/channels/1001/2001/900000000000000102', ...message });
  const onConsole = { topMessage: liked(9, { text: 'who parked the <:finals_gg:900000000000000001> on the roof' }), voiceCompanion: { title: 'jonwatso', count: 121000 }, rankClimb: { game, from: 'Silver 1', best: 'Gold 3', trackedFrom: since }, favouriteEmoji: { title: '😂', count: 117 }, favouriteServerEmoji: serverEmoji };
  return {
    '412378964087275541': { topMessage: liked(11, { kind: 'a picture' }), topGame: { title: game, count: 174600 }, gamesTrackedFrom: since, rankClimb: { game, best: 'Platinum 3', trackedFrom: since }, favouriteEmoji: { title: '🙁', count: 40 } },
    '280129381292318720': onConsole,
    '300000000000000003': onConsole,
    // From a channel the admin may not be able to see, so it isn't quoted.
    '280129381292318721': { topMessage: { kind: 'a message in a private channel', people: 5 }, favouriteServerEmoji: serverEmoji }
  }[id];
}

async function handleAPI(req, res, pathname, query) {
  if (req.method === 'GET') {
    switch (pathname) {
      case '/api/media/game-details':
        if ((query.get('game') || '').toLowerCase() !== 'the finals') return sendJSON(res, { error: 'details_unavailable' }, 404);
        return sendJSON(res, { appID: '2073850', description: 'Preview description: a competitive combat game show with destructible arenas and team-based action.', genres: ['Action', 'Free to Play'], developers: ['Embark Studios'], positivePercent: 84, reviewLabel: 'Very Positive', reviewCount: 123456 }); // Illustrative preview rating, not live Steam data.
      case '/api/media/game-art': return sendGameArt(res, query.get('game'));
      case '/api/me':
        if (!signedIn) return sendJSON(res, { error: 'unauthorized' }, 401);
        return sendJSON(res, signedInAs === 'member'
          ? { ...fixtures.me, id: '300000000000000003', username: 'gabe', globalName: 'Gabe', role: 'member' }
          : { ...fixtures.me, role: 'admin' });
      case '/api/member/replay': {
        // Gabe's own Replay, shaped like AdminWebMemberReplayPayload.
        const now = new Date();
        const months = Array.from({ length: 14 }, (_, i) => { const d = new Date(now.getFullYear(), now.getMonth() - i, 1); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}`; });
        const periods = [];
        months.forEach(m => { const y = m.slice(0, 4); if (!periods.includes(y)) periods.push(y); periods.push(m); });
        const key = periods.includes(query.get('period')) ? query.get('period') : String(now.getFullYear());
        const r = replayFixture(key);
        const i = 2;
        const msgs = r.topMembers[i]?.count || 0;
        return sendJSON(res, {
          rewindEnabled: true, guilds: [{ id: '1001', name: 'Swift Lounge' }, { id: '1002', name: 'Dev Bunker' }], guildID: query.get('guild') || '1001', periods, periodKey: key,
          replay: { guildID: '1001', guildName: 'Swift Lounge', userID: '300000000000000003', name: 'Gabe', periodKey: r.periodKey, periodTitle: r.periodTitle,
            messages: msgs, words: msgs * 6, activeDays: r.isYear ? 161 : 19, busiestDay: r.busiestDay, busiestDayMessages: Math.round(msgs / 30),
            rank: i + 1, rankedMembers: r.chattingMembers, voiceSeconds: r.topVoiceMembers[i]?.count || 0, voiceSessions: 100, longestSessionSeconds: 15800,
            favouriteVoiceChannel: 'General Voice', voiceRank: i + 1, commands: 700, signatureWords: [{ title: 'cashout', count: 212, note: '6× everyone else' }, { title: 'vault', count: 88, note: 'only you' }, { title: 'tonight', count: 140, note: '2.5× everyone else' }], signaturePhrases: [{ title: 'one more', count: 41, note: '3× everyone else' }], previousPeriodTitle: r.isYear ? String(Number(key) - 1) : 'last month',
            previousMessages: Math.round(msgs * 0.8), previousVoiceSeconds: Math.round((r.topVoiceMembers[i]?.count || 0) * 1.1), ...personalExtras('300000000000000003', r.isYear) }
        });
      }
      case '/api/auth/options': return sendJSON(res, { ...fixtures.authOptions, botOnline: true });
      case '/api/overview': return sendJSON(res, fixtures.overview);
      case '/api/status': return sendJSON(res, previewNodeStatus());
      case '/api/updates': return sendJSON(res, fixtures.updates);
      case '/api/bot/permissions': return sendJSON(res, { ...fixtures.botPermissions, checkedAt: new Date().toISOString() });
      case '/api/analytics': return sendJSON(res, { ...fixtures.analytics, period: analyticsPeriodFixture(query.get('period')) });
      case '/api/rewind': return sendJSON(res, fixtures.rewind);
      case '/api/rewind/recaps': {
        const now = new Date();
        const months = Array.from({ length: 21 }, (_, i) => { const d = new Date(now.getFullYear(), now.getMonth() - i, 1); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}`; });
        return sendJSON(res, { guilds: [{ id: '1001', name: 'Swift Lounge', ...recapState, channels: textChannelsForPreview() }], months,
          dmOptOutCount: 3, lastCatchUpAt: new Date(Date.now() - 5 * 3600000).toISOString(), catchUpAvailable: true, dmProgress });
      }
      case '/api/rewind/recipients': {
        return sendJSON(res, { count: /^\d{4}$/.test(query.get('period') || '') ? 61 : 28 });
      }
      case '/api/rewind/replay': return sendJSON(res, replayFixture(query.get('period') || String(new Date().getFullYear())));
      case '/api/member/clips': {
        // Clips Gabe was in, with who else was there, like AppModel.memberClips.
        const all = fixtures.media.items.map(withClipPeople).map(item => ({ ...item, nodeName: '', sourceName: '', relativePath: '' }))
          .filter(item => item.people.some(p => p.id === '300000000000000003'));
        const game = query.get('game');
        const items = game ? all.filter(i => i.gameName === game) : all;
        const pageSize = Number(query.get('pageSize')) || 24;
        const games = [...new Set(all.map(i => i.gameName))];
        return sendJSON(res, { generatedAt: new Date().toISOString(), sources: [], items: items.slice(0, pageSize), games,
          gameSummaries: games.map(name => ({ name, clipCount: all.filter(i => i.gameName === name).length, latestAt: null, totalBytes: 0 })),
          selectedSourceID: null, selectedDateRange: 'all', selectedGame: game || null, page: 1, pageSize, totalItems: items.length, totalPages: 1 });
      }
      case '/api/rewind/member': {
        const id = query.get('user');
        const r = replayFixture(query.get('period') || String(new Date().getFullYear()));
        const i = Math.max(0, replayMembers.findIndex(m => m[0] === id));
        const msgs = r.topMembers[i]?.count || 0;
        return sendJSON(res, { guildID: '1001', guildName: 'Swift Lounge', userID: id, name: replayMembers[i][1], periodKey: r.periodKey, periodTitle: r.periodTitle,
          messages: msgs, words: msgs * 6, activeDays: r.isYear ? 201 - i * 20 : 22 - i, busiestDay: r.busiestDay, busiestDayMessages: Math.round(msgs / 30),
          rank: i + 1, rankedMembers: r.chattingMembers, voiceSeconds: r.topVoiceMembers[i]?.count || 0, voiceSessions: 120 - i * 10, longestSessionSeconds: 17400 - i * 1800,
          favouriteVoiceChannel: 'General Voice', voiceRank: i + 1, commands: 900 - i * 100, optedOut: false, signatureWords: [{ title: 'cashout', count: 212, note: '6× everyone else' }, { title: 'vault', count: 88, note: 'only you' }, { title: 'tonight', count: 140, note: '2.5× everyone else' }], signaturePhrases: [{ title: 'one more', count: 41, note: '3× everyone else' }], ...personalExtras(id, r.isYear) });
      }
      case '/api/rewind/phrase': {
        const q = (query.get('q') || '').trim();
        if (/^(zzz|nothing)/i.test(q)) return sendJSON(res, { phrase: q, total: 0, messages: 0, scanned: 182441, firstSeen: null, lastSeen: null, byUser: [], byMonth: [], topChannel: null });
        return sendJSON(res, { phrase: q, total: 812, messages: 790, scanned: 182441, firstSeen: '2026-01-03T20:11:00Z', lastSeen: new Date().toISOString(),
          byUser: replayMembers.slice(0, 5).map(([id, title], i) => ({ id, title, count: [301, 212, 140, 88, 41][i] })),
          byMonth: Array.from({ length: 9 }, (_, i) => ({ title: `2026-${String(i + 1).padStart(2, '0')}`, count: 40 + Math.round(70 * Math.abs(Math.sin(i))) })),
          topChannel: '#game-chat' });
      }
      case '/api/announcer': return sendJSON(res, announcer);
      case '/api/announcer/live': return sendJSON(res, announcer.liveState);
      case '/api/integrations': {
        const { paired, connection, ...highlighter } = config.highlighter;
        return sendJSON(res, {
          paired, highlighter, connection, swiftMiner: config.swiftMiner, issues: [],
          servers: patchy.servers, textChannelsByServer: patchy.textChannelsByServer,
          providers: [
            { id: 'emojigg', name: 'Emoji.gg', enabled: true, configured: true, connected: true },
            { id: 'myinstants', name: 'Myinstants', enabled: true, configured: true }
          ]
        });
      }
      case '/api/config': return sendJSON(res, config);
      case '/api/settings': return sendJSON(res, { prefix: fixtures.config.commands.prefix });
      case '/api/commands': return sendJSON(res, fixtures.commands);
      case '/api/music/preview': return sendJSON(res, fixtures.musicPreview);
      case '/api/access': return sendJSON(res, fixtures.access);
      case '/api/activity': return sendJSON(res, fixtures.activity);
      case '/api/activity/export':
        res.writeHead(200, { 'Content-Type': 'text/plain; charset=utf-8', 'Content-Disposition': 'attachment; filename="SwiftBot-Diagnostics-preview.txt"' });
        return res.end('=== SwiftBot Diagnostic Report ===\n(preview)\n');
      case '/api/events':
      case '/api/automations': {
        const category = pathname === '/api/events' ? 'events' : query.get('category') || 'automation';
        return sendJSON(res, fixtures.automations(category, automationRules[category]));
      }
      case '/api/welcome-flow': return sendJSON(res, welcomeFlow);
      case '/api/patchy': return sendJSON(res, patchy);
      case '/api/patchy/swiftminer/games': {
        // Stands in for SwiftMiner's Twitch directory search.
        const q = (query.get('q') || '').trim().toLowerCase();
        const directory = ['THE FINALS', 'The Forest', 'Rust', 'Marvel Rivals', 'Marathon', 'Overwatch 2'];
        const loose = q.replace(/[^a-z0-9]/g, '');
        const games = directory
          .filter(name => {
            const n = name.toLowerCase().replace(/[^a-z0-9]/g, '');
            return n.includes(loose) || loose.slice(0, 4) === n.slice(0, 4);
          })
          .map((name, i) => ({ id: String(1000 + i), name, boxArtURL: null }));
        return sendJSON(res, { games });
      }
      case '/api/aibots': return sendJSON(res, fixtures.aibots);
      case '/api/swiftmesh': {
        const mesh = swiftMeshFixture();
        mesh.nodes = mesh.nodes.map(n => ({ ...n, operatorID: operatorState.byNode[n.displayName] || null, iconOverride: meshState.icons[n.displayName] || null }));
        mesh.iconOptions = [
          { symbol: 'laptopcomputer', label: 'Laptop' }, { symbol: 'macbook', label: 'MacBook' },
          { symbol: 'desktopcomputer', label: 'Desktop' }, { symbol: 'macmini', label: 'Mac mini' },
          { symbol: 'macstudio', label: 'Mac Studio' }, { symbol: 'macpro.gen3', label: 'Mac Pro' },
          { symbol: 'server.rack', label: 'Server rack' }
        ];
        // Ruru, the ownership witness (display state only, like the app).
        // A web pairing "approves" six seconds after it's requested.
        if (meshState.ruruPairing?.state === 'waiting' && Date.now() - meshState.ruruPairing.at > 6000) {
          meshState.ruruPairing = { state: 'connected' };
          meshState.ruruConnected = true;
        }
        if (meshState.ruruPairing) mesh.ruruPairing = { state: meshState.ruruPairing.state, message: meshState.ruruPairing.message };
        if (mesh.configuredMode !== 'Standalone' || meshState.ruruConnected) mesh.witness = { host: 'ruru.example.com', health: 'ready', leaseHeld: mesh.configuredMode === 'Leader', preferenceStatus: 'current', preferredPrimary: 'Studio', preferredIsThisMac: false, currentOwner: 'Preview Mac (this Mac)' };
        mesh.ruruUnreachablePolicy = mesh.configuredMode === 'Leader' ? (meshState.ruruUnreachablePolicy || 'pauseOnLeaseExpiry') : 'pauseOnLeaseExpiry';
        mesh.holdingPrimaryWhileWitnessUnreachable = Boolean(mesh.configuredMode === 'Leader' && mesh.witness?.health === 'unreachable' && !mesh.witness?.leaseHeld && mesh.runtimeMode === 'Leader' && mesh.ruruUnreachablePolicy === 'stayPrimary');
        return sendJSON(res, mesh);
      }
      case '/api/operators': return sendJSON(res, operatorsFixture());
      case '/api/wikibridge': return sendJSON(res, wikibridge);
      case '/api/sweep': return sendJSON(res, sweep);
      case '/api/gametracker': {
        const installedSet = gametracker._installedEmojiServers || (gametracker._installedEmojiServers = new Set(['123456789012345678']));
        const emojiServers = [
          { id: '123456789012345678', name: 'Preview server', installedCount: installedSet.has('123456789012345678') ? 6 : 0, expectedCount: 6 },
          { id: '234567890123456789', name: 'Second server', installedCount: installedSet.has('234567890123456789') ? 6 : 0, expectedCount: 6 }
        ];
        return sendJSON(res, { ...gametracker, emojiServers, stylePreview: renderGamePostPreview(gametracker.announcementStyle || {}) });
      }
      case '/api/member/expressions':
        return sendJSON(res, { servers: [{ id: '123456789012345678', name: 'Preview server' }],
          guildID: '123456789012345678', allowed: true, dailyLimit: 3,
          submissions: [{ id: 'preview-bell', kind: 'emoji', author: 'Alex', name: 'bell', status: 'pending', votes: 2, mine: false }] });
      case '/api/expressions/discover': {
        const sound = query.get('provider') === 'myinstants';
        const source = { provider: sound ? 'Myinstants' : 'Emoji.gg', itemID: '1', author: 'Fixture artist',
          page: sound ? 'https://www.myinstants.com/en/instant/example/' : 'https://emoji.gg/emoji/fixture', license: sound ? 'Check usage rights' : 'Check item licence',
          title: sound ? 'applause.wav' : 'happy_bell' };
        const duration = query.get('duration') === 'quick' ? 2 : query.get('duration') === 'all' ? 6 : 5.2;
        const id = sound ? duration === 2 ? 'short' : duration === 6 ? 'long' : 'sound' : 'bell';
        return sendJSON(res, { results: [{ id, source, duration: sound ? duration : null, animated: false }],
          more: query.get('page') === '1' });
      }
      case '/api/expressions/discover/media':
        if (['short', 'sound', 'long'].includes(query.get('id'))) {
          const duration = query.get('id') === 'short' ? 2 : query.get('id') === 'long' ? 6 : 5.2;
          return previewWave(res, duration);
        }
        res.writeHead(200, { 'Content-Type': 'image/png' });
        return res.end(fs.readFileSync(path.join(ROOT, 'assets/ranks/the-finals/gold-1.png')));
      case '/api/member/expressions/media':
        res.writeHead(200, { 'Content-Type': 'image/png' });
        return res.end(Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=', 'base64'));
      case '/api/expressions/sound-usage': {
        const sounds = {};
        for (const { id, totalUses, uses30d, uses60d, uses90d, lastUsedAt } of globalThis.__previewExpressions?.sounds || []) {
          sounds[id] = { totalUses, uses30d, uses60d, uses90d, lastUsedAt };
        }
        return sendJSON(res, { guildID: query.get('guildId'), online: true, channelName: 'Lounge', sounds });
      }
      case '/api/expressions': {
        const guildID = (query.get ? query.get('guildId') : query.guildId) || '123456789012345678';
        if (!globalThis.__previewExpressions) {
          const hoursAgo = (h) => new Date(Date.now() - h * 3600_000).toISOString();
          globalThis.__previewExpressions = {
            lastSyncedAt: hoursAgo(0.02),
            collections: [
              { id: 'col-finals', name: 'THE FINALS', kind: 'emoji', createdAt: hoursAgo(200) },
              { id: 'col-memes', name: 'Memes', kind: 'emoji', createdAt: hoursAgo(180) },
              { id: 'col-seasonal', name: 'Seasonal', kind: null, createdAt: hoursAgo(150) },
              { id: 'col-classic-sfx', name: 'Classic soundboard', kind: 'sound', createdAt: hoursAgo(120) }
            ],
            dismissedRenames: new Set(),
            emojis: [
              { id: '100000000000000001', name: 'swiftbot_tf_ruby', animated: false, available: true, managed: false, creatorName: 'SwiftBot', imageURL: '/assets/ranks/the-finals/ruby.png', totalUses: 214, uses30d: 64, uses60d: 120, uses90d: 185, messageUses: 152, reactionUses: 62, lastUsedAt: hoursAgo(2), isFavourite: true, isProtected: true, isBotManaged: true, collectionIDs: ['col-finals'], poorNameReason: null },
              { id: '100000000000000002', name: 'swiftbot_tf_diamond', animated: false, available: true, managed: false, creatorName: 'SwiftBot', imageURL: '/assets/ranks/the-finals/diamond-1.png', totalUses: 138, uses30d: 41, uses60d: 82, uses90d: 124, messageUses: 90, reactionUses: 48, lastUsedAt: hoursAgo(5), isFavourite: true, isProtected: false, isBotManaged: true, collectionIDs: ['col-finals'], poorNameReason: null },
              { id: '100000000000000003', name: 'party_parrot', animated: true, available: true, managed: false, creatorName: 'jonwatso', imageURL: '/assets/ranks/the-finals/platinum-1.png', totalUses: 89, uses30d: 19, uses60d: 44, uses90d: 71, messageUses: 34, reactionUses: 55, lastUsedAt: hoursAgo(18), isFavourite: false, isProtected: false, collectionIDs: ['col-memes'], poorNameReason: null },
              { id: '100000000000000004', name: 'image_20261214', animated: false, available: true, managed: false, creatorName: 'alex', imageURL: '/assets/ranks/the-finals/bronze-1.png', totalUses: 0, uses30d: 0, uses60d: 0, uses90d: 0, messageUses: 0, reactionUses: 0, lastUsedAt: null, isFavourite: false, isProtected: false, collectionIDs: ['col-memes'], poorNameReason: 'Looks like an auto-generated filename' },
              { id: '100000000000000005', name: 'gif_final_v2', animated: true, available: true, managed: false, creatorName: 'sam', imageURL: '/assets/ranks/the-finals/silver-1.png', totalUses: 3, uses30d: 0, uses60d: 0, uses90d: 3, messageUses: 2, reactionUses: 1, lastUsedAt: hoursAgo(960), isFavourite: false, isProtected: false, collectionIDs: [], poorNameReason: 'Contains draft or version suffix' }
            ],
            sounds: [
              { id: '200000000000000001', name: 'Airhorn', volume: 0.85, emojiID: null, emojiName: '📣', available: true, creatorName: 'jonwatso', audioURL: '', totalUses: 57, uses30d: 22, uses60d: 39, uses90d: 51, lastUsedAt: hoursAgo(3), durationSeconds: 2.4, waveformPeaks: [0.2, 0.7, 0.95, 1, 0.88, 0.92, 0.85, 0.78, 0.65, 0.72, 0.8, 0.6, 0.5, 0.42, 0.35, 0.25, 0.18, 0.12], isFavourite: true, isProtected: true, collectionIDs: ['col-classic-sfx'], poorNameReason: null },
              { id: '200000000000000002', name: 'Bruh', volume: 1.0, emojiID: null, emojiName: '🗿', available: true, creatorName: 'sam', audioURL: '', totalUses: 34, uses30d: 11, uses60d: 23, uses90d: 31, lastUsedAt: hoursAgo(14), durationSeconds: 1.1, waveformPeaks: [0.15, 0.55, 0.9, 1, 0.85, 0.7, 0.62, 0.48, 0.38, 0.28, 0.2, 0.14, 0.1, 0.08, 0.08, 0.08, 0.08, 0.08], isFavourite: false, isProtected: false, collectionIDs: ['col-classic-sfx'], poorNameReason: null },
              { id: '200000000000000003', name: 'sound_001', volume: 0.65, emojiID: null, emojiName: '🦗', available: true, creatorName: 'alex', audioURL: '', totalUses: 0, uses30d: 0, uses60d: 0, uses90d: 0, lastUsedAt: null, durationSeconds: 3.6, waveformPeaks: [0.1, 0.35, 0.4, 0.12, 0.1, 0.38, 0.42, 0.15, 0.1, 0.36, 0.4, 0.14, 0.1, 0.32, 0.38, 0.15, 0.1, 0.08], isFavourite: false, isProtected: false, collectionIDs: [], poorNameReason: 'Looks like an auto-generated filename' }
            ],
            vault: [
              { id: 'v-0001', kind: 'emoji', guildID: '123456789012345678', originalID: '100000000000000099', currentDiscordID: null, name: 'crown_react', previousNames: [], animated: false, volume: null, emojiID: null, emojiName: null, mediaURL: '/assets/ranks/the-finals/gold-1.png', byteCount: 28672, contentHash: 'h-crown', durationSeconds: null, waveformPeaks: null, isFavourite: true, isProtected: false, collectionIDs: ['col-finals'], totalUses: 42, uses30d: 0, lastUsedAt: hoursAgo(320), isDuplicate: false, archivedAt: hoursAgo(72) },
              { id: 'v-0002', kind: 'emoji', guildID: '123456789012345678', originalID: '100000000000000098', currentDiscordID: null, name: 'party_blob', previousNames: [], animated: true, volume: null, emojiID: null, emojiName: null, mediaURL: '/assets/ranks/the-finals/platinum-2.png', byteCount: 64200, contentHash: 'h-blob', durationSeconds: null, waveformPeaks: null, isFavourite: false, isProtected: false, collectionIDs: ['col-memes'], totalUses: 27, uses30d: 0, lastUsedAt: hoursAgo(500), isDuplicate: false, archivedAt: hoursAgo(120) },
              { id: 'v-0003', kind: 'emoji', guildID: '123456789012345678', originalID: '100000000000000001', currentDiscordID: '100000000000000001', name: 'swiftbot_tf_ruby', previousNames: [], animated: false, volume: null, emojiID: null, emojiName: null, mediaURL: '/assets/ranks/the-finals/ruby.png', byteCount: 21500, contentHash: 'h-ruby', durationSeconds: null, waveformPeaks: null, isFavourite: true, isProtected: true, collectionIDs: ['col-finals'], totalUses: 214, uses30d: 64, lastUsedAt: hoursAgo(2), isDuplicate: false, archivedAt: hoursAgo(24) },
              { id: 'v-0004', kind: 'emoji', guildID: '123456789012345678', originalID: '100000000000000002', currentDiscordID: '100000000000000002', name: 'swiftbot_tf_diamond', previousNames: [], animated: false, volume: null, emojiID: null, emojiName: null, mediaURL: '/assets/ranks/the-finals/diamond-1.png', byteCount: 22100, contentHash: 'h-diamond', durationSeconds: null, waveformPeaks: null, isFavourite: true, isProtected: false, collectionIDs: ['col-finals'], totalUses: 138, uses30d: 41, lastUsedAt: hoursAgo(5), isDuplicate: false, archivedAt: hoursAgo(24) },
              { id: 'v-0005', kind: 'emoji', guildID: '123456789012345678', originalID: '100000000000000003', currentDiscordID: '100000000000000003', name: 'party_parrot', previousNames: [], animated: true, volume: null, emojiID: null, emojiName: null, mediaURL: '/assets/ranks/the-finals/platinum-1.png', byteCount: 54000, contentHash: 'h-parrot', durationSeconds: null, waveformPeaks: null, isFavourite: false, isProtected: false, collectionIDs: ['col-memes'], totalUses: 89, uses30d: 19, lastUsedAt: hoursAgo(18), isDuplicate: false, archivedAt: hoursAgo(24) },
              { id: 'v-0006', kind: 'sound', guildID: '123456789012345678', originalID: '200000000000000099', currentDiscordID: null, name: 'Xmas Bells', previousNames: [], animated: false, volume: 0.8, emojiID: null, emojiName: '🔔', mediaURL: '', byteCount: 61440, contentHash: 'h-xmas', durationSeconds: 2.8, waveformPeaks: [0.3, 0.8, 0.95, 0.7, 0.5, 0.85, 0.9, 0.65, 0.45, 0.75, 0.6, 0.4, 0.3, 0.25, 0.2, 0.15, 0.12, 0.1], isFavourite: false, isProtected: false, collectionIDs: ['col-seasonal'], totalUses: 19, uses30d: 0, lastUsedAt: hoursAgo(600), isDuplicate: false, archivedAt: hoursAgo(240) },
              { id: 'v-0007', kind: 'sound', guildID: '123456789012345678', originalID: '200000000000000001', currentDiscordID: '200000000000000001', name: 'Airhorn', previousNames: [], animated: false, volume: 0.85, emojiID: null, emojiName: '📣', mediaURL: '', byteCount: 49200, contentHash: 'h-airhorn', durationSeconds: 2.4, waveformPeaks: [0.2, 0.7, 0.95, 1, 0.88, 0.92, 0.85, 0.78, 0.65, 0.72, 0.8, 0.6, 0.5, 0.42, 0.35, 0.25, 0.18, 0.12], isFavourite: true, isProtected: true, collectionIDs: ['col-classic-sfx'], totalUses: 57, uses30d: 22, lastUsedAt: hoursAgo(3), isDuplicate: false, archivedAt: hoursAgo(24) }
            ]
          };
        }
        const store = globalThis.__previewExpressions;
        const activeEmojiIDs = new Set(store.emojis.map(e => e.id));
        const activeSoundIDs = new Set(store.sounds.map(s => s.id));
        const vaultedByEmoji = new Map(store.vault.filter(v => v.kind === 'emoji').map(v => [v.currentDiscordID || v.originalID, v]));
        const vaultedBySound = new Map(store.vault.filter(v => v.kind === 'sound').map(v => [v.currentDiscordID || v.originalID, v]));

        const emojis = store.emojis.map(e => {
          const v = vaultedByEmoji.get(e.id);
          const dKey = `emoji:${e.id}:${e.name.toLowerCase()}`;
          return { ...e, isBackedUp: !!v, vaultID: v?.id || null, poorNameReason: store.dismissedRenames.has(dKey) ? null : e.poorNameReason };
        });
        const sounds = store.sounds.map(s => {
          const v = vaultedBySound.get(s.id);
          const dKey = `sound:${s.id}:${s.name.toLowerCase()}`;
          return { ...s, audioURL: s.audioURL || '/api/expressions/download?kind=sound&id=' + s.id, isBackedUp: !!v, vaultID: v?.id || null, poorNameReason: store.dismissedRenames.has(dKey) ? null : s.poorNameReason };
        });
        const vault = store.vault.map(v => ({
          ...v,
          mediaURL: v.mediaURL || (v.kind === 'sound' ? '/api/expressions/download?kind=sound&id=' + v.id : ''),
          isOnServer: v.kind === 'emoji' ? activeEmojiIDs.has(v.currentDiscordID || v.originalID) : activeSoundIDs.has(v.currentDiscordID || v.originalID)
        }));

        const staticUsed = emojis.filter(e => !e.animated && !e.managed).length;
        const animatedUsed = emojis.filter(e => e.animated && !e.managed).length;
        const emojiInsights = [];
        const unclearEmoji = emojis.filter(e => e.poorNameReason).length;
        const unusedEmoji = emojis.filter(e => !e.isProtected && e.uses30d === 0).length;
        const unbackedEmoji = emojis.filter(e => !e.isBackedUp).length;
        const popVaultEmoji = vault.filter(v => v.kind === 'emoji' && !v.isOnServer && v.totalUses >= 10).length;
        if (unclearEmoji) emojiInsights.push({ id: 'unclear_names', kind: 'unclear_names', title: `${unclearEmoji} emojis with unclear names`, detail: 'Auto-generated filenames or draft suffixes can be renamed cleanly.', count: unclearEmoji, actionLabel: 'Review renames', actionType: 'review_renames' });
        if (unusedEmoji) emojiInsights.push({ id: 'unused', kind: 'unused', title: `${unusedEmoji} unused in the last 30 days`, detail: 'Move unused emojis to your Vault to keep server slots free.', count: unusedEmoji, actionLabel: 'Find unused', actionType: 'filter_unused' });
        if (unbackedEmoji) emojiInsights.push({ id: 'unbacked', kind: 'unbacked', title: `${unbackedEmoji} not yet backed up`, detail: 'Back up active emojis to your Vault so they can be rotated safely.', count: unbackedEmoji, actionLabel: 'Backup all', actionType: 'sync_vault' });
        if (popVaultEmoji) emojiInsights.push({ id: 'restore_popular', kind: 'restore_popular', title: `${popVaultEmoji} popular archived emojis`, detail: 'Previously popular emojis in your Vault are ready to rotate back in.', count: popVaultEmoji, actionLabel: 'Open Vault', actionType: 'open_vault' });

        const soundInsights = [];
        const unclearSound = sounds.filter(s => s.poorNameReason).length;
        const unusedSound = sounds.filter(s => !s.isProtected && s.uses30d === 0).length;
        const unbackedSound = sounds.filter(s => !s.isBackedUp).length;
        if (unclearSound) soundInsights.push({ id: 'unclear_names', kind: 'unclear_names', title: `${unclearSound} sound with unclear name`, detail: 'Auto-generated clip names can be renamed cleanly.', count: unclearSound, actionLabel: 'Review renames', actionType: 'review_renames' });
        if (unusedSound) soundInsights.push({ id: 'unused', kind: 'unused', title: `${unusedSound} unused in the last 30 days`, detail: 'Archive unused soundboard clips to free slots.', count: unusedSound, actionLabel: 'Find unused', actionType: 'filter_unused' });
        if (unbackedSound) soundInsights.push({ id: 'unbacked', kind: 'unbacked', title: `${unbackedSound} not yet backed up`, detail: 'Back up active sounds to your Vault.', count: unbackedSound, actionLabel: 'Backup all', actionType: 'sync_vault' });

        return sendJSON(res, {
          servers: [
            { id: '123456789012345678', name: 'Preview server' },
            { id: '234567890123456789', name: 'Second server' }
          ],
          selectedGuildID: guildID,
          providers: [
            { id: 'emojigg', name: 'Emoji.gg', kind: 'emoji', categories: ['Gaming', 'Meme'] },
            { id: 'myinstants', name: 'Myinstants', kind: 'sound', categories: ['Applause', 'Voice'] }
          ].map(p => ({ ...p, capabilities: ['browse', 'search', 'preview', 'importing', 'popular', 'pagination', ...(p.kind === 'sound' ? ['duration'] : [])] })),
          community: { guildID, policy: { enabled: true, roles: [], dailyLimit: 3, publish: false },
            roles: [{ id: 'r1', name: 'Members' }],
            submissions: [{ id: 'preview-bell', kind: 'emoji', author: 'Alex', name: 'bell', status: 'pending', votes: 2 }] },
          emojiCapacity: { staticUsed, staticLimit: 50, animatedUsed, animatedLimit: 50 },
          soundboardCapacity: { used: sounds.length, limit: 24 },
          emojis,
          sounds,
          vault,
          collections: store.collections,
          emojiInsights,
          soundInsights,
          lastSyncedAt: store.lastSyncedAt,
          aiAvailable: true,
          aiProviderLabel: 'Apple Intelligence (On-Device)',
          isFailoverManagedNode: false,
          error: null
        });
      }
      case '/api/expressions/download': {
        if (query.get('kind') === 'sound') return previewWave(res, 2);
        res.writeHead(200, { 'Content-Type': 'application/octet-stream', 'Content-Disposition': 'attachment; filename="expression-preview.png"' });
        return res.end('preview-binary');
      }
      case '/api/media': {
        const game = query.get ? query.get('game') : query.game;
        const range = (query.get ? query.get('dateRange') : query.dateRange) || 'all';
        const days = { '7d': 7, '30d': 30, '90d': 90 }[range];
        const person = query.get('person');
        const inRange = fixtures.media.items.map(withClipPeople)
          .filter(item => !days || Date.now() - new Date(item.modifiedAt).getTime() < days * 86400000)
          .filter(item => !person || item.people.some(p => p.id === person));
        const items = inRange.filter(item => !game || item.gameName === game);
        const gameSummaries = [...new Set(inRange.map(i => i.gameName))].map(name => {
          const entries = inRange.filter(i => i.gameName === name);
          return { name, clipCount: entries.length, latestAt: entries.map(i => i.modifiedAt).sort().pop(), totalBytes: entries.reduce((t, i) => t + i.sizeBytes, 0) };
        }).sort((a, b) => b.latestAt.localeCompare(a.latestAt));
        return sendJSON(res, { ...fixtures.media, sources: fixtures.media.sources.map(s => ({ ...s, ownerID: sourceOwners[s.id] || null })), items, totalItems: items.length, gameSummaries, games: gameSummaries.map(g => g.name).sort(), selectedGame: game || null, selectedDateRange: range });
      }
      case '/api/media/game-search': {
        const term = (query.get('q') || '').toLowerCase().replace(/[^a-z0-9]/g, '');
        return sendJSON(res, term ? previewSteamGames.filter(g => g.name.toLowerCase().replace(/[^a-z0-9]/g, '').includes(term)) : []);
      }
      case '/api/media/exports': return sendJSON(res, fixtures.mediaExports);
      case '/api/media/export-status': return sendJSON(res, { installed: true, version: 'Apple AVFoundation' });
      default:
        // Everything the announcer work does not exercise (patchy, sweep,
        // media, aibots, …) gets a benign empty payload.
        return sendJSON(res, {});
    }
  }

  if (req.method === 'POST') {
    const body = await readBody(req);

    // The real app sends these actions to Discord after its admin/session,
    // CSRF, live-presence, and Primary-node checks. Preview only removes the
    // fixture member so the UI can be exercised without any external effect.
    if (pathname === '/api/voice/member/action') {
      if (!['disconnect', 'kick'].includes(body.action) || !body.guildID || !body.userID) {
        return sendJSON(res, { error: 'invalid_payload' }, 400);
      }
      const index = fixtures.overview.activeVoice.findIndex(member => member.guildId === body.guildID && member.userId === body.userID);
      if (index < 0) return sendJSON(res, { error: 'failed', message: 'That member is no longer in this voice channel.' }, 409);
      const [member] = fixtures.overview.activeVoice.splice(index, 1);
      console.log(`[voice] ${body.action} ${member.username}`);
      return sendJSON(res, { ok: true });
    }

    // Host actions: bot lifecycle, tests, updates. Mutate the fixtures so the
    // page's follow-up reads see the change.
    if (['/api/cache/clear', '/api/activity/clear', '/api/bot/permissions/force-rejoin'].includes(pathname)) {
      console.log(`[host] ${pathname}`, JSON.stringify(body));
      return sendJSON(res, { ok: true });
    }
    if (pathname === '/api/bot/start' || pathname === '/api/bot/restart') {
      fixtures.status.botStatus = 'connecting';
      setTimeout(() => { fixtures.status.botStatus = 'running'; }, 3000);
      console.log(`[bot] ${pathname}`);
      return sendJSON(res, { ok: true });
    }
    if (pathname === '/api/bot/stop') {
      fixtures.status.botStatus = 'stopped';
      console.log('[bot] stopped');
      return sendJSON(res, { ok: true });
    }
    if (pathname === '/api/updates/check') {
      fixtures.updates.isChecking = true;
      setTimeout(() => {
        Object.assign(fixtures.updates, { isChecking: false, lastCheckedAt: new Date().toISOString(), availableVersion: '1.28.0', availableBuild: '2026100309', releaseNotesURL: 'https://example.com/release-notes/1.28.0.html', readyToInstall: fixtures.updates.unattended });
      }, 2500);
      return sendJSON(res, { ok: true });
    }
    if (pathname === '/api/updates/settings') {
      if (body.automaticChecks !== undefined) fixtures.updates.automaticChecks = !!body.automaticChecks;
      if (body.unattended !== undefined) {
        if (body.unattended && !fixtures.updates.automaticChecks) return sendJSON(res, { error: 'failed', message: 'Turn on automatic checks first.' }, 409);
        fixtures.updates.unattended = !!body.unattended;
      }
      return sendJSON(res, { ok: true });
    }
    if (pathname === '/api/updates/install') {
      if (!fixtures.updates.readyToInstall) return sendJSON(res, { error: 'failed', message: 'No update is downloaded yet.' }, 409);
      console.log('[updates] install requested');
      return sendJSON(res, { ok: true });
    }
    if (['/api/announcer/test', '/api/announcer/reconnect', '/api/welcome-flow/test', '/api/welcome-flow/invites/refresh', '/api/sweep/draft/test-mvp'].includes(pathname)) {
      console.log(`[host action] ${pathname}`);
      if (pathname === '/api/announcer/reconnect') announcer.liveState = { ...fixtures.announcer.liveState };
      if (pathname === '/api/welcome-flow/invites/refresh') {
        welcomeFlow.invites = [{ code: 'hewetts', channelName: 'general', uses: 12 }, { code: 'aB3xYz', channelName: 'welcome', uses: 3 }];
      }
      if (pathname === '/api/sweep/draft/test-mvp') return sendJSON(res, { error: 'failed', message: 'No voice activity was found for this server in the rolling seven-day window.' }, 409);
      return sendJSON(res, { ok: true });
    }

    if (pathname === '/api/announcer/settings') {
      if (Object.entries(body.voiceLinks || {}).some(([id, name]) => announcer.customVoices?.[id] !== name)) {
        return sendJSON(res, { error: 'stale_voice', message: 'Another admin changed this voice. Reload Announcer to see the latest blend.' }, 409);
      }
      delete body.voiceLinks;
    }
    if (pathname === '/api/announcer/custom-voice') {
      const voices = announcer.customVoices ||= {};
      if (voices[body.voiceID] !== body.previousName) return sendJSON(res, { error: 'stale_voice' }, 409);
      if (body.action === 'update') {
        const { voiceID, replacementID } = body;
        if (!voices[voiceID] || !replacementID || voices[replacementID]) return sendJSON(res, { error: 'duplicate_blend' }, 409);
        if (announcer.preferredVoiceIdentifier === voiceID) announcer.preferredVoiceIdentifier = replacementID;
        voices[replacementID] = voices[voiceID];
        delete voices[voiceID];
      } else if (body.action === 'remove') delete voices[body.voiceID];
      else voices[body.voiceID] = body.name;
      return sendJSON(res, { ok: true, customVoices: voices });
    }
    if (pathname === '/api/announcer/voice-preview') return previewWave(res, 2);
    if (pathname === '/api/announcer/config/upsert') {
      const config = body.config;
      if (!config || !config.id) return sendJSON(res, { ok: false }, 400);
      const index = announcer.configs.findIndex((c) => c.id === config.id);
      if (index >= 0) announcer.configs[index] = config;
      else announcer.configs.push(config);
      console.log(`[upsert] ${config.id}`, JSON.stringify(config, null, 2));
      return sendJSON(res, { ok: true });
    }

    if (pathname === '/api/announcer/config/toggle') {
      const target = announcer.configs.find((c) => c.id === body.id);
      if (target) target.enabled = !!body.enabled;
      console.log(`[toggle] ${body.id} → ${body.enabled}`);
      return sendJSON(res, { ok: true });
    }

    if (pathname === '/api/announcer/config/delete') {
      announcer.configs = announcer.configs.filter((c) => c.id !== body.id);
      console.log(`[delete] ${body.id}`);
      return sendJSON(res, { ok: true });
    }

    if (pathname === '/api/announcer/disconnect') {
      if (!announcer.liveState.isConnected) {
        return sendJSON(res, { error: 'not_connected' }, 400);
      }
      announcer.liveState = {
        ...announcer.liveState,
        isConnected: false,
        connectionLabel: 'Disconnected',
        phaseLabel: 'Idle',
        listening: 'Not listening',
        queueDepth: 0,
        queueLabel: 'No queued announcements',
        manualHold: 'Automatic reconnect paused for 60 min'
      };
      console.log('[disconnect] announcer disconnected, manual hold armed');
      return sendJSON(res, { ok: true });
    }

    if (pathname.startsWith('/api/patchy/')) {
      const find = (id) => patchy.targets.find((t) => t.id === id);
      switch (pathname) {
        case '/api/patchy/state':
          Object.assign(patchy, body);
          break;
        case '/api/patchy/target/new': {
          const target = { ...JSON.parse(JSON.stringify(patchy.targets[0])), id: `preview-${Date.now()}`,
            source: 'Steam', steamAppID: '', lastStatus: 'Never checked', lastCheckedAt: null, lastRunAt: null };
          patchy.targets.push(target);
          console.log('[patchy new]', target.id);
          return sendJSON(res, target);
        }
        case '/api/patchy/target/upsert': {
          // Like the real server: unknown IDs are inserted.
          const index = patchy.targets.findIndex((t) => t.id === body.target?.id);
          if (index < 0) patchy.targets.push(body.target);
          else patchy.targets[index] = body.target;
          console.log('[patchy upsert]', JSON.stringify(body.target, null, 2));
          break;
        }
        case '/api/patchy/target/toggle':
          if (find(body.targetID)) find(body.targetID).isEnabled = !!body.enabled;
          break;
        case '/api/patchy/target/delete':
          patchy.targets = patchy.targets.filter((t) => t.id !== body.targetID);
          break;
        case '/api/patchy/target/test': {
          // Mirrors the app: the reply says whether the post went out.
          const target = find(body.targetID);
          if (!target || !target.channelId) {
            return sendJSON(res, { error: 'test_failed', message: 'Choose a channel for this source first.' }, 400);
          }
          target.lastCheckedAt = target.lastRunAt = new Date().toISOString();
          target.lastStatus = 'Delivered test notification';
          console.log(`[${pathname}]`, JSON.stringify(body));
          return sendJSON(res, { ok: true, message: 'Test post sent.' });
        }
        case '/api/patchy/target/pull':
        case '/api/patchy/check': {
          const now = new Date().toISOString();
          (body.targetID ? [find(body.targetID)] : patchy.targets).filter(Boolean).forEach((t) => {
            t.lastCheckedAt = now;
            if (pathname !== '/api/patchy/check') t.lastRunAt = now;
            t.lastStatus = 'Up to date';
          });
          patchy.lastCycleAt = now;
          break;
        }
      }
      console.log(`[${pathname}]`, JSON.stringify(body));
      return sendJSON(res, { ok: true });
    }

    if (pathname.startsWith('/api/sweep/')) {
      const find = (id) => sweep.policies.find((p) => p.id === id);
      const recount = () => {
        sweep.enabledPolicyCount = sweep.policies.filter((p) => p.isEnabled).length;
        sweep.totalPolicyCount = sweep.policies.length;
      };
      const projection = policy => {
        const keep = policy.strategies[0].keepCount;
        const matched = Math.min(Math.max(0,40-keep),policy.safety.maxMessagesPerRun);
        const group = (kind,reason,count,examples=[]) => ({kind,reason,count,examples,authors:[],botCount:0});
        return {id:'preview-'+Date.now(),policyID:policy.id,policyName:policy.name,startedAt:new Date().toISOString(),
          scanned:300,matched,executed:0,suppressed:2,dryRun:true,groups:[
            group('delete','Superseded by a newer matching post',matched,['ShipHook: ShipHook SwiftBot build #431']),
            group('keep','Newest matches',Math.min(40,keep)),group('skip','Has reactions',2),
            group('outside','Outside the selected source or pattern',258),
            group('deferred','Per-run limit reached',40-Math.min(40,keep)-matched)
          ].filter(g=>g.count>0)};
      };
      switch (pathname) {
        case '/api/sweep/pause':
          sweep.globalPaused = !!body.paused;
          sweep.state = sweep.globalPaused ? 'Paused' : 'Active';
          break;
        case '/api/sweep/policy/update': {
          sweep.suggestions = sweep.suggestions.filter(s => s.id !== body.suggestionID);
          const index = sweep.policies.findIndex((p) => p.id === body.id);
          if (index < 0) sweep.policies.push(body); else sweep.policies[index] = body;
          console.log('[sweep upsert]', JSON.stringify(body, null, 2));
          recount();
          break;
        }
        case '/api/sweep/policy/delete':
          sweep.policies = sweep.policies.filter((p) => p.id !== body.policyID);
          recount();
          break;
        case '/api/sweep/policy/toggle':
          if (find(body.policyID)) find(body.policyID).isEnabled = !!body.enabled;
          recount();
          break;
        case '/api/sweep/policy/run': {
          const policy = find(body.policyID);
          if (policy) {
            policy.lastRunAt = new Date().toISOString();
            const report = projection(policy);
            report.dryRun = policy.safety.dryRunOnly && !(body.liveOnce && body.simulationID);
            report.executed = report.dryRun ? 0 : report.matched;
            sweep.recentReports.unshift(report);
            return sendJSON(res,{report});
          }
          break;
        }
        case '/api/sweep/policy/preview':
          return sendJSON(res, {report: projection(find(body.policyID))});
        case '/api/sweep/draft/preview':
          return sendJSON(res, {report: projection(body)});
        case '/api/sweep/suggestions/scan':
          if (typeof body.automatic === "boolean") sweep.automaticAnalysis = body.automatic;
          sweep.lastSuggestionScanAt = new Date().toISOString();
          break;
        case '/api/sweep/suggestions/apply':
        case '/api/sweep/suggestions/dismiss':
          sweep.suggestions = sweep.suggestions.filter((x) => x.id !== body.suggestionID);
          break;
      }
      console.log(`[${pathname}]`, JSON.stringify(body).slice(0, 160));
      return sendJSON(res, { ok: true });
    }

    if (pathname === '/api/gametracker/credential') {
      // Like handleGameProviderCredential: write-only, and a key starting
      // "bad" is rejected the way finals.id's 401 is. The key is never logged.
      const provider = gametracker.catalog.providers.find((p) => p.id === body.provider);
      if (!provider || (body.team && !provider.supportsTeamCredential)) return sendJSON(res, { error: 'invalid_payload' }, 400);
      const token = body.remove ? '' : String(body.token || '').trim();
      if (/^bad/i.test(token)) return sendJSON(res, { error: 'rejected', message: provider.displayName + ' didn’t accept that key. Nothing was changed.' }, 400);
      if (/^old/i.test(token)) return sendJSON(res, { error: 'reauth_required', message: 'For security, sign out and back in to change API keys. You signed in more than 15 minutes ago.' }, 401);
      const hint = token.length >= 12 ? token.slice(-4) : null;
      const updatedAt = new Date().toISOString();
      if (body.team) Object.assign(provider, { hasTeamCredential: !!token, teamCredentialHint: hint, teamCredentialUpdatedAt: updatedAt });
      else Object.assign(provider, { hasCredential: !!token, credentialHint: hint, credentialUpdatedAt: updatedAt });
      provider.isConfigured = !!(provider.hasCredential || provider.hasTeamCredential);
      if (provider.clubGame && gametracker.clubSync) gametracker.clubSync.hasCredential = provider.hasCredential;
      return sendJSON(res, { ok: true });
    }
    if (pathname === '/api/gametracker/preview') {
      if (!rendererReady) return sendJSON(res, { message: 'Sample renderer is compiling. Try again shortly.' }, 503);
      return sendJSON(res, renderGamePostPreview(body));
    }
    if (pathname === '/api/gametracker/update') {
      // Same actions as AdminWebGameTrackerUpdate.
      const players = gametracker.players;
      if (body.action === 'upsertPlayer') {
        const input = body.player;
        const index = players.findIndex((p) => p.id === input.id);
        const channel = gametracker.channels.find((c) => c.id === input.destinationChannelID);
        const next = {
          ...(index >= 0 ? players[index] : { id: `p-${Date.now()}`, score: null, rankName: null, season: null, baselineRecordedAt: null, supportsRankedScore: true }),
          ...input,
          id: index >= 0 ? players[index].id : `p-${Date.now()}`,
          displayName: input.displayName || input.playerID,
          gameDisplayName: gametracker.catalog.games.find(g => g.id === input.game)?.displayName,
          providerDisplayName: gametracker.catalog.providers.find(p => p.id === input.provider)?.displayName,
          destinationChannelName: channel ? channel.name.split('#').pop() : input.destinationChannelID
        };
        if (index >= 0) players[index] = next; else players.push(next);
      } else if (body.action === 'deletePlayer') {
        gametracker.players = players.filter((p) => p.id !== body.playerID);
      } else if (body.action === 'setPlayerEnabled') {
        const player = players.find((p) => p.id === body.playerID);
        if (player) player.isEnabled = !!body.enabled;
      } else if (body.action === 'installRankEmojis') {
        const installedSet = gametracker._installedEmojiServers || (gametracker._installedEmojiServers = new Set(['123456789012345678']));
        if (body.emojiGuildID) installedSet.add(body.emojiGuildID);
        gametracker.rankEmojiStatus = 'Preview only: 6 rank badges ready. No Discord server was changed.';
      } else if (body.action === 'updateStyle') {
        if (body.styleGame && body.styleProvider) {
          const styles = gametracker.postStyles ||= {};
          const key = `${body.styleGame}/${body.styleProvider}`;
          if (body.resetStyle) delete styles[key];
          else styles[key] = body.style;
        } else gametracker.announcementStyle = { ...body.style };
      } else if (body.action === 'postClubRecap') {
        console.log('[gametracker] would post the weekly club recap');
        gametracker.clubRecap.lastPostedAt = new Date().toISOString();
      } else if (body.action === 'sendTest') {
        console.log('[gametracker] would post test announcements for', body.playerID);
      } else if (body.action === 'updateSettings') {
        ['dailyCheckEnabled', 'sessionTrackingEnabled', 'checkHour'].forEach((key) => { if (key in body) gametracker[key] = body[key]; });
        gametracker.enabled = gametracker.dailyCheckEnabled || gametracker.sessionTrackingEnabled;
        const club = gametracker.clubSync;
        if ('clubSyncEnabled' in body) club.enabled = !!body.clubSyncEnabled;
        if ('clubSyncChannelID' in body) club.destinationChannelID = body.clubSyncChannelID;
        if ('clubSyncIncludeLeaderboard' in body) club.includeLeaderboardMembers = !!body.clubSyncIncludeLeaderboard;
        const recap = gametracker.clubRecap;
        if ('clubRecapEnabled' in body) recap.enabled = !!body.clubRecapEnabled;
        if ('clubRecapChannelID' in body) recap.destinationChannelID = body.clubRecapChannelID;
        if ('clubRecapWeekday' in body) recap.weekday = Number(body.clubRecapWeekday);
      }
      gametracker.enabledPlayerCount = gametracker.players.filter((p) => p.isEnabled).length;
      gametracker.totalPlayerCount = gametracker.players.length;
      gametracker.linkedPlayerCount = gametracker.players.filter((p) => p.discordUserID).length;
      console.log('[gametracker]', JSON.stringify(body));
      return sendJSON(res, { ok: true });
    }

    if (pathname === '/api/welcome-flow') {
      if (body.settings) welcomeFlow.settings = body.settings;
      console.log('[welcome-flow]', JSON.stringify(body.settings));
      return sendJSON(res, { ok: true });
    }

    if (pathname.startsWith('/api/automations/')) {
      const all = () => Object.values(automationRules).flat();
      switch (pathname) {
        case '/api/automations/toggle': {
          const target = all().find((r) => r.id === body.id);
          if (target) target.enabled = !target.enabled;
          break;
        }
        case '/api/automations/delete':
          Object.keys(automationRules).forEach((k) => { automationRules[k] = automationRules[k].filter((r) => r.id !== body.id); });
          break;
        case '/api/automations/upsert': {
          const r = body.rule || body;
          const list = automationRules[r.category] || automationRules.automation;
          const index = list.findIndex((x) => x.id === r.id);
          if (index < 0) list.push(r); else list[index] = r;
          console.log('[automation upsert]', JSON.stringify(r, null, 2));
          break;
        }
        case '/api/automations/validate': {
          const r = body.rule || body;
          const trig = r?.trigger?.kind || '';
          const steps = Array.isArray(r?.steps) ? r.steps : [];
          if (!String(r?.name || '').trim()) return sendJSON(res, { error: 'validation_failed', message: 'Rule name cannot be empty' });
          if (!steps.length) return sendJSON(res, { error: 'validation_failed', message: 'Add at least one step' });
          for (const st of steps) {
            if (st.kind === 'sendMessage') {
              const target = st.sendTarget || 'replyToTrigger';
              if (target === 'replyToTrigger' && !['messageCreated', 'reactionAdded', 'slashCommand'].includes(trig)) {
                return sendJSON(res, { error: 'validation_failed', message: 'Reply can only be used with message, reaction, or slash command triggers' });
              }
              if (target === 'specificChannel' && !String(st.channelId || '').trim()) {
                return sendJSON(res, { error: 'validation_failed', message: 'Choose a destination channel' });
              }
              if (['schedule', 'scheduledEvent'].includes(trig) && target !== 'specificChannel') {
                return sendJSON(res, { error: 'validation_failed', message: 'Scheduled messages need a specific destination channel' });
              }
              const hasContent = Boolean(String(st.content || '').trim());
              const hasAI = Boolean(String(st.aiPrompt || '').trim());
              const hasEmbed = Boolean(st.embed && (String(st.embed.title || '').trim() || String(st.embed.description || '').trim()));
              if (!hasContent && !hasAI && !hasEmbed) {
                return sendJSON(res, { error: 'validation_failed', message: 'Send Message requires message text, an AI prompt, or an embed' });
              }
            }
            if (st.kind === 'modifyMessage' && !['messageCreated', 'reactionAdded'].includes(trig)) {
              return sendJSON(res, { error: 'validation_failed', message: 'Message actions require a message or reaction trigger' });
            }
            if (st.kind === 'aiTransform' && !String(st.aiPrompt || '').trim()) {
              return sendJSON(res, { error: 'validation_failed', message: 'AI Transform requires a prompt' });
            }
          }
          return sendJSON(res, { ok: true, issues: [] });
        }
        case '/api/automations/simulate': {
          // A rough stand-in: the real trace comes from AutomationService.
          const r = body.rule;
          const input = { username: body.input?.username || 'john_doe', channelId: body.input?.channelId || 'chan-123', messageContent: body.input?.messageContent || 'Hello world!', voiceDurationSeconds: body.input?.voiceDurationSeconds ?? 300 };
          const filterTraces = (r.filters || []).map(f => ({ filterId: f.id, kind: f.kind, matched: true, detail: 'Filter matched criteria' }));
          const stepTraces = (r.steps || []).map(st => ({ stepId: st.id, kind: st.kind, executed: st.kind !== 'log', detail: st.kind === 'delay' ? `Would wait ${st.delaySeconds || 0}s` : (st.kind === 'log' ? 'Nothing to log' : `Would ${st.kind}`) }));
          return sendJSON(res, { input, result: { triggerMatched: true, filtersMatched: true, filterTraces, stepTraces } });
        }
        case '/api/automations/draft':
          return sendJSON(res, { error: 'Drafting needs Apple Intelligence on the bot.' });
      }
      return sendJSON(res, { ok: true });
    }

    if (pathname === '/api/media/game-match' && body.fromGame) {
      const name = String(body.gameName || '').replace(/[®™©]/g, '').split(/\s+/).filter(Boolean).join(' ');
      for (const item of fixtures.media.items.map(withGameFix)) {
        if (gameFixes.clip[item.id]) { if (gameFixes.clip[item.id] === body.fromGame) gameFixes.clip[item.id] = name; continue; }
        if (item.gameName === body.fromGame) gameFixes.detected[item.detectedGameName.toLowerCase()] = name;
      }
      console.log(`[media] fix match ${body.fromGame} → ${name}`);
      return sendJSON(res, { ok: true });
    }
    if (pathname === '/api/media/game-match') {
      const item = fixtures.media.items.find(i => i.id === body.itemID);
      if (!item) return sendJSON(res, { error: 'invalid_payload' }, 400);
      const name = String(body.gameName || '').trim();
      if (body.applyToDetected) {
        if (name && name.toLowerCase() !== item.gameName.toLowerCase()) gameFixes.detected[item.gameName.toLowerCase()] = name;
        else delete gameFixes.detected[item.gameName.toLowerCase()];
        delete gameFixes.clip[item.id];
      } else if (name) {
        gameFixes.clip[item.id] = name;
      } else {
        delete gameFixes.clip[item.id];
      }
      console.log(`[media] fix match ${item.id} → ${name || '(detected)'}${body.applyToDetected ? ' for all' : ''}`);
      return sendJSON(res, { ok: true });
    }
    if (pathname === '/api/media/source-owner') {
      if (body.userID) sourceOwners[body.sourceID] = body.userID; else delete sourceOwners[body.sourceID];
      return sendJSON(res, { ok: true });
    }
    if (pathname === '/api/access/members') {
      fixtures.access.memberAccessEnabled = !!body.enabled;
      return sendJSON(res, { ok: true });
    }
    if (pathname === '/api/access/update') {
      // Same guards as AdminWebAccessUpdate.validate.
      const ids = [...new Set((body.allowedUserIDs || []).map(id => String(id).trim()).filter(Boolean))];
      if (!ids.every(id => /^\d{15,22}$/.test(id))) return sendJSON(res, { error: 'invalid_id' }, 400);
      if (body.restrictToListedUsers && !ids.length) return sendJSON(res, { error: 'empty_list' }, 400);
      if (body.restrictToListedUsers && !String(fixtures.me.id).startsWith('local:') && !ids.includes(fixtures.me.id)) return sendJSON(res, { error: 'self_lockout' }, 400);
      fixtures.access.restrictToListedUsers = !!body.restrictToListedUsers;
      fixtures.access.allowedUserIDs = ids;
      return sendJSON(res, { ok: true });
    }

    if (pathname === '/api/rewind/recaps/update') {
      Object.assign(recapState, { channelID: body.channelID || '', monthly: !!body.monthly, yearly: !!body.yearly, personalDMs: !!body.personalDMs });
      return sendJSON(res, { ok: true });
    }
    if (pathname === '/api/rewind/recaps/dm') {
      if (dmProgress && !dmProgress.finishedAt) return sendJSON(res, { error: 'already_sending' }, 400);
      const total = /^\d{4}$/.test(body.period) ? 61 : 28;
      dmProgress = { guildID: body.guildID, periodKey: body.period, total, processed: 0, sent: 0, failed: 0, startedAt: new Date().toISOString(), finishedAt: null };
      const tick = setInterval(() => {
        const step = Math.min(4, total - dmProgress.processed);
        dmProgress.processed += step;
        const closed = dmProgress.processed % 12 < step ? 1 : 0;
        dmProgress.failed += closed;
        dmProgress.sent += step - closed;
        if (dmProgress.processed >= total) { dmProgress.finishedAt = new Date().toISOString(); clearInterval(tick); }
      }, 1000);
      return sendJSON(res, { ok: true });
    }
    if (pathname === '/api/rewind/recaps/post') {
      return recapState.channelID ? sendJSON(res, { ok: true }) : sendJSON(res, { error: 'no_channel' }, 400);
    }

    if (pathname === '/api/commands/toggle') {
      const item = fixtures.commands.items.find(i => i.name === body.name);
      if (!item) return sendJSON(res, { error: 'unknown_command' }, 404);
      item.enabled = !!body.enabled;
      return sendJSON(res, { ok: true });
    }

    if (pathname === '/api/operators') {
      if (body.node) { if (body.userID) operatorState.byNode[body.node] = body.userID; else delete operatorState.byNode[body.node]; }
      else if (body.alert) operatorState.alerts[body.alert] = !!body.enabled;
      return sendJSON(res, { ok: true });
    }
    if (pathname === '/api/operators/test') {
      return operatorState.byNode[config.swiftMesh.nodeName] ? sendJSON(res, { ok: true }) : sendJSON(res, { error: 'no_operator' }, 409);
    }
    if (pathname === '/api/swiftmesh/pair') {
      // The app's most common refusal; set PAIR_OK=1 to get a link instead.
      if (process.env.PAIR_OK) return sendJSON(res, { joinURL: 'swiftmesh://join?b=preview' });
      return sendJSON(res, { error: 'reauth_required', message: 'For security, sign out and back in to pair a Mac. You signed in more than 15 minutes ago.' }, 401);
    }
    if (pathname === '/api/expressions/analyze-names') {
      const store = globalThis.__previewExpressions;
      const kind = body.kind === 'sound' ? 'sound' : 'emoji';
      const suggestions = [];
      if (kind === 'emoji') {
        for (const e of (store?.emojis || [])) {
          const dKey = `emoji:${e.id}:${e.name.toLowerCase()}`;
          if (!e.poorNameReason || store.dismissedRenames.has(dKey)) continue;
          const picks = e.name.includes('2026') ? ['bronze_shield', 'rank_bronze', 'side_eye'] : ['silver_spin', 'celebration_dance', 'sparkle_gif'];
          suggestions.push({ targetID: e.id, kind: 'emoji', currentName: e.name, suggestedNames: picks, reason: e.poorNameReason, source: 'apple_intelligence', contentHash: '' });
        }
      } else {
        for (const s of (store?.sounds || [])) {
          const dKey = `sound:${s.id}:${s.name.toLowerCase()}`;
          if (!s.poorNameReason || store.dismissedRenames.has(dKey)) continue;
          suggestions.push({ targetID: s.id, kind: 'sound', currentName: s.name, suggestedNames: ['Cricket Chirp', 'Awkward Silence', 'Night Crickets'], reason: s.poorNameReason, source: 'apple_intelligence', contentHash: '' });
        }
      }
      return sendJSON(res, { suggestions, aiAvailable: true, aiProviderLabel: 'Apple Intelligence (On-Device)' });
    }
    if (pathname === '/api/expressions/action') {
      const store = globalThis.__previewExpressions;
      if (!store) return sendJSON(res, { error: 'Not loaded.' }, 400);
      const findLive = (kind, id) => (kind === 'sound' ? store.sounds : store.emojis).find(x => x.id === id);
      if (body.action === 'renameEmoji') {
        const item = store.emojis.find(e => e.id === body.id);
        if (!item) return sendJSON(res, { error: 'Emoji not found.' }, 404);
        item.name = String(body.name || item.name).trim();
        item.poorNameReason = null;
      } else if (body.action === 'deleteEmoji') {
        store.emojis = store.emojis.filter(e => e.id !== body.id);
        const v = store.vault.find(x => x.kind === 'emoji' && (x.currentDiscordID === body.id || x.originalID === body.id));
        if (v) v.currentDiscordID = null;
      } else if (body.action === 'updateSound') {
        const item = store.sounds.find(s => s.id === body.id);
        if (!item) return sendJSON(res, { error: 'Sound not found.' }, 404);
        if (body.name) { item.name = String(body.name).trim(); item.poorNameReason = null; }
        if (typeof body.volume === 'number') item.volume = Math.min(1, Math.max(0, body.volume));
      } else if (body.action === 'deleteSound') {
        store.sounds = store.sounds.filter(s => s.id !== body.id);
        const v = store.vault.find(x => x.kind === 'sound' && (x.currentDiscordID === body.id || x.originalID === body.id));
        if (v) v.currentDiscordID = null;
      } else if (body.action === 'backupEmoji' || body.action === 'archiveEmoji') {
        const item = store.emojis.find(e => e.id === body.id);
        if (!item) return sendJSON(res, { error: 'Emoji not found.' }, 404);
        let existing = store.vault.find(v => v.kind === 'emoji' && (v.currentDiscordID === item.id || v.originalID === item.id));
        if (!existing) {
          existing = {
            id: `v-${Date.now()}`, kind: 'emoji', guildID: body.guildID, originalID: item.id, currentDiscordID: item.id,
            name: item.name, previousNames: [], animated: item.animated, volume: null, emojiID: null, emojiName: null,
            mediaURL: item.imageURL, byteCount: 24576, contentHash: `h-${item.id}`, isFavourite: item.isFavourite, isProtected: item.isProtected,
            collectionIDs: item.collectionIDs || [], totalUses: item.totalUses, uses30d: item.uses30d, lastUsedAt: item.lastUsedAt, isDuplicate: false, archivedAt: new Date().toISOString()
          };
          store.vault.unshift(existing);
        }
        if (body.action === 'archiveEmoji') {
          store.emojis = store.emojis.filter(e => e.id !== item.id);
          existing.currentDiscordID = null;
        }
      } else if (body.action === 'backupSound' || body.action === 'archiveSound') {
        const item = store.sounds.find(s => s.id === body.id);
        if (!item) return sendJSON(res, { error: 'Sound not found.' }, 404);
        let existing = store.vault.find(v => v.kind === 'sound' && (v.currentDiscordID === item.id || v.originalID === item.id));
        if (!existing) {
          existing = {
            id: `v-${Date.now()}`, kind: 'sound', guildID: body.guildID, originalID: item.id, currentDiscordID: item.id,
            name: item.name, previousNames: [], animated: false, volume: item.volume, emojiID: item.emojiID, emojiName: item.emojiName,
            mediaURL: item.audioURL || '', byteCount: 48128, contentHash: `h-${item.id}`, durationSeconds: item.durationSeconds, waveformPeaks: item.waveformPeaks,
            isFavourite: item.isFavourite, isProtected: item.isProtected, collectionIDs: item.collectionIDs || [], totalUses: item.totalUses, uses30d: item.uses30d, lastUsedAt: item.lastUsedAt, isDuplicate: false, archivedAt: new Date().toISOString()
          };
          store.vault.unshift(existing);
        }
        if (body.action === 'archiveSound') {
          store.sounds = store.sounds.filter(s => s.id !== item.id);
          existing.currentDiscordID = null;
        }
      } else if (body.action === 'restoreVaultItem') {
        const item = store.vault.find(v => v.id === body.id);
        if (!item) return sendJSON(res, { error: 'Vault item not found.' }, 404);
        const newID = String(Date.now());
        item.currentDiscordID = newID;
        if (item.kind === 'emoji') {
          store.emojis.unshift({
            id: newID, name: item.name, animated: item.animated, available: true, managed: false,
            creatorName: 'SwiftBot', imageURL: item.mediaURL, totalUses: item.totalUses || 0, uses30d: item.uses30d || 0, uses60d: 0, uses90d: 0,
            messageUses: item.totalUses || 0, reactionUses: 0, lastUsedAt: item.lastUsedAt, isFavourite: item.isFavourite, isProtected: item.isProtected, collectionIDs: item.collectionIDs || [], poorNameReason: null
          });
        } else {
          store.sounds.unshift({
            id: newID, name: item.name, volume: item.volume ?? 1, emojiID: item.emojiID, emojiName: item.emojiName,
            available: true, creatorName: 'SwiftBot', audioURL: item.mediaURL || '', totalUses: item.totalUses || 0, uses30d: item.uses30d || 0, uses60d: 0, uses90d: 0,
            lastUsedAt: item.lastUsedAt, durationSeconds: item.durationSeconds, waveformPeaks: item.waveformPeaks, isFavourite: item.isFavourite, isProtected: item.isProtected, collectionIDs: item.collectionIDs || [], poorNameReason: null
          });
        }
      } else if (body.action === 'swapExpressions') {
        const kind = body.kind === 'sound' ? 'sound' : 'emoji';
        const outgoing = findLive(kind, body.outgoingID);
        const incoming = store.vault.find(v => v.id === body.targetVaultID && v.kind === kind);
        if (!outgoing || !incoming) return sendJSON(res, { error: 'Select both an active expression and a Vault expression.' }, 400);
        if (kind === 'emoji' && outgoing.animated !== incoming.animated) return sendJSON(res, { error: 'Static and animated emojis use separate Discord slot pools.' }, 409);
        let outVault = store.vault.find(v => v.kind === kind && (v.currentDiscordID === outgoing.id || v.originalID === outgoing.id));
        if (!outVault) {
          outVault = {
            id: `v-${Date.now()}-out`, kind, guildID: body.guildID, originalID: outgoing.id, currentDiscordID: null,
            name: outgoing.name, previousNames: [], animated: !!outgoing.animated, volume: outgoing.volume ?? null, emojiID: outgoing.emojiID ?? null, emojiName: outgoing.emojiName ?? null,
            mediaURL: outgoing.imageURL || outgoing.audioURL || '', byteCount: 24576, contentHash: `h-${outgoing.id}`, durationSeconds: outgoing.durationSeconds ?? null, waveformPeaks: outgoing.waveformPeaks ?? null,
            isFavourite: !!outgoing.isFavourite, isProtected: !!outgoing.isProtected, collectionIDs: outgoing.collectionIDs || [], totalUses: outgoing.totalUses || 0, uses30d: outgoing.uses30d || 0, lastUsedAt: outgoing.lastUsedAt, isDuplicate: false, archivedAt: new Date().toISOString()
          };
          store.vault.unshift(outVault);
        } else {
          outVault.currentDiscordID = null;
        }
        const newID = String(Date.now() + 1);
        incoming.currentDiscordID = newID;
        if (kind === 'emoji') {
          store.emojis = store.emojis.filter(e => e.id !== outgoing.id);
          store.emojis.unshift({
            id: newID, name: incoming.name, animated: incoming.animated, available: true, managed: false,
            creatorName: 'SwiftBot', imageURL: incoming.mediaURL, totalUses: incoming.totalUses || 0, uses30d: incoming.uses30d || 0, uses60d: 0, uses90d: 0,
            messageUses: incoming.totalUses || 0, reactionUses: 0, lastUsedAt: incoming.lastUsedAt, isFavourite: incoming.isFavourite, isProtected: incoming.isProtected, collectionIDs: incoming.collectionIDs || [], poorNameReason: null
          });
        } else {
          store.sounds = store.sounds.filter(s => s.id !== outgoing.id);
          store.sounds.unshift({
            id: newID, name: incoming.name, volume: incoming.volume ?? 1, emojiID: incoming.emojiID, emojiName: incoming.emojiName,
            available: true, creatorName: 'SwiftBot', audioURL: incoming.mediaURL || '', totalUses: incoming.totalUses || 0, uses30d: incoming.uses30d || 0, uses60d: 0, uses90d: 0,
            lastUsedAt: incoming.lastUsedAt, durationSeconds: incoming.durationSeconds, waveformPeaks: incoming.waveformPeaks, isFavourite: incoming.isFavourite, isProtected: incoming.isProtected, collectionIDs: incoming.collectionIDs || [], poorNameReason: null
          });
        }
      } else if (body.action === 'deleteVaultItem') {
        store.vault = store.vault.filter(v => v.id !== body.id);
      } else if (body.action === 'renameVaultItem') {
        const v = store.vault.find(x => x.id === body.id);
        if (v && body.name) v.name = String(body.name).trim();
      } else if (body.action === 'toggleFavourite') {
        const v = store.vault.find(x => x.id === body.id || x.currentDiscordID === body.id || x.originalID === body.id);
        if (v) v.isFavourite = !!body.boolValue;
        const live = findLive(body.kind, body.id);
        if (live) live.isFavourite = !!body.boolValue;
      } else if (body.action === 'toggleProtected') {
        const v = store.vault.find(x => x.id === body.id || x.currentDiscordID === body.id || x.originalID === body.id);
        if (v) v.isProtected = !!body.boolValue;
        const live = findLive(body.kind, body.id);
        if (live) live.isProtected = !!body.boolValue;
      } else if (body.action === 'createCollection') {
        const name = String(body.name || '').trim();
        if (!name) return sendJSON(res, { error: 'Enter a collection name.' }, 400);
        store.collections.push({ id: `col-${Date.now()}`, name, kind: body.kind || null, createdAt: new Date().toISOString() });
      } else if (body.action === 'deleteCollection') {
        store.collections = store.collections.filter(c => c.id !== body.id);
        [...store.emojis, ...store.sounds, ...store.vault].forEach(item => {
          item.collectionIDs = (item.collectionIDs || []).filter(cid => cid !== body.id);
        });
      } else if (body.action === 'setItemCollections') {
        const ids = Array.isArray(body.collectionIDs) ? body.collectionIDs : [];
        const v = store.vault.find(x => x.id === body.id || x.currentDiscordID === body.id || x.originalID === body.id);
        if (v) v.collectionIDs = ids;
        const live = findLive(body.kind, body.id);
        if (live) live.collectionIDs = ids;
      } else if (body.action === 'dismissNameSuggestion') {
        store.dismissedRenames.add(body.id);
      } else if (body.action === 'importSoundToVault') {
        const name = String(body.name || '').trim();
        if (name.length < 2) return sendJSON(res, { error: 'Sound name must be 2–32 characters.' }, 400);
        store.vault.unshift({
          id: `v-import-${Date.now()}`, kind: 'sound', guildID: body.guildID, originalID: `import-${Date.now()}`, currentDiscordID: null,
          name, previousNames: [], animated: false, volume: Number(body.volume ?? 1), emojiID: null, emojiName: body.emojiName || '🔊',
          mediaURL: '', byteCount: Math.round((body.audioBase64 || '').length * 0.75) || 32768, contentHash: `h-imp-${Date.now()}`,
          durationSeconds: 1.8, waveformPeaks: [0.2, 0.5, 0.8, 1, 0.75, 0.6, 0.85, 0.9, 0.55, 0.4, 0.3, 0.2, 0.15, 0.1, 0.1, 0.1, 0.1, 0.08],
          isFavourite: false, isProtected: false, collectionIDs: [], totalUses: 0, uses30d: 0, lastUsedAt: null, isDuplicate: false, archivedAt: new Date().toISOString()
        });
      } else if (body.action === 'bulkAction') {
        const ids = Array.isArray(body.itemIDs) ? body.itemIDs : [];
        const kind = body.kind === 'sound' ? 'sound' : 'emoji';
        if (body.id === 'archive') {
          for (const id of ids) {
            const item = findLive(kind, id);
            if (!item) continue;
            let v = store.vault.find(x => x.kind === kind && (x.currentDiscordID === id || x.originalID === id));
            if (!v) {
              store.vault.unshift({ id: `v-b-${id}`, kind, guildID: body.guildID, originalID: id, currentDiscordID: null, name: item.name, previousNames: [], animated: !!item.animated, volume: item.volume ?? null, emojiID: item.emojiID ?? null, emojiName: item.emojiName ?? null, mediaURL: item.imageURL || item.audioURL || '', byteCount: 24576, contentHash: `h-${id}`, isFavourite: !!item.isFavourite, isProtected: !!item.isProtected, collectionIDs: item.collectionIDs || [], totalUses: item.totalUses || 0, uses30d: item.uses30d || 0, lastUsedAt: item.lastUsedAt, isDuplicate: false, archivedAt: new Date().toISOString() });
            } else { v.currentDiscordID = null; }
            if (kind === 'emoji') store.emojis = store.emojis.filter(e => e.id !== id);
            else store.sounds = store.sounds.filter(s => s.id !== id);
          }
        } else if (body.id === 'backup') {
          for (const id of ids) {
            const item = findLive(kind, id);
            if (!item || store.vault.some(x => x.kind === kind && (x.currentDiscordID === id || x.originalID === id))) continue;
            store.vault.unshift({ id: `v-b-${id}`, kind, guildID: body.guildID, originalID: id, currentDiscordID: id, name: item.name, previousNames: [], animated: !!item.animated, volume: item.volume ?? null, emojiID: item.emojiID ?? null, emojiName: item.emojiName ?? null, mediaURL: item.imageURL || item.audioURL || '', byteCount: 24576, contentHash: `h-${id}`, isFavourite: !!item.isFavourite, isProtected: !!item.isProtected, collectionIDs: item.collectionIDs || [], totalUses: item.totalUses || 0, uses30d: item.uses30d || 0, lastUsedAt: item.lastUsedAt, isDuplicate: false, archivedAt: new Date().toISOString() });
          }
        } else if (body.id === 'addToCollection') {
          const cols = Array.isArray(body.collectionIDs) ? body.collectionIDs : [];
          for (const id of ids) {
            const live = findLive(kind, id);
            if (live) live.collectionIDs = [...new Set([...(live.collectionIDs || []), ...cols])];
            const v = store.vault.find(x => x.id === id || x.currentDiscordID === id || x.originalID === id);
            if (v) v.collectionIDs = [...new Set([...(v.collectionIDs || []), ...cols])];
          }
        } else if (body.id === 'deleteVault') {
          store.vault = store.vault.filter(v => !ids.includes(v.id));
        }
      } else if (body.action === 'syncVault') {
        for (const item of store.emojis) {
          if (!item.managed && !store.vault.some(v => v.kind === 'emoji' && (v.currentDiscordID === item.id || v.originalID === item.id))) {
            store.vault.unshift({
              id: `v-e-${item.id}`, kind: 'emoji', guildID: body.guildID, originalID: item.id, currentDiscordID: item.id,
              name: item.name, previousNames: [], animated: item.animated, volume: null, emojiID: null, emojiName: null,
              mediaURL: item.imageURL, byteCount: 24576, contentHash: `h-${item.id}`, isFavourite: item.isFavourite, isProtected: item.isProtected,
              collectionIDs: item.collectionIDs || [], totalUses: item.totalUses, uses30d: item.uses30d, lastUsedAt: item.lastUsedAt, isDuplicate: false, archivedAt: new Date().toISOString()
            });
          }
        }
        for (const item of store.sounds) {
          if (!store.vault.some(v => v.kind === 'sound' && (v.currentDiscordID === item.id || v.originalID === item.id))) {
            store.vault.unshift({
              id: `v-s-${item.id}`, kind: 'sound', guildID: body.guildID, originalID: item.id, currentDiscordID: item.id,
              name: item.name, previousNames: [], animated: false, volume: item.volume, emojiID: item.emojiID, emojiName: item.emojiName,
              mediaURL: item.audioURL || '', byteCount: 48128, contentHash: `h-${item.id}`, durationSeconds: item.durationSeconds, waveformPeaks: item.waveformPeaks,
              isFavourite: item.isFavourite, isProtected: item.isProtected, collectionIDs: item.collectionIDs || [], totalUses: item.totalUses, uses30d: item.uses30d, lastUsedAt: item.lastUsedAt, isDuplicate: false, archivedAt: new Date().toISOString()
            });
          }
        }
        store.lastSyncedAt = new Date().toISOString();
      } else {
        return sendJSON(res, { error: 'Unknown action.' }, 400);
      }
      return sendJSON(res, { ok: true });
    }
    if (pathname === '/api/swiftmesh/action') {
      const mesh = swiftMeshFixture();
      switch (body.action) {
        case 'handoverTest':
          if (!mesh.handover.canRun) return sendJSON(res, { error: 'A handover test is already scheduled or running.' }, 409);
          meshState.handoverScheduledAt = new Date(Date.now() + 90000).toISOString();
          break;
        case 'cancelHandoverTest':
          meshState.handoverScheduledAt = null;
          break;
        case 'promote':
          if (mesh.configuredMode !== 'Standby') return sendJSON(res, { error: 'Only a Fail Over node can be promoted.' }, 409);
          config.swiftMesh.mode = 'Leader';
          break;
        case 'forget':
          meshState.forgotten.add(body.node);
          break;
        case 'setIcon':
          if (body.icon) meshState.icons[body.node] = body.icon; else delete meshState.icons[body.node];
          console.log(`[swiftmesh] icon ${body.node} → ${body.icon || 'auto'}`);
          break;
        case 'setRuruUnreachablePolicy':
          if (mesh.configuredMode !== 'Leader')
            return sendJSON(res, { error: 'Only the configured Primary can change the Ruru unreachable policy.' }, 409);
          if (!['pauseOnLeaseExpiry', 'stayPrimary'].includes(body.ruruUnreachablePolicy))
            return sendJSON(res, { error: 'Unknown Ruru unreachable policy.' }, 400);
          meshState.ruruUnreachablePolicy = body.ruruUnreachablePolicy;
          break;
        case 'ruruPair':
          // Same shape check as RuruPairingInvite: `host code`.
          if (!/^\S+\.\S+\s+[2-9A-HJKMNP-TV-Z]{4}[-\s]?[2-9A-HJKMNP-TV-Z]{4}$/i.test(String(body.pairingCode || '').trim()))
            return sendJSON(res, { error: 'Paste the whole line Ruru shows under Pair a Server, such as ruru.example.com 7KQ4-M2XP.' }, 409);
          meshState.ruruPairing = { state: 'waiting', at: Date.now() };
          break;
        case 'ruruPairCancel':
          meshState.ruruPairing = null;
          break;
        default:
          return sendJSON(res, { error: 'Unknown action.' }, 400);
      }
      return sendJSON(res, { ok: true });
    }
    if (pathname === '/api/aibots/try') {
      const message = String(body.message || '').trim();
      if (!message) return sendJSON(res, { error: 'invalid_payload' }, 400);
      // Activity questions answer from "records", like the app's facts block.
      if (fixtures.aibots.activityAnswersEnabled && /usually|busiest|how much|how often|when/i.test(message)) {
        await new Promise(r => setTimeout(r, 900));
        const reply = /busiest/i.test(message) ? 'Evenings, mostly. Things usually kick off around 8:30 PM, and Fridays and Saturdays are the busiest.'
          : /\b(i|me|my)\b/i.test(message) ? 'You’ve been in voice on 11 of the last 30 days, about 23 hours in total. Usually from around 9 PM.'
          : `${(message.match(/is (\w+)/i) || [, 'They'])[1]}’s usually on around 8 PM, mostly on Fridays and Saturdays. Last seen in General last night.`;
        return sendJSON(res, { reply });
      }
      return sendJSON(res, { reply: 'You can use /help in your server to see the enabled commands.' });
    }
    if (pathname === '/api/aibots/memory/clear') {
      const memory = fixtures.aibots.memory;
      memory.conversations = body.scopeID ? memory.conversations.filter(c => c.scopeID !== body.scopeID) : [];
      memory.totalMessages = memory.conversations.reduce((t, c) => t + c.messageCount, 0);
      return sendJSON(res, { ok: true });
    }
    if (pathname === '/api/integrations/highlighter') {
      if (body.action === 'save') {
        const h = config.highlighter;
        h.paired = !!body.replyKey || (h.paired && h.guildID === body.settings.guildID && h.channelID === body.settings.channelID &&
          h.connection.replyServer === body.connection.replyServer);
        Object.assign(h, body.settings, { connection: body.connection });
      }
      return sendJSON(res, { ok: true, message: 'Highlighter preview completed.' });
    }
    if (pathname === '/api/bot/status/preview') {
      return sendJSON(res, {lines:['A sample status for this preview']});
    }
    if (pathname === '/api/config') {
      if (body.botProfile) config.botProfile = body.botProfile;
      if (body.discordStatus) config.discordStatus = body.discordStatus;
      // The Commands page reads these from the command catalog.
      const cmds = fixtures.commands;
      if ('commandsEnabled' in body) cmds.commandsEnabled = !!body.commandsEnabled;
      if ('slashCommandsEnabled' in body) cmds.slashCommandsEnabled = !!body.slashCommandsEnabled;
      if ('musicLinkWatchEnabled' in body) cmds.musicLinkWatch.isEnabled = !!body.musicLinkWatchEnabled;
      if (Array.isArray(body.musicLinkWatchChannelIDs)) cmds.musicLinkWatch.channelIDs = body.musicLinkWatchChannelIDs;
      // Apply the flat patch keys the Settings page sends to the nested config.
      const map = {
        autoStart: ['general', 'autoStart'],
        commandsEnabled: ['commands', 'enabled'],
        slashCommandsEnabled: ['commands', 'slashEnabled'],
        highlighterSyncReplies: ['highlighter', 'syncReplies'],
        userTimezones: ['userTimezones', 'mappings'],
        allowDMs: ['appleIntelligence', 'allowDMs'],
        useAIInGuildChannels: ['appleIntelligence', 'useAIInGuildChannels'],
        localAIDMReplyEnabled: ['appleIntelligence', 'localAIDMReplyEnabled'],
        clusterMode: ['swiftMesh', 'mode'],
        clusterNodeName: ['swiftMesh', 'nodeName'],
        clusterLeaderAddress: ['swiftMesh', 'leaderAddress'],
        clusterLeaderPort: ['swiftMesh', 'leaderPort'],
        clusterListenPort: ['swiftMesh', 'listenPort'],
        clusterWorkerOffloadEnabled: ['swiftMesh', 'workerOffloadEnabled'],
        clusterOffloadAIReplies: ['swiftMesh', 'offloadAIReplies'],
        clusterOffloadWikiLookups: ['swiftMesh', 'offloadWikiLookups'],
        clusterAutoReclaimAfterHours: ['swiftMesh', 'autoReclaimAfterHours']
      };
      if ('aiActivityAnswersEnabled' in body) fixtures.aibots.activityAnswersEnabled = !!body.aiActivityAnswersEnabled;
      Object.entries(body).forEach(([key, value]) => {
        if (map[key]) config[map[key][0]][map[key][1]] = value;
      });
      // Keep /api/aibots in step, as the app's snapshot would be.
      const ai = fixtures.aibots;
      ai.allowDMs = config.appleIntelligence.allowDMs;
      ai.dmRepliesEnabled = config.appleIntelligence.localAIDMReplyEnabled;
      ai.guildMentionRepliesEnabled = config.appleIntelligence.useAIInGuildChannels;
      console.log('[config]', JSON.stringify(body));
      return sendJSON(res, { ok: true });
    }

    if (pathname.startsWith('/api/wikibridge/')) {
      const find = (id) => wikibridge.sources.find((s) => s.id === id);
      switch (pathname) {
        case '/api/wikibridge/state':
          if (Array.isArray(body.inlineChannelIDs)) wikibridge.inlineChannelIDs = body.inlineChannelIDs;
          if (typeof body.enabled === 'boolean') wikibridge.enabled = body.enabled;
          if (typeof body.answersQuestions === 'boolean') wikibridge.answersQuestions = body.answersQuestions;
          break;
        case '/api/wikibridge/source/detect': {
          // Shaped like the Swift route; "example" exercises the not-a-wiki path.
          let host = '';
          try { host = new URL(String(body.baseURL || '')).host.replace(/^www\./, ''); } catch {}
          if (!host || host.includes('example')) return sendJSON(res, { error: 'not_mediawiki' }, 404);
          const word = host.split('.')[0];
          return sendJSON(res, { siteName: `${word.charAt(0).toUpperCase()}${word.slice(1)} Wiki`, apiPath: host.includes('thefinals') ? '/w/api.php' : '/api.php' });
        }
        case '/api/wikibridge/source/upsert': {
          const index = wikibridge.sources.findIndex((s) => s.id === body.source?.id);
          if (index < 0) wikibridge.sources.push(body.source);
          else wikibridge.sources[index] = body.source;
          console.log('[wiki upsert]', JSON.stringify(body.source, null, 2));
          break;
        }
        case '/api/wikibridge/source/toggle':
          if (find(body.targetID)) find(body.targetID).enabled = !!body.enabled;
          break;
        case '/api/wikibridge/source/primary':
          wikibridge.sources.forEach((s) => { s.isPrimary = s.id === body.sourceID; });
          break;
        case '/api/wikibridge/source/preview': {
          // Shaped like AppModel.previewAdminWebWikiSource; "nothing" exercises the no-result path.
          const query = String(body.query || '').trim();
          if (!query || /^nothing$/i.test(query)) return sendJSON(res, { error: 'no_result' }, 404);
          const stats = body.source?.formatting?.includeStatBlocks !== false;
          const compact = !!body.source?.formatting?.compactMode;
          const raw = stats
            ? [['Type', 'Assault Rifle'], ['Body Damage', '18'], ['Head Damage', '27'], ['Fire Rate', '600 RPM'], ['Dropoff Start', '25m'], ['Dropoff End', '35m'], ['Minimum Damage', '12'], ['Magazine', '35'], ['Short Reload', '1.9s']]
            : [['Class', 'Medium'], ['Released', 'Season 1']];
          const fields = raw.map(([name, value]) => ({ name, value, inline: true }));
          const description = compact
            ? `The ${query.toUpperCase()} is a fully automatic assault rifle.`
            : `The ${query.toUpperCase()} is a fully automatic assault rifle available to the Medium build. It trades a slower fire rate for strong per-shot damage and a generous magazine.`;
          const embed = {
            title: query.toUpperCase(), url: `${body.source?.baseURL || 'https://example.wiki'}/wiki/${encodeURIComponent(query)}`,
            description, color: 0x0c8f73, thumbnail: { url: 'https://placehold.co/160x160/png' },
            footer: { text: `${body.source?.name || 'Wiki'} • Lookup` }, fields
          };
          return sendJSON(res, { embed: { ...embed, fields: fields.slice(0, 3) }, details: embed, fields: raw.map(([name, value]) => ({ key: name.toLowerCase().replace(/[^a-z0-9]/g, ''), name, value })) });
        }
        case '/api/wikibridge/source/test':
          if (find(body.sourceID)) Object.assign(find(body.sourceID), { lastStatus: 'OK', lastLookupAt: new Date().toISOString() });
          break;
        case '/api/wikibridge/source/delete':
          wikibridge.sources = wikibridge.sources.filter((s) => s.id !== body.sourceID);
          break;
      }
      console.log(`[${pathname}]`, JSON.stringify(body).slice(0, 200));
      return sendJSON(res, { ok: true });
    }

    if (pathname === '/api/announcer/settings') {
      Object.assign(announcer, body);
      console.log('[settings]', JSON.stringify(body));
      return sendJSON(res, { ok: true });
    }

    return sendJSON(res, { ok: true });
  }

  return sendJSON(res, {}, 405);
}

// Signed in by default. Log out to see the sign-in page; "Continue with
// Discord" signs straight back in, standing in for the OAuth round trip.
let signedIn = true;
let signedInAs = 'admin'; // /auth/discord/login?as=member signs in as Gabe, a server member

const server = http.createServer(async (req, res) => {
  const pathname = decodeURIComponent(req.url.split('?')[0]);

  if (pathname === '/auth/logout') {
    signedIn = false;
    res.writeHead(200, { 'Content-Type': 'application/json' });
    return res.end('{"ok":true}');
  }
  if (pathname === '/auth/passkeys/list') {
    return sendJSON(res, { credentials: [{ id: 'preview-pk-1', name: 'Preview Mac Touch ID', createdAt: new Date(Date.now() - 14 * 86400000).toISOString() }] });
  }
  if (pathname === '/auth/passkeys/remove' && req.method === 'POST') {
    return sendJSON(res, { ok: true });
  }
  if (pathname === '/auth/discord/login') {
    signedIn = true;
    signedInAs = new URLSearchParams(req.url.split('?')[1] || '').get('as') === 'member' ? 'member' : 'admin';
    // A moment's pause so the button's "Opening Discord…" state shows.
    return setTimeout(() => { res.writeHead(302, { Location: '/' }); res.end(); }, 700);
  }

  if (pathname.startsWith('/api/')) {
    return handleAPI(req, res, pathname, new URLSearchParams(req.url.split('?')[1] || ''));
  }

  if (SHOWCASE && pathname === '/showcase/thumb') {
    const query = new URLSearchParams(req.url.split('?')[1] || '');
    return showcase.sendThumb(res, query.get('game'), query.get('n') || 0);
  }
  if (SHOWCASE && /^\/showcase\/[\w/.-]+\.(png|jpg)$/.test(pathname) && !pathname.includes('..')) {
    return fs.readFile(path.join(__dirname, pathname), (error, data) => {
      if (error) { res.writeHead(404); return res.end('Not found'); }
      res.writeHead(200, { 'Content-Type': MIME[path.extname(pathname)], 'Cache-Control': 'no-store' });
      res.end(data);
    });
  }

  // The app serves its logo from the bundle's Resources folder, one level
  // above the admin files; mirror that so the preview isn't missing it.
  if (pathname === '/assets/SwiftBird3.png') {
    return fs.readFile(path.resolve(ROOT, '../SwiftBird3.png'), (error, data) => {
      if (error) { res.writeHead(404); return res.end('Not found'); }
      res.writeHead(200, { 'Content-Type': 'image/png', 'Cache-Control': 'no-store' });
      res.end(data);
    });
  }

  if (pathname === '/live') {
    const status = previewNodeStatus();
    return sendJSON(res, {
      status: status.botStatus !== 'running' ? 'offline' : status.isFailoverManagedNode ? 'passive' : 'online',
      discordConnected: status.botStatus === 'running', clusterMode: status.clusterMode,
      runtimeState: status.runtimeState, botUsername: status.botUsername,
      generatedAt: new Date().toISOString(), isFailoverManagedNode: status.isFailoverManagedNode
    });
  }
  // The gallery lives outside Resources/admin and uses the shipped dialog markup.
  if (pathname === '/components') {
    const shell = fs.readFileSync(path.join(ROOT, 'index.html'), 'utf8');
    const gallery = fs.readFileSync(path.join(__dirname, 'components.html'), 'utf8');
    const styleLinks = shell.match(/<link rel="stylesheet"[^>]+>/g).join('\n');
    const dialogs = shell.slice(shell.indexOf('<div id="modalOverlay"'), shell.indexOf('<!-- Every setMessage'));
    const icons = [...shell.matchAll(/<button[^>]+class="nav-link[^"]*" data-view="([^"]+)"[^>]*>[\s\S]*?<span class="nav-icon">([\s\S]*?)<\/span>[\s\S]*?<span class="nav-text">([^<]*)<\/span>/g)]
      .map(([, view, glyph, label]) => `<span class="ub-item-icon" title="${label}" data-feature="${view}">${glyph}</span>`).join('');
    res.writeHead(200, { 'Content-Type': MIME['.html'], 'Cache-Control': 'no-store' });
    return res.end(gallery.replace('<!-- production-styles -->', styleLinks)
      .replace('<!-- production-dialogs -->', dialogs).replace('<!-- navigation-icons -->', icons));
  }
  const browserIndex = pathname === '/' || pathname === '/index.html';
  const relative = browserIndex ? (previewNodeStatus().isFailoverManagedNode ? '/standby.html' : '/index.html') : pathname;
  const filePath = path.join(ROOT, relative);

  // Keep the served tree inside the admin resources directory.
  if (!filePath.startsWith(ROOT)) {
    res.writeHead(403);
    return res.end('Forbidden');
  }

  fs.readFile(filePath, (error, data) => {
    if (error) {
      res.writeHead(404);
      return res.end('Not found');
    }
    res.writeHead(200, {
      'Content-Type': MIME[path.extname(filePath)] || 'application/octet-stream',
      'Cache-Control': 'no-store'
    });
    if (RANK_ARTWORK && relative === '/index.html') {
      return res.end(String(data)
        .replace('https://cdn.discordapp.com/emojis/${id}.png?size=32', '/assets/ranks/the-finals/${(name === "swiftbot_tf_ruby" ? "ruby" : name.slice("swiftbot_tf_".length) + "-1")}.png')
        .replace('Sample data · not live results', 'Sample data · official artwork · Max/Sam Discord links are examples'));
    }
    // The page builds the signed-in avatar from a Discord CDN hash; in
    // showcase mode, point it at the local avatar instead.
    if (SHOWCASE && relative === '/index.html') {
      return res.end(String(data).replace(/const avatarURL = (user\.avatar\n[^;]*);/, 'const avatarURL = user.avatarURL || ($1);'));
    }
    res.end(data);
  });
});

server.listen(PORT, HOST, () => {
  console.log(`Admin WebUI preview on http://${HOST}:${server.address().port}`);
  console.log(`Serving ${ROOT}`);
});
