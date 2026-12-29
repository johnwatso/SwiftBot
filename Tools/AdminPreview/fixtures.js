// Fake Discord/runtime data for the admin WebUI preview server.
// Nothing here talks to Discord — edit freely to exercise different UI states.

const servers = [
  { id: '1001', name: 'Swift Lounge' },
  { id: '1002', name: 'Dev Bunker' }
];

const voiceChannelsByServer = {
  '1001': [
    { id: 'v100', name: 'General Voice' },
    { id: 'v101', name: 'Stream Room' },
    { id: 'v102', name: 'AFK' }
  ],
  '1002': [
    { id: 'v200', name: 'Standup' },
    { id: 'v201', name: 'Pairing' }
  ]
};

const textChannelsByServer = {
  // Deliberately large: real servers have hundreds of text channels, and the
  // picker has to stay usable at that size.
  '1001': [
    { id: 't100', name: 'general' },
    { id: 't101', name: 'announcements' },
    { id: 't102', name: 'stream-chat' },
    { id: 't103', name: 'memes' },
    ...Array.from({ length: 240 }, (_, i) => ({
      id: `t2${String(i).padStart(3, '0')}`,
      name: `${['team', 'project', 'squad', 'guild', 'raid'][i % 5]}-${['alpha', 'bravo', 'delta', 'echo'][i % 4]}-${i}`
    }))
  ],
  '1002': [
    { id: 't200', name: 'dev-log' },
    { id: 't201', name: 'ci-alerts' }
  ]
};

// Mirrors AdminWebSimpleOption rows built from AVSpeechSynthesisVoice.speechVoices().
const installedVoices = [
  { id: 'com.apple.voice.premium.en-GB.Ryan', name: 'Ryan — en-GB (Premium)' },
  { id: 'com.apple.voice.enhanced.en-GB.Serena', name: 'Serena — en-GB (Enhanced)' },
  { id: 'com.apple.voice.compact.en-US.Samantha', name: 'Samantha — en-US (Default)' },
  { id: 'com.apple.voice.enhanced.en-US.Evan', name: 'Evan — en-US (Enhanced)' }
];

// Shape matches AnnouncerVoiceChannelConfig in Sources/SwiftBot/Models/VoiceSettings.swift.
const announcerConfigs = [
  {
    id: 'cfg-lounge',
    name: 'Lounge Announcer',
    voiceChannelID: 'v100',
    voiceChannelName: 'General Voice',
    symbol: 'speaker.wave.2.bubble.fill',
    tint: 'purple',
    autoJoin: true,
    introduceOnManualJoin: true,
    autoJoinOnStream: false,
    introduceOnStreamJoin: false,
    readVoiceChannelChat: true,
    ignoreWebhooks: false,
    skipBots: true,
    ignoreLinks: true,
    summariseLong: false,
    keepShort: false,
    smartShortenWithAppleIntelligence: false,
    ignoreEmojiSpam: true,
    suppressRepeatedSpeakerNames: true,
    connectionMode: 'fixed',
    connectionMinutes: 20,
    emptyChannelGraceSeconds: 30,
    textChannels: ['general', 'announcements'],
    enabled: true
  },
  {
    id: 'cfg-stream',
    name: 'Stream Room',
    voiceChannelID: 'v101',
    voiceChannelName: 'Stream Room',
    symbol: 'radio',
    tint: 'orange',
    autoJoin: false,
    introduceOnManualJoin: false,
    autoJoinOnStream: true,
    introduceOnStreamJoin: true,
    readVoiceChannelChat: true,
    ignoreWebhooks: true,
    skipBots: false,
    ignoreLinks: true,
    summariseLong: true,
    keepShort: true,
    smartShortenWithAppleIntelligence: true,
    ignoreEmojiSpam: false,
    suppressRepeatedSpeakerNames: false,
    connectionMode: 'untilEmpty',
    connectionMinutes: 20,
    emptyChannelGraceSeconds: 60,
    textChannels: ['stream-chat'],
    enabled: false
  }
];

// Mirrors AdminWebAnnouncerPayload.
const announcer = {
  configs: announcerConfigs,
  servers,
  textChannelsByServer,
  voiceChannelsByServer,
  guildID: '1001',
  voiceChannelID: 'v100',
  watchedTextChannelID: 't100',
  preferredVoiceIdentifier: 'com.apple.voice.premium.en-GB.Ryan',
  textChannelSourceEnabled: true,
  autoConnect: true,
  installedVoices,
  // Mirrors AdminWebAnnouncerLiveState — flip these to preview other states.
  liveState: {
    isConnected: true,
    connectionLabel: 'Connected',
    phaseLabel: 'Sending',
    listening: 'Listening in General Voice',
    monitoredFeeds: '#General Voice, #general, #announcements',
    queueDepth: 2,
    queueLabel: '2 announcements waiting',
    manualHold: null,
    recovery: null
  }
};

// Only the fields the dashboard shell reads on boot — enough to get past
// bootstrap() and land on the Announcer view.
const me = {
  // A Discord sign-in, so the access editor's self-lockout guard applies.
  id: '412378964087275541',
  username: 'Preview Admin',
  csrfToken: 'preview-csrf-token',
  signInMethod: 'discord',
  sessionExpiresAt: new Date(Date.now() + 6 * 86400000).toISOString(),
  avatarURL: '',
  isLocal: true
};

const overview = {
  // Mirrors AppModel.adminWebOverviewSnapshot() — same titles and shape.
  metrics: [
    { title: 'Bot Status', value: 'Running', subtitle: '3h 12m' },
    { title: 'Servers Connected', value: '2', subtitle: 'Standalone' },
    { title: 'Users In Voice', value: '0', subtitle: 'users right now' },
    { title: 'Commands Run', value: '14', subtitle: 'this session' },
    { title: 'New Recordings', value: '3', subtitle: 'last 24 hours' },
    { title: 'Lookup Status', value: 'Enabled', subtitle: '2 sources' },
    { title: 'Patchy Monitoring', value: 'Monitoring On', subtitle: '3/4 targets' },
    { title: 'Active Actions', value: '5', subtitle: '7 total rules' },
    { title: 'AI', value: 'Apple Intelligence online', subtitle: 'DM replies enabled' }
  ],
  cluster: { connectedNodes: 1, leader: 'this node', mode: 'Standalone' },
  botInfo: { uptime: '3h 12m', errors: 0, state: 'Connected' },
  recentVoice: [
    { description: 'Joined General Voice', timeText: '2m ago' },
    { description: 'Left Stream Room', timeText: '18m ago' }
  ],
  recentCommands: [{ title: '/announce join', ok: true, timeText: '2m ago' }],
  // One with an avatar, one without, one whose avatar fails to load.
  activeVoice: [
    { userId: '412378964087275541', guildId: '1001', username: 'John', channelName: 'Friends of the AO', serverName: 'DA BOIS', joinedText: 'Joined 7:02 pm', joinedAt: new Date(Date.now() - 82 * 60_000).toISOString(), avatarURL: 'https://cdn.discordapp.com/embed/avatars/1.png' },
    { userId: '280129381292318720', guildId: '1001', username: 'Maximillian the Long-Named', channelName: 'Friends of the AO', serverName: 'DA BOIS', joinedText: 'Joined 7:10 pm', joinedAt: new Date(Date.now() - 74 * 60_000).toISOString() },
    { userId: '190000000000000003', guildId: '1001', username: 'Gabe', channelName: 'Late Night', serverName: 'DA BOIS', joinedText: 'Joined 8:20 pm', joinedAt: new Date(Date.now() - 4 * 60_000).toISOString(), avatarURL: 'https://cdn.discordapp.com/embed/avatars/missing.png' }
  ],
  // Mirrors AdminWebOverviewHealthPayload (built from OverviewHealthReport).
  health: {
    state: 'warning',
    title: 'Needs Review',
    tiles: [
      { id: 'gateway-latency', title: 'Gateway Heartbeat', value: '42 ms', detail: 'Last event: MESSAGE_CREATE', icon: 'radio-tower', state: 'healthy' },
      { id: 'cluster-role', title: 'Cluster Role', value: 'Standalone', detail: 'Preview Mac', icon: 'network', state: 'healthy' },
      { id: 'last-sync', title: 'Last Sync', value: '12s ago', detail: 'Voice state observed', icon: 'refresh-cw', state: 'healthy' },
      { id: 'memory', title: 'Memory', value: '184 MB', detail: 'Average resident footprint', icon: 'memory-stick', state: 'neutral' },
      { id: 'discord', title: 'Discord Connectivity', value: 'REST OK', detail: '48 REST requests remaining', icon: 'cloud', state: 'healthy' },
      { id: 'throughput', title: 'Event Throughput', value: '6.4/min', detail: '412 retained runtime events', icon: 'activity', state: 'healthy' },
      { id: 'rate-limit', title: 'Rate Limit', value: '48 rem.', detail: 'Per-route headroom', icon: 'gauge', state: 'healthy' },
      { id: 'intents', title: 'Intents', value: 'Accepted', detail: 'Gateway intent negotiation', icon: 'list-checks', state: 'healthy' }
    ],
    attention: [
      { id: 'failed-commands', title: 'Command failures today', detail: '1 command failed and may need review.', severity: 'warning', label: 'Review' }
    ],
    activity: [
      { id: 'a1', timestamp: new Date(Date.now() - 45_000).toISOString(), title: 'User Joined Voice', detail: 'Sam joined General Voice', icon: 'audio-waveform', tone: 'join' },
      { id: 'a2', timestamp: new Date(Date.now() - 120_000).toISOString(), title: 'Command Executed', detail: 'Sam ran /announce join', icon: 'terminal', tone: 'command' },
      { id: 'a3', timestamp: new Date(Date.now() - 600_000).toISOString(), title: 'Command Failed', detail: 'Alex ran /wiki finals', icon: 'terminal', tone: 'commandFailed' },
      { id: 'a4', timestamp: new Date(Date.now() - 1_080_000).toISOString(), title: 'User Left Voice', detail: 'Alex left Stream Room', icon: 'audio-waveform', tone: 'leave' },
      { id: 'a5', timestamp: new Date(Date.now() - 1_800_000).toISOString(), title: 'Patchy Checked', detail: '3 targets monitored', icon: 'hammer', tone: 'patchy' }
    ]
  }
};

const status = {
  botUsername: 'SwiftBot (Preview)',
  botAvatarURL: '',
  state: 'Connected',
  botStatus: 'running',
  connectedServerCount: 2,
  uptimeText: '3h 12m',
  clusterMode: 'Standalone',
  isFailoverManagedNode: false
};

// Shaped like AdminWebUpdatesPayload; POST /api/updates/* mutate it.
const updates = {
  configured: true,
  version: '1.27.0',
  build: '2026100212',
  channel: 'stable',
  automaticChecks: true,
  unattended: false,
  isChecking: false,
  lastCheckedAt: new Date(Date.now() - 42 * 60000).toISOString(),
  availableVersion: null,
  availableBuild: null,
  releaseNotesURL: null,
  readyToInstall: false,
  lastError: null
};

// Shaped like AdminWebBotPermissionsPayload.
const botPermissions = {
  botUsername: 'SwiftBot (Preview)',
  error: null,
  checkedAt: new Date().toISOString(),
  guilds: [
    {
      id: '1', name: 'The Hewetts', isOwner: false, hasAdministrator: false,
      missingEssential: [],
      missingRecommended: [{ name: 'Manage Server', detail: 'Read server invite use counts for Welcome Flow invite-specific rules.' }],
      missingOptional: [{ name: 'Kick Members', detail: 'Remove members from the server. Used by Moderation kick actions.' }],
      visibleTextChannels: 14,
      reinviteURL: 'https://discord.com/oauth2/authorize?client_id=0&guild_id=1',
      adminReinviteURL: 'https://discord.com/oauth2/authorize?client_id=0&guild_id=1&permissions=8'
    },
    {
      id: '2', name: 'Test Server', isOwner: true, hasAdministrator: true,
      missingEssential: [], missingRecommended: [], missingOptional: [],
      visibleTextChannels: 3, reinviteURL: null, adminReinviteURL: null
    }
  ]
};

const analytics = {
  generatedAt: new Date().toISOString(),
  metrics: [],
  dailyActivity: [],
  peakActivityLabel: 'Preview mode'
};

const rewind = {
  generatedAt: new Date().toISOString(),
  isEnabled: true,
  retainsContent: true,
  retentionDays: 0,
  messageCount: 182441,
  diskBytes: 15_204_352,
  earliestDay: '2026-01-01',
  latestDay: '2026-09-03',
  guilds: [
    {
      id: '1001',
      name: 'Swift Lounge',
      years: [2026, 2025],
      year: 2026,
      totalMessages: 182441,
      totalWords: 1_204_889,
      activeDays: 246,
      busiestDay: '2026-03-14',
      peakHour: '9pm',
      topUsers: [
        { label: 'john', count: 41203 },
        { label: 'max', count: 30112 },
        { label: 'gabe', count: 18994 }
      ],
      topWords: [
        { label: 'gg', count: 4821 },
        { label: 'lol', count: 3902 },
        { label: 'actually', count: 1544 }
      ],
      topPhrases: [
        { label: 'gg guys', count: 812 },
        { label: 'how often is', count: 96 }
      ],
      topEmoji: [
        { label: '😂', count: 5210 },
        { label: '🎉', count: 1044 }
      ]
    }
  ]
};

// Like a real install: Discord sign-in only (password sign-in needs dev features).
const authOptions = { discordEnabled: true, localEnabled: false, botName: 'SwiftBot (Preview)', botAvatarURL: '' };

// ---------------------------------------------------------------------------
// Fixtures for the remaining views. Shapes mirror the AdminWeb*Payload structs
// in AdminWebServer.swift; lists whose element types are deeply nested
// (automation rules, Sweep policies) are left empty so the views render their
// empty states.
// ---------------------------------------------------------------------------

const minutesAgo = (m) => new Date(Date.now() - m * 60_000).toISOString();
const textChannels = textChannelsByServer['1001'].map(c => ({ id: c.id, name: c.name }));
const roleOptions = [
  { id: 'r1', name: 'Moderators' },
  { id: 'r2', name: 'Patch Watchers' },
  { id: 'r3', name: 'Members' }
];
const serverOptions = servers.map(s => ({ id: s.id, name: s.name }));
const textByServer = Object.fromEntries(Object.entries(textChannelsByServer).map(([k, v]) => [k, v.map(c => ({ id: c.id, name: c.name }))]));

Object.assign(status, {
  botStatus: 'running',
  connectedServerCount: 2,
  gatewayEventCount: 18342,
  uptimeText: '3h 12m',
  webUIEnabled: true,
  webUIBaseURL: 'http://127.0.0.1:4179',
  clusterMode: 'standalone',
  runtimeState: 'running',
  isFailoverManagedNode: false
});

Object.assign(analytics, {
  peakActivityLabel: 'Most active around 9pm',
  metrics: [
    { id: 'sessions', title: 'Voice Sessions', value: '128', detail: 'last 7 days', trend: '+12%', tone: 'positive' },
    { id: 'hours', title: 'Voice Hours', value: '96h', detail: 'last 7 days', trend: '+4%', tone: 'positive' },
    { id: 'commands', title: 'Commands', value: '342', detail: 'last 7 days', trend: '-3%', tone: 'neutral' },
    { id: 'members', title: 'Active Members', value: '27', detail: 'last 7 days', trend: '+2', tone: 'positive' }
  ],
  dailyActivity: Array.from({ length: 7 }, (_, i) => ({
    date: new Date(Date.now() - (6 - i) * 86_400_000).toISOString(),
    label: ['Fri', 'Sat', 'Sun', 'Mon', 'Tue', 'Wed', 'Thu'][i],
    count: [12, 24, 31, 9, 14, 18, 20][i]
  })),
  // Quiet mornings, building through the evening, peaking around 9pm.
  hourlyActivity: Array.from({ length: 24 }, (_, h) => ({ hour: h, label: `${h % 12 || 12}${h < 12 ? 'am' : 'pm'}`, count: [6,3,1,0,0,0,1,2,3,4,5,6,8,9,10,12,15,19,24,30,36,41,33,14][h] })),
  community: {
    inVoice: [
      { username: 'jonwatso', channelName: 'General Voice', since: minutesAgo(23) },
      { username: 'sam', channelName: 'General Voice', since: minutesAgo(71) },
      { username: 'jordan', channelName: 'Stream Room', since: minutesAgo(8) }
    ],
    topCommands: [{ title: '/announce', count: 41 }, { title: '/rank', count: 27 }, { title: '/timestamp', count: 15 }, { title: '/music', count: 9 }, { title: '/roll', count: 6 }],
    topCommandUsers: [{ title: 'jonwatso', count: 38 }, { title: 'Sam', count: 30 }, { title: 'Alex', count: 17 }, { title: 'Jordan', count: 8 }],
    topChannels: [{ title: '#general', count: 52 }, { title: '#game-chat', count: 31 }, { title: '#announcements', count: 9 }],
    topVoiceChannels: [{ title: 'General Voice', count: 64 }, { title: 'Stream Room', count: 22 }]
  },
  topUsers: [
    { id: 'u1', username: 'sam', initials: 'SA', totalTime: '14h 2m', activityShare: 32, isActive: true },
    { id: 'u2', username: 'alex', initials: 'AL', totalTime: '9h 41m', activityShare: 22, isActive: false },
    { id: 'u3', username: 'jordan', initials: 'JO', totalTime: '6h 5m', activityShare: 14, isActive: false }
  ],
  feed: [
    { id: 'f1', timestamp: minutesAgo(3), title: 'Voice session ended', detail: 'sam · 1h 12m in General Voice', category: 'voice', tone: 'neutral' },
    { id: 'f2', timestamp: minutesAgo(25), title: 'Command spike', detail: '/announce used 14 times this hour', category: 'commands', tone: 'positive' }
  ],
  health: { state: 'healthy', detail: 'Gateway stable', websocketLatencyMs: 42, reconnectCount: 0, activeTasks: 6, eventQueueDepth: 2, eventQueueLoad: 0.08, memoryText: '184 MB' },
  insights: [
    { title: 'Weekend peak', body: 'Voice activity is 2.3× higher on Saturdays.', tone: 'positive' }
  ]
});

const config = {
  botProfile: {tone:'standard', customTone:'', dynamicStatusEnabled:false},
  discordStatus: {
    voiceEnabled: true, chatEnabled: true, welcomeEnabled: true,
    minimumVoice: 1, messagesPerMinute: 5, welcomeSeconds: 60, rotationSeconds: 60,
    lines: {
      idle: ['Hello! Ping me for help'], voice: ['{voice} {people} in voice'], chat: ['Chat is buzzing!'],
      both: ['{voice} {people} in voice · Busy chat'], welcome: ['Welcome to the server!']
    }
  },
  commands: { enabled: true, prefixEnabled: true, slashEnabled: true, prefix: '!' },
  appleIntelligence: { localAIDMReplyEnabled: true, useAIInGuildChannels: false, allowDMs: true },
  wikiBridge: { enabled: true, enabledSources: 2, totalSources: 2 },
  patchy: { monitoringEnabled: true, enabledTargets: 3, totalTargets: 4 },
  swiftMesh: { mode: 'Leader', nodeName: 'Preview Mac', leaderAddress: '', leaderPort: 38787, listenPort: 38787, workerOffloadEnabled: true, offloadAIReplies: true, offloadWikiLookups: false, autoReclaimAfterHours: 6 },
  general: {
    autoStart: true, webUIEnabled: true, webUIBaseURL: 'http://127.0.0.1:4179',
    inviteURL: 'https://discord.com/oauth2/authorize?client_id=000000000000000000&permissions=8&scope=bot+applications.commands',
    appVersion: '1.27.0', appBuild: '2026100212', hostName: 'Preview Mac', osVersion: 'Version 26.1 (Build 25B78)', macModel: 'Mac mini (M1, 2020) · 16 GB memory'
  },
  userTimezones: {
    mappings: { '412378964087275541': 'Pacific/Auckland', '280129381292318720': 'Pacific/Auckland', '512391234123412345': 'Europe/London' },
    members: [
      { id: '412378964087275541', name: 'jonwatso', username: null },
    { id: '280129381292318720', name: 'Sam', username: 'samthegreat' },
      { id: '280129381292318721', name: 'Alex', username: null },
      { id: '280129381292318722', name: 'Jordan', username: 'jordan_ttv' }
    ]
  },
  swiftMiner: { enabled: false, paired: false },
  highlighter: { connection: { server: 'http://127.0.0.1:8797', replyServer: 'http://127.0.0.1:8797' }, paired: false, guildID: '1001', channelID: 't101', syncReplies: false, announcing: false,
    quotes: false, credit: false, replyCredit: false, nearbyReplies: false }
};

const commandItem = (id, name, usage, description, category, surface, extra = {}) =>
  ({ id, name, usage, description, category, surface, aliases: [], adminOnly: false, enabled: true, ...extra });
const commands = {
  commandsEnabled: true,
  prefixCommandsEnabled: true,
  slashCommandsEnabled: true,
  // Mirrors the built-in, server-scoped and Lookup commands in the WebUI catalogue.
  items: [
    ['help', '/help [command:<value>]', 'Show help for SwiftBot', 'General'],
    ['ping', '/ping', 'Check if bot is alive', 'General'],
    ['userinfo', '/userinfo', 'Show user info', 'General'],
    ['weekly', '/weekly', 'Show weekly summary', 'General'],
    ['roll', '/roll notation:<value>', 'Roll dice, example: 2d6', 'Utilities & AI'],
    ['8ball', '/8ball question:<value>', 'Ask the magic 8-ball', 'Utilities & AI', { enabled: false }],
    ['poll', '/poll question:<value>', 'Create a simple poll prompt', 'Utilities & AI'],
    ['randomteams', '/randomteams teams:<value> [max_size:<value>]', 'Suggest balanced teams from your current voice channel', 'Utilities & AI'],
    ['image', '/image prompt:<value>', 'Generate an image with OpenAI', 'Utilities & AI', { enabled: false }],
    ['music', '/music [help:<value>] [query:<value>] [title:<value>] [artist:<value>]', 'Search music and get Apple/Spotify/YouTube links', 'Utilities & AI'],
    ['playlist', '/playlist url:<value>', 'Import a playlist URL into a thread with per-track links', 'Utilities & AI'],
    ['timestamp', '/timestamp time:<value>', 'Convert a natural-language time into a Discord timestamp', 'Utilities & AI'],
    ['announce', '/announce action:<value>', 'Control your configured Announcer voice channel', 'Utilities & AI'],
    ['rewind', '/rewind query:<value>', 'Count how often a word or phrase has been used', 'Utilities & AI'],
    ['replay', '/replay [period:<value>] [dms:<value>]', 'Your Replay: your messages and voice time on this server', 'Utilities & AI'],
    ['lookup', '/lookup query:<value> [vs:<value>]', 'Search the game you or your voice channel are playing', 'Utilities & AI'],
    ['finals', '/finals query:<value> [vs:<value>]', 'Search THE FINALS wiki', 'Utilities & AI'],
    ['debug', '/debug', 'Admin diagnostics', 'Moderation', { adminOnly: true }],
    ['notifystatus', '/notifystatus', 'Show notification config status', 'Moderation'],
    ['setchannel', '/setchannel', 'Set this channel as notifications channel', 'Moderation', { adminOnly: true }],
    ['ignorechannel', '/ignorechannel action:<value> [channel:<value>]', 'Manage ignored voice channels', 'Moderation', { adminOnly: true }],
    ['sweep', '/sweep [action:<value>]', 'Run, preview, or pause Sweep rules', 'Moderation', { adminOnly: true }],
    ['cluster', '/cluster [action:<value>]', 'Cluster status/probe/test', 'Infrastructure'],
    ['highlighter', '/highlighter', 'Manage coaching and reels in the paired server.', 'Infrastructure', {
      adminOnly: true, enabled: false, unavailableReason: 'Open Highlighter in Integrations and turn on Sync direct replies.',
      subcommands: ['menu', 'status', 'scan', 'targets', 'recordings', 'coach', 'sample', 'reel', 'job', 'post', 'delivery', 'estimate']
    }],
    ['miner', '/miner [action:<value>]', 'Check or set up your SwiftMiner drops miner', 'Infrastructure', { enabled: false }],
    ['compare', '/compare first:<value> second:<value>', 'Compare two THE FINALS weapons', 'Gaming'],
    ['meta', '/meta', 'Fetch current THE FINALS meta from Skycoach', 'Gaming'],
    ['steam', '/steam game:<value>', 'Search Steam for game info and player counts', 'Gaming']
  ].map(([name, usage, description, category, extra]) => commandItem(`slash-${name}`, name, usage, description, category, 'slash', extra)),
  musicLinkWatch: { isEnabled: false, channelIDs: [], servers: serverOptions, textChannelsByServer: textByServer }
};

const serverContext = { guildName: 'Preview Server', guildId: '1001', textChannels, voiceChannels: voiceChannelsByServer['1001'].map(c => ({ id: c.id, name: c.name })), roles: roleOptions };
// Rule shape mirrors autoBlankRule() in index.html (Automations.Rule).
const rule = (id, name, category, trigger, step, enabled = true) =>
  ({ id, name, enabled, category, trigger: { kind: trigger }, filterLogic: 'all', filters: [], steps: [{ id: `${id.slice(0, 24)}00000000000a`, ...step }] });
const automationRules = {
  events: [],
  automation: [
    rule('a1a1a1a1-0000-4000-8000-000000000001', 'Welcome to voice', 'automation', 'userJoinedVoice', { kind: 'sendMessage', sendTarget: 'replyToTrigger', content: 'Hey {username}!' }),
    rule('a1a1a1a1-0000-4000-8000-000000000002', 'Sleepy react', 'automation', 'messageCreated', { kind: 'sendMessage', sendTarget: 'replyToTrigger', content: '😴' }, false)
  ],
  moderation: [
    { ...rule('b2b2b2b2-0000-4000-8000-000000000001', 'Block spam links', 'moderation', 'messageCreated', { kind: 'modifyMessage', messageOp: 'delete' }), filters: [{ id: 'spam-filter', kind: 'messageContainsSpamLink' }] },
    { ...rule('b2b2b2b2-0000-4000-8000-000000000002', 'Mention spam timeout', 'moderation', 'messageCreated', { kind: 'modifyMember', memberOp: 'timeout', timeoutSeconds: 600 }), filters: [{ id: 'mention-filter', kind: 'messageMentionsCount', intValue: 5 }] },
    { ...rule('b2b2b2b2-0000-4000-8000-000000000003', 'Ban for a blocked link', 'moderation', 'messageCreated', { kind: 'modifyMember', memberOp: 'ban', kickReason: 'Blocked link in #{channelName}', banDeleteMessageSeconds: 0 }, false), filters: [{ id: 'link-filter', kind: 'messageContains', text: 'example.com/blocked-link' }] }
  ]
};
// Templates are read from the Swift catalog so the preview always shows the
// real list. Rules are simplified to the trigger plus the first step's kind;
// the real server sends the full rule.
const automationTemplates = (() => {
  const fs = require('fs');
  const path = require('path');
  const source = fs.readFileSync(path.resolve(__dirname, '../../Sources/SwiftBot/Models/AutomationTemplates.swift'), 'utf8');
  const catalogs = { automation: [], moderation: [] };
  const blocks = source.split('AutomationTemplate(\n').slice(1);
  blocks.forEach((block, index) => {
    const field = (name) => (block.match(new RegExp(`${name}: "([^"]*)"`)) || [])[1] || '';
    const category = /category: \.moderation/.test(block) ? 'moderation' : 'automation';
    const trigger = (block.match(/Trigger\(kind: \.(\w+)/) || [])[1] || 'messageCreated';
    const stepKind = (block.match(/Step\(\s*kind: \.(\w+)/) || [])[1] || 'log';
    const step = { kind: stepKind };
    if (stepKind === 'modifyMember') {
      step.memberOp = (block.match(/memberOp: \.(\w+)/) || [])[1] || 'addRole';
      step.kickReason = field('kickReason');
      step.banDeleteMessageSeconds = Number((block.match(/banDeleteMessageSeconds: (\d+)/) || [])[1] || 0);
      step.timeoutSeconds = Number((block.match(/timeoutSeconds: (\d+)/) || [])[1] || 60);
    }
    const id = field('id');
    if (!id) return;
    catalogs[category].push({
      id, title: field('title'), subtitle: field('subtitle'), symbol: field('symbol'),
      tint: (block.match(/tint: \.(\w+)/) || [])[1] || 'blue',
      rule: rule(`c3c3c3c3-0000-4000-8000-${String(index).padStart(12, '0')}`, field('title'), category, trigger, step, !/enabled: false/.test(block))
    });
  });
  return catalogs;
})();
// Journal records and the separate legacy log deliberately have unrelated IDs.
function automationRuns(category) {
  const [voice, reaction] = automationRules.automation;
  const step = (kind, outcome, detail = 'Completed', extra = {}) => ({
    kind, outcome, detail, stepId: 'step-' + kind, executed: !['inactive','failed'].includes(outcome), ...extra
  });
  const run = (rule, status, minutes, traces, extra = {}) => ({
    id: 'run-' + minutes, ruleId: rule.id, ruleName: rule.name, status, triggerKind: rule.trigger.kind,
    guildId: '1001', channelId: 't100', updatedAt: minutesAgo(minutes), durationMS: 328, traces, errors: [], ...extra
  });
  if (category === 'moderation') return [run(automationRules.moderation[0], 'Success', 7, [step('modifyMessage','delete')])];
  if (category === 'events') return [];
  const error = 'Missing permission to send messages in #announcements';
  const sent = step('sendMessage','sent','Completed',{ destinationId:'t101' });
  const cooldown = run(voice,'Skipped',12,[],{ skipReason:'cooldown', errors:['Skipped: cooldown'] });
  const archive = { id:'archived', name:'Weekly highlights', trigger:{ kind:'schedule' } };
  return [
    run(voice,'Success',2,[sent], {channelId:'v100',matchedFilterLogic:'any'}),
    run(archive,'Failed',6,[step('branch','matched','If matched: taking this branch'),step('sendMessage','failed',error),
      step('otherwise','inactive','Otherwise skipped'),step('log','inactive','Skipped: other branch selected'),step('endBranch','completed')],{errors:[error]}),
    cooldown,
    run(reaction,'Waiting',23,[step('delay',undefined,'Wait 3600 seconds')],{durationMS:null,wakeAt:minutesAgo(-37)}),
    run(voice,'Needs review',47,[],{durationMS:null,pendingKind:'sendMessage',ruleName:'Voice welcome'}),
    run(archive,'Running',55,[step('incrementCounter','completed')],{durationMS:null,pendingKind:'sendMessage'}),
    run(reaction,'Success',1500,[step('modifyMember','addRole')]),
    run(archive,'Failed',1510,[],{ruleName:'Send the weekly summary to all moderators and team leads after the last scheduled event of the week',
      errors:['The destination is unavailable. ' + 'Check the linked channel and the bot’s permissions. '.repeat(6)]}),
    {id:'old',ruleName:'Retired announcement',status:'Success',updatedAt:minutesAgo(3010)}
  ];
}

const automations = (category, rules = automationRules[category] || []) => ({
  category,
  rules,
  templates: automationTemplates[category] || [],
  serverContext,
  servers: [{id:'1001', name:'Preview Server'}],
  textChannelsByServer: {'1001':textChannels},
  scheduledEvents: [{id:'season12',guild_id:'1001',name:'The Finals Season 12',description:'A new season of THE FINALS begins.',scheduled_start_time:new Date(Date.now()+86400000).toISOString(),status:1}],
  eventErrors: {}, diagnostics: automationRuns(category),
  history: category === 'automation' ? [{id:'log-12', ruleName:'Welcome to voice', ruleId:automationRules.automation[0].id,
    timestamp:minutesAgo(12), status:'Skipped: cooldown'}] : [],
  metrics: { total: rules.length, enabled: rules.filter(r => r.enabled).length, triggerKinds: new Set(rules.map(r => r.trigger.kind)).size },
  recentModeration: category === 'moderation' ? [
    { id: 'moderation-preview-1', time: minutesAgo(4), source: 'Moderation', actor: 'Automation', action: 'Timed out member', detail: 'Alex · General · 600s', level: 'warning' },
    { id: 'moderation-preview-2', time: minutesAgo(7), source: 'Moderation', actor: 'Automation', action: 'Deleted message', detail: 'Spam link removed from General', level: 'warning' },
    { id: 'moderation-preview-3', time: minutesAgo(14), source: 'Moderation', actor: 'Automation', action: 'Moderation rule failed', detail: 'Mention spam timeout · Discord refused the timeout: missing permissions', level: 'error' }
  ] : []
});

const welcomeFlow = {
  settings: {
    publicWelcomeEnabled: true, publicChannelId: 't100', publicMessageFormat: 'plainText',
    publicMessageTemplate: '👋 Welcome {username} to **{server}**!', publicMessageTemplatePool: [],
    publicEmbedTitleTemplate: 'Welcome to {server}', publicEmbedFooterTemplate: 'Member #{memberCount}',
    publicEmbedColor: 5793266, publicEmbedShowAvatar: true, publicEmbedShowAuthor: false,
    dmWelcomeEnabled: false, dmMessageTemplate: 'Hey {username}! Glad you are here.', dmFallbackToChannelEnabled: true,
    dmFallbackTemplate: '👋 {userMention} — I tried to send you a welcome DM but your DMs are closed.',
    autoRoleEnabled: true, autoRoleId: 'r3', nextStepRules: [], burstThreshold: 10, skipBots: true,
    minAccountAgeDays: 0, accountAgeAction: 'skipWelcome', modAlertChannelId: '',
    goodbyeEnabled: false, goodbyeChannelId: '', goodbyeMessageFormat: 'plainText',
    goodbyeMessageTemplate: '👋 {username} just left **{server}**.', goodbyeEmbedTitleTemplate: 'Goodbye from {server}',
    goodbyeEmbedFooterTemplate: '{memberCount} members remaining', goodbyeEmbedColor: 14633293
  },
  serverContext,
  metrics: { activeRules: 1, inviteRules: 0, safetyEnabled: true }
};

const patchyTarget = (id, source, extra) => ({
  id, isEnabled: true, source, steamAppID: '2073850', useSteamIcon: true, githubRepo: '', githubBranch: '',
  githubWatchAllCommits: false, githubBranchMode: 'main', appleProduct: 'macOS', appleIncludeBetas: false,
  swiftMinerGameName: 'The Finals', pollingIntervalMinutes: 60, embedColorHex: '', summarizeWithAppleIntelligence: false,
  serverId: '1001', channelId: 't101', roleIDs: [], lastCheckedAt: minutesAgo(12), lastRunAt: minutesAgo(12),
  lastStatus: 'Up to date', ...extra
});
const patchy = {
  monitoringEnabled: true, isCycleRunning: false, lastCycleAt: minutesAgo(12),
  sourceKinds: ['NVIDIA', 'AMD', 'Intel Arc', 'Apple', 'Steam', 'GitHub', 'SwiftMiner'],
  targets: [
    patchyTarget('11111111-1111-1111-1111-111111111111', 'Steam', { lastStatus: 'Delivered patch 1.4.2' }),
    patchyTarget('22222222-2222-2222-2222-222222222222', 'NVIDIA', { lastStatus: 'New driver 572.16 posted' }),
    patchyTarget('33333333-3333-3333-3333-333333333333', 'GitHub', { githubRepo: 'johnwatso/SwiftBot', lastStatus: 'Failed: rate limited' }),
    patchyTarget('44444444-4444-4444-4444-444444444444', 'Apple', { isEnabled: false, lastStatus: 'Never checked', lastCheckedAt: null, lastRunAt: null })
  ],
  servers: serverOptions, textChannelsByServer: textByServer, rolesByServer: { '1001': roleOptions, '1002': [] },
  steamAppNames: { '2073850': 'THE FINALS' },
  swiftMinerLinked: true,
  swiftMinerGames: [
    { name: 'THE FINALS', artworkURL: null, latestCampaignName: 'Season 8 Drops', latestEndsAt: '2026-11-01T00:00:00Z' },
    { name: 'Rust', artworkURL: null, latestCampaignName: 'Rust Drops Round 41', latestEndsAt: null }
  ],
  isFailoverManagedNode: false, botStatus: 'running'
};

const aibots = {
  online: true, modelName: 'Private Cloud Compute', replyScope: 'Mentions + DMs', dmRepliesEnabled: true, guildMentionRepliesEnabled: false, allowDMs: true,
  activityAnswersEnabled: true, isFailoverManagedNode: false,
  capabilities: [],
  memory: { totalMessages: 214, conversations: [
    { id: 'c1', scopeID: 'u1', scopeType: 'directMessageUser', title: 'DM with sam', messageCount: 120 },
    { id: 'c2', scopeID: 't100', scopeType: 'guildTextChannel', title: '#general', messageCount: 94 }
  ] }
};

const wikiSource = (id, name, baseURL, isPrimary) => ({
  id, name, baseURL, apiPath: '/api.php', searchScope: '', enabled: true, isPrimary,
  commands: [{ id: `${id.slice(0, 24)}000000000001`, trigger: `/${name.toLowerCase().split(' ')[0]}`, endpoint: 'search', description: `Search ${name}`, enabled: true }],
  formatting: { includeStatBlocks: true, useEmbeds: true, compactMode: false, hiddenEmbedFields: [] },
  parsingRules: isPrimary ? [{ id: `${id.slice(0, 24)}000000000002`, pageType: 'weapon', templateName: 'Weapon' }] : [],
  aliases: isPrimary ? [{ id: `${id.slice(0, 24)}000000000003`, from: 'ak', to: 'AKM' }] : [],
  lastLookupAt: minutesAgo(40), lastStatus: 'OK'
});
// Shapes mirror AdminWebWikiBridgePayload; usage is keyed by uppercase UUID like Swift's uuidString.
const wikibridge = {
  inlineChannelIDs: [],
  channels: [{ id: '101', name: 'SwiftBot · #games' }, { id: '102', name: 'SwiftBot · #general' }],
  enabled: true,
  answersQuestions: true,
  sources: [
    wikiSource('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'Finals Wiki', 'https://www.thefinals.wiki', true),
    wikiSource('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'Minecraft Wiki', 'https://minecraft.wiki', false)
  ],
  usage: {
    'AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA': {
      lookupsThisWeek: 23,
      topItems: [{ title: 'AKM', count: 9 }, { title: 'FCAR', count: 6 }, { title: 'Sledgehammer', count: 3 }],
      recentMisses: ['akm2', 'the big hammer']
    }
  }
};

// Shapes mirror SweepPolicy / SweepRunReport / SweepSuggestion (SweepView.swift);
// SweepSchedule uses Swift's synthesized enum coding, e.g. { interval: { minutes: 60 } }.
const sweepAction = (i, kind, mode, preview, reason, authorName, isBot) =>
  ({ id: `d0d0d0d0-0000-4000-8000-${String(i).padStart(12, '0')}`, kind, mode, messageID: `m${i}`, preview, reason, authorName, isBot });
const sweepReport = (id, policyID, policyName, minutes, extra) => ({
  id, policyID, policyName, startedAt: minutesAgo(minutes), durationMS: 840, scanned: 120, matched: 34, executed: 31, suppressed: 3,
  dryRun: false, error: null, summary: null,
  actions: [
    sweepAction(1, 'delete', 'destructive', 'NVIDIA driver 572.16 is out!', 'Bot message older than 48h', 'Patchy', true),
    sweepAction(2, 'delete', 'destructive', 'NVIDIA driver 572.16 is out!', 'Duplicate of a newer message', 'Patchy', true),
    sweepAction(3, 'skip', 'virtual', 'Server rules — read before posting', 'Pinned message protected', 'sam', false),
    sweepAction(4, 'skip', 'virtual', 'gg everyone 🎉', 'Has reactions — protected', 'alex', false)
  ],
  ...extra
});
const sweepPolicy = (id, name, channelID, channelName, strategies, schedule, extra = {}) => ({
  id, name, guildID: '1001', guildName: 'Swift Lounge', channelID, channelName, strategies, schedule,
  safety: { maxMessagesPerRun: 200, dryRunOnly: false, minMessageAgeMinutes: 5, protectPinned: true, protectReacted: true },
  notice: { isEnabled: false, template: ':swiftbird: Swiftbot is managing this channel — it is cleared {time} {frequency}.', showVoiceAverages: false, pinnedMessageID: null },
  weeklyMVP: { isEnabled: false, weekday: 2, hour: 20, template: "🏆 This week's MVP is {winner} with {duration} this week!", lastPostedWeekKey: null, pinnedMessageID: null },
  isEnabled: true, createdAt: minutesAgo(20000), updatedAt: minutesAgo(3000), lastRunAt: minutesAgo(95), nextRunAt: minutesAgo(-25),
  ...extra
});
const sweepPolicies = [
  sweepPolicy('e1e1e1e1-0000-4000-8000-000000000001', 'Tidy patch notes', 't101', 'announcements',
    [{ id: 'e1e1e1e1-0000-4000-8000-0000000000a1', kind: 'reduceNoise', ageHours: 48, keepCount: 1, fromBotsOnly: true, target:{source:"bots",pattern:"any"} }],
    { interval: { minutes: 120 } }),
  sweepPolicy('e1e1e1e1-0000-4000-8000-000000000002', 'Weekly voice-chat reset', 't100', 'general',
    [{ id: 'e1e1e1e1-0000-4000-8000-0000000000a2', kind: 'keepLatest', ageHours: 24, keepCount: 20, fromBotsOnly: false, target:{source:"everyone",pattern:"any"} }],
    { daily: { hour: 4 } }, { isEnabled: false, lastRunAt: minutesAgo(1500), nextRunAt: null }),
  ...['memes','stream-chat'].map((name,i) => sweepPolicy('e1e1e1e1-0000-4000-8000-00000000000'+(3+i), i ? 'Observe repeated links' : 'Remove repeat posts', i ? 't102' : 't103',name,
    [{id:'e1e1e1e1-0000-4000-8000-0000000000a'+(3+i),kind:'deduplicate',ageHours:24,keepCount:1,fromBotsOnly:true,target:{source:'bots',pattern:'any'}}],
    {manual:{}}, {lastRunAt:null,nextRunAt:null,safety:{maxMessagesPerRun:20,minMessageAgeMinutes:5,protectPinned:true,protectReacted:true,dryRunOnly:!!i}}))
];
const sweep = {
  globalPaused: false, state: 'Active', stateTone: 'success', nextRunDescription: 'Next run in 25m',
  enabledPolicyCount: 3, totalPolicyCount: 4, messagesTodayCount: 31, suppressedTodayCount: 3, summariesThisWeekCount: 0,
  policies: sweepPolicies,
  recentReports: [
    sweepReport('f2f2f2f2-0000-4000-8000-000000000001', sweepPolicies[0].id, 'Tidy patch notes', 95, {channelID:'t101', matched:31, failed:0}),
    sweepReport('f2f2f2f2-0000-4000-8000-000000000004', sweepPolicies[2].id, 'Remove repeat posts', 132, {channelID:'t103', dryRun:true, executed:0, matched:2}),
    sweepReport('f2f2f2f2-0000-4000-8000-000000000005', 'deleted', 'Clear old reminders', 170, {scanned:8, matched:0, executed:0, suppressed:0, actions:[]}),
    sweepReport('f2f2f2f2-0000-4000-8000-000000000002', sweepPolicies[0].id, 'Tidy patch notes', 215, { executed: 12, matched: 14, suppressed: 2 }),
    sweepReport('f2f2f2f2-0000-4000-8000-000000000003', sweepPolicies[1].id, 'Weekly voice-chat reset', 1500, { error: 'Missing Manage Messages permission in #general', executed: 0, matched: 0, actions: [] })
  ],
  observations: Object.fromEntries(['ci-alerts','dev-log','general','announcements'].map((channelName,i) => [
    ['t201','t200','t100','t101'][i], {channelName,guildID:i<2?'1002':'1001',checkedAt:minutesAgo(i===1?3000:45),
      newest:minutesAgo(50),scanned:300,bots:i===2?16:240,webhooks:i===2?2:96,engaged:21,rich:31}
  ])),
  suggestions: ['ci-alerts','dev-log'].map((channelName,i) => ({
    id:'a7a7a7a7-0000-4000-8000-00000000000'+(i+1), guildID:'1002', guildName:'Dev Bunker',channelID:i?'t200':'t201',channelName,
    strategyKind:'keepLatest',title:'Keep the latest ShipHook update',
    rationale:'42 numbered updates from ShipHook differ only in their final number. Keep the newest if this is a rolling status feed.',
    evidenceCount:42,confidence:0.84,createdAt:minutesAgo(i?3000:45),
    proposedStrategy:{id:'a7a7a7a7-0000-4000-8000-0000000000b1',kind:'keepLatest',ageHours:24,keepCount:1,fromBotsOnly:true,
      target:{source:'webhook',sourceID:'887766554433221100',pattern:'numbered',value:'ShipHook SwiftBot build #'}},
    proposedSchedule:{daily:{hour:4}},projection:{scanned:300,matched:39,suppressed:2}
  })),
  isScanningSuggestions: false, lastSuggestionScanAt: minutesAgo(600),
  scanProgressDone: 0, scanProgressTotal: 0, servers: serverOptions, textChannelsByServer: textByServer,
  voiceChannelsByServer: Object.fromEntries(Object.entries(voiceChannelsByServer).map(([id, list]) => [id, list.map(c => ({ id: c.id, name: c.name }))]))
};

// Rendered by GameAnnouncementRenderer (default style, one per layout) so the
// style editor preview shows real bot output.
const gametrackerStylePreviews = {
  "card": {
    "rankUpdate": "{\"allowed_mentions\":{\"users\":[],\"parse\":[]},\"embeds\":[{\"author\":{\"name\":\"THE FINALS · Ranked\"},\"footer\":{\"text\":\"Season 11 · Data provided by finals.id\"},\"description\":\"**jonwatso** is 🥇 **Gold 1** · 28,160 SR\\n`██░░░░░░░░` 1,840 SR to Platinum 4\",\"title\":\"▲ +340 SR\",\"fields\":[{\"name\":\"SR change\",\"value\":\"**+340** → 28,160\",\"inline\":true},{\"inline\":true,\"value\":\"**#56,866** (▲ 1,204)\",\"name\":\"Leaderboard\"}],\"timestamp\":\"2026-10-03T22:23:52Z\",\"color\":15844367}]}",
    "session": "{\"embeds\":[{\"timestamp\":\"2026-10-03T22:23:52Z\",\"color\":15844367,\"footer\":{\"text\":\"Data provided by finals.id\"},\"title\":\"jonwatso played for 1h 24m\",\"author\":{\"name\":\"THE FINALS · Session\"},\"description\":\"**6** matches · **2** wins · **1.81** K\\/D\",\"fields\":[{\"value\":\"1h 24m\",\"name\":\"Duration\",\"inline\":true},{\"value\":\"🥇 **Gold 1** · 28,160 SR\",\"inline\":true,\"name\":\"Rank\"},{\"inline\":true,\"name\":\"Matches\",\"value\":\"6 (4 ranked)\"},{\"inline\":true,\"name\":\"Wins\",\"value\":\"2\"},{\"inline\":true,\"value\":\"38 \\/ 21 deaths\",\"name\":\"Eliminations\"},{\"name\":\"K\\/D\",\"inline\":true,\"value\":\"1.81\"},{\"inline\":true,\"name\":\"Damage\",\"value\":\"21,430\"}]}],\"allowed_mentions\":{\"users\":[],\"parse\":[]}}"
  },
  "compact": {
    "rankUpdate": "{\"embeds\":[{\"description\":\"Tracked stats changed since the previous daily check.\",\"footer\":{\"text\":\"Season 11 · Data provided by finals.id\"},\"timestamp\":\"2026-10-03T22:23:52Z\",\"color\":15844367,\"fields\":[{\"inline\":true,\"value\":\"**+340 SR** · 28,160 total\\nLeaderboard #56,866\\nGold 1\\nS11\",\"name\":\"jonwatso\"}],\"title\":\"THE FINALS · Daily Ranked Update\"}],\"allowed_mentions\":{\"users\":[],\"parse\":[]}}",
    "session": "{\"allowed_mentions\":{\"parse\":[],\"users\":[]},\"embeds\":[{\"color\":15844367,\"title\":\"THE FINALS · Session Complete\",\"description\":\"jonwatso wrapped up a 1h 24m session.\",\"footer\":{\"text\":\"Data provided by finals.id\"},\"timestamp\":\"2026-10-03T22:23:52Z\",\"fields\":[{\"inline\":true,\"name\":\"Session\",\"value\":\"1h 24m\"},{\"name\":\"Matches\",\"inline\":true,\"value\":\"6 (4 ranked)\"},{\"inline\":true,\"name\":\"Wins\",\"value\":\"2\"},{\"inline\":true,\"name\":\"Eliminations\",\"value\":\"38 \\/ 21 deaths\"},{\"value\":\"1.81\",\"inline\":true,\"name\":\"K\\/D\"},{\"name\":\"Damage\",\"value\":\"21,430\",\"inline\":true}]}]}"
  },
  "minimal": {
    "rankUpdate": "{\"allowed_mentions\":{\"parse\":[]},\"content\":\"▲ **jonwatso** 🥇 Gold 1 · 28,160 SR (+340) · #56,866\"}",
    "session": "{\"content\":\"🎮 **jonwatso** played THE FINALS for 1h 24m — 6 matches · 2 wins · 1.81 K\\/D\",\"allowed_mentions\":{\"parse\":[]}}"
  }
};

const gametracker = {
  enabled: true, dailyCheckEnabled: true, sessionTrackingEnabled: true, statusText: 'Tracking 4 players', statusTone: 'success',
  configurationIssue: null, checkInProgress: false, scheduleDescription: 'Daily at 9:00 am', lastCheckAt: minutesAgo(300), nextCheckAt: minutesAgo(-1140),
  enabledPlayerCount: 4, totalPlayerCount: 4,
  clubRecap: { enabled: true, destinationChannelID: '', weekday: 2, lastPostedAt: minutesAgo(4 * 1440) },
  clubSync: { enabled: true, destinationChannelID: '', includeLeaderboardMembers: true, hasCredential: true, clubName: 'DA BOI5S', lastSyncedAt: minutesAgo(300), lastSyncNote: 'Added maximillian#5331, Peplord3000#5567', syncedPlayerCount: 2, pausedPlayerCount: 0 },
  announcementStyle: { layout: 'card', accent: 'rank', customColor: '#D21F3C', announceOn: ['rankTier', 'rankedScore'], sharedStats: ['damage', 'deaths', 'killDeathRatio', 'kills', 'leaderboardPosition', 'matchesPlayed', 'rankTier', 'rankedScore', 'wins'], showProgress: true, showSeason: true, mentionPlayer: false, rankTitleTemplate: '', sessionTitleTemplate: '', footerText: '' },
  players: [
    // Real finals.id numbers for jonwatso#5331 (captured 2026-10-01).
    { id: 'p0', game: 'theFinals', gameDisplayName: 'THE FINALS', provider: 'finalsID', providerDisplayName: 'Finals ID', playerID: 'jonwatso#5331', displayName: 'jonwatso', destinationChannelID: 't100', destinationChannelName: 'general', isEnabled: true, supportsRankedScore: true, season: 'S11', rankName: 'Gold 1', score: 28160, baselineRecordedAt: '2026-09-29T09:03:10Z', discordUserID: '412378964087275541', discordName: 'John', avatarURL: 'https://cdn.discordapp.com/embed/avatars/1.png' },
    { id: 'p1', game: 'theFinals', gameDisplayName: 'THE FINALS', provider: 'finalsID', providerDisplayName: 'Finals ID', playerID: 'sam#1234', displayName: 'sam', destinationChannelID: 't100', destinationChannelName: 'general', isEnabled: true, supportsRankedScore: true, season: 'S6', rankName: 'Gold 2', score: 18420, baselineRecordedAt: minutesAgo(2000), discordUserID: '280129381292318720', discordName: 'Sammy', avatarURL: 'https://cdn.discordapp.com/embed/avatars/missing.png' },
    { id: 'p2', game: 'theFinals', gameDisplayName: 'THE FINALS', provider: 'finalsID', providerDisplayName: 'Finals ID', playerID: 'alex#9876', displayName: 'alex', destinationChannelID: 't100', destinationChannelName: 'general', isEnabled: true, supportsRankedScore: true, season: 'S6', rankName: 'Silver 1', score: 11203, baselineRecordedAt: minutesAgo(2000), discordUserID: '' },
    { id: 'p3', game: 'theFinals', gameDisplayName: 'THE FINALS', provider: 'finalsID', providerDisplayName: 'Finals ID', playerID: 'maximillian#5331', displayName: 'maximillian', destinationChannelID: 't100', destinationChannelName: 'general', isEnabled: true, supportsRankedScore: true, season: null, rankName: null, score: null, baselineRecordedAt: null, rankUnavailable: 'Rank hidden', discordUserID: '' }
  ],
  history: [
    { id: 'h1', timestamp: minutesAgo(300), kind: 'announcement', title: 'Rank update posted', detail: 'sam climbed to Gold 2 (+420)' },
    { id: 'h2', timestamp: '2026-09-30T10:30:29Z', kind: 'sessionEnded', title: 'Play session posted', detail: 'jonwatso · 2h 6m · 6 matches, 1 win · 67 kills' },
    { id: 'h3', timestamp: '2026-09-29T09:03:10Z', kind: 'announcement', title: 'Rank update posted', detail: 'jonwatso dropped to 28,160 SR (−674)' }
  ],
  isPollingRuntime: false,
  checkHour: 9, timeZoneIdentifier: 'Pacific/Auckland', linkedPlayerCount: 2,
  sessionMinimumMinutes: 5, sessionGraceMinutes: 3, isFailoverManagedNode: false,
  // Mirrors AdminWebGameTrackerCatalog built from GameID / GameProviderCatalog.
  catalog: {
    games: [{ id: 'theFinals', displayName: 'THE FINALS', symbolName: 'scope', scoreUnit: 'SR' }],
    providers: [{
      id: 'finalsID', displayName: 'finals.id', supportedGames: ['theFinals'], isConfigured: true,
      capabilities: ['rankedScore', 'rankTier', 'latestSession', 'matchHistory'], playerIDHint: 'name#1234',
      badgeGame: 'theFinals', clubGame: 'theFinals', supportsTeamCredential: true, hasTeamCredential: false,
      credentialLabel: 'API Token', hasCredential: true, credentialHint: 'a4f2', credentialUpdatedAt: new Date(Date.now() - 3 * 86400000).toISOString(), issue: null,
      metrics: [
        ['rankedScore', 'Ranked Score', true], ['rankTier', 'Rank', true], ['leaderboardPosition', 'Leaderboard', true], ['kills', 'Kills', false], ['deaths', 'Deaths', false],
        ['assists', 'Assists', false], ['killDeathRatio', 'K/D', true], ['damage', 'Damage', false],
        ['matchesPlayed', 'Matches', false], ['wins', 'Wins', false], ['winRate', 'Win Rate', true]
      ].map(([id, displayName, canTrigger]) => ({ id, displayName, canTrigger }))
    }]
  },
  channels: textChannels.map(c => ({ id: c.id, name: `Swift Lounge · #${c.name}` })),
  members: [
    { id: '412378964087275541', name: 'jonwatso', username: null },
    { id: '280129381292318720', name: 'Sam', username: 'samthegreat' },
    { id: '280129381292318721', name: 'Alex', username: null },
    { id: '280129381292318722', name: 'Jordan', username: 'jordan_ttv' }
  ]
};

const mediaItem = (i, game) => ({
  id: `m${i}`, nodeName: 'Preview Mac', sourceName: 'Clips', gameName: game, fileName: `${game.replace(/\W/g, '')}-${i}.mp4`,
  relativePath: `Clips/${game}/${i}.mp4`, fileExtension: 'mp4', sizeBytes: 48_000_000 + i * 1_000_000,
  modifiedAt: minutesAgo([20, 140, 1500, 1620, 4400, 9000][i - 1] ?? i * 90), thumbnailURL: '', streamURL: `/api/media/stream?id=m${i}`
});
const media = {
  generatedAt: new Date().toISOString(),
  sources: [{ id: 'clips', nodeName: 'Preview Mac', sourceName: 'Clips', itemCount: 11 }],
  items: [
    ...[1, 2, 3, 4, 5, 6].map(i => mediaItem(i, i % 2 ? 'THE FINALS' : 'Minecraft')),
    ...[[7, 'Apex Legends', 2900], [8, 'Apex Legends', 3100], [9, 'Helldivers 2', 5800], [10, 'Counter-Strike 2', 12000], [11, 'Helldivers 2', 7300]]
      .map(([i, game, mins]) => ({ ...mediaItem(i, game), modifiedAt: minutesAgo(mins) }))
  ].sort((a, b) => new Date(b.modifiedAt).getTime() - new Date(a.modifiedAt).getTime()),
  games: ['Apex Legends', 'Counter-Strike 2', 'Helldivers 2', 'Minecraft', 'THE FINALS'], selectedSourceID: null, selectedDateRange: 'all', selectedGame: null,
  page: 1, pageSize: 24, totalItems: 11, totalPages: 1
};
const mediaExports = {
  jobs: [
    { id: 'j1', kind: 'clip', status: 'finished', createdAt: minutesAgo(30), finishedAt: minutesAgo(29), outputFileName: 'Final_round_clutch.mp4', nodeName: 'Preview Mac' },
    { id: 'j2', kind: 'multiview', status: 'failed', createdAt: minutesAgo(200), message: 'Second recording is shorter than the selected window.', nodeName: 'Preview Mac' }
  ]
};

// Mirrors AdminWebActivityPayload (ActivityFeed in the app), newest first.
const activityEntry = (i, mins, kind, level, category, title, detail = null) =>
  ({ id: `a${i}`, time: minutesAgo(mins), kind, level, category, title, detail });
const activity = (() => {
  const entries = [
    activityEntry(1, 1, 'command', 'ok', 'command', '/announce join', 'jonwatso · Swift Lounge · #general'),
    activityEntry(2, 3, 'audit', 'ok', 'audit', '[Web Auth] Logged in', 'jonwatso (412378964087275541)'),
    activityEntry(3, 4, 'audit', 'info', 'audit', '[Web Config] Updated sign-in access', 'jonwatso · Only 2 listed people'),
    activityEntry(4, 4, 'audit', 'warning', 'audit', '[Web Auth] Signed out', 'Sam (280129381292318720) · Removed from the access list'),
    activityEntry(5, 9, 'system', 'info', 'voice', 'Voice: jonwatso joined General Voice'),
    activityEntry(6, 12, 'command', 'error', 'command', '/image a cat in a spacesuit', 'Alex · Swift Lounge · #general'),
    activityEntry(7, 20, 'system', 'ok', 'patchy', 'Patchy: NVIDIA driver 581.42 posted to #announcements'),
    activityEntry(8, 41, 'system', 'warning', 'gateway', 'Discord gateway reconnecting after missed heartbeat'),
    activityEntry(9, 42, 'system', 'ok', 'gateway', 'Discord gateway connected (resumed session)'),
    activityEntry(10, 65, 'command', 'ok', 'command', '/rank', 'Sam · Swift Lounge · #game-chat'),
    activityEntry(11, 90, 'system', 'info', 'ai', 'Apple Intelligence replied to a DM from Jordan'),
    activityEntry(12, 1500, 'mesh', 'warning', 'mesh', 'SwiftMesh: standby node Studio Mac missed 2 heartbeats'),
    activityEntry(13, 1520, 'system', 'error', 'system', 'Sweep: missing Manage Messages permission in #general'),
    activityEntry(14, 1600, 'command', 'ok', 'command', '/timestamp tomorrow 8pm', 'jonwatso · Swift Lounge · #general')
  ];
  return { entries, totalCount: entries.length };
})();

// What /api/music/preview returns for the Dawn Beyond link: the payload
// AppModel.musicTrackPayload builds (real metadata, captured 2026-10-04).
const musicPreview = {
  embeds: [{
    title: 'Dawn Beyond',
    description: 'by **Embark Studios**\nTHE FINALS (S11 Original Soundtrack) - EP · 2026 · 2:10',
    color: 0xFA243C,
    author: { name: 'Shared from Apple Music' },
    url: 'https://music.apple.com/nz/album/dawn-beyond/6787450308?i=6787450309',
    image: { url: 'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/aa/69/86/aa6986d1-4d7e-4430-c2e7-0699bd1f21b5/artwork.jpg/600x600bb.jpg' }
  }],
  components: [{ type: 1, components: [
    { type: 2, style: 5, label: 'Apple Music', url: 'https://music.apple.com/nz/album/dawn-beyond/6787450308?i=6787450309' },
    { type: 2, style: 5, label: 'Spotify', url: 'https://open.spotify.com/search/Dawn%20Beyond%20Embark%20Studios' },
    { type: 2, style: 5, label: 'YouTube Music', url: 'https://music.youtube.com/search?q=Dawn%20Beyond%20Embark%20Studios' },
    { type: 2, style: 5, label: 'YouTube', url: 'https://www.youtube.com/results?search_query=Dawn%20Beyond%20Embark%20Studios' }
  ] }],
  allowed_mentions: { parse: [], replied_user: false }
};

module.exports = {
  musicPreview,
  updates,
  botPermissions,
  activity,
  announcer, me, overview, status, analytics, rewind, authOptions,
  access: {
    restrictToListedUsers: false,
    allowedUserIDs: ['412378964087275541', '280129381292318720'],
    members: [
      { id: '412378964087275541', name: 'jonwatso', username: null },
      { id: '280129381292318720', name: 'Sam', username: 'samthegreat' },
      { id: '280129381292318721', name: 'Alex', username: null },
      { id: '280129381292318722', name: 'Jordan', username: 'jordan_ttv' }
    ],
    localFallbackEnabled: true
  },
  config, commands, automations, automationRules, welcomeFlow, patchy, aibots, wikibridge, sweep, gametracker, gametrackerStylePreviews, media, mediaExports
};
