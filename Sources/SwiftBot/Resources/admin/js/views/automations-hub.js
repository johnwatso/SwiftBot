// Automations Hub view module: unified single-shell tab navigation
// (All | Rules | Moderation | Welcome Flow | Events), compact management summary,
// plain-English rule summaries, and keyboard-accessible segmented control.

let automationsHubMode = 'rules'; // 'all' | 'rules'
let automationsAllSearch = '';
let automationsAllType = 'all';

function automationPlainSummary(rule, data) {
  const trigger = automationTimingSummary(rule, data);
  const filters = (rule.filters || []).length;
  const steps = (rule.steps || []).map(autoStepSummary);
  const action = steps.length ? steps.join(' → ') : 'No steps';
  return filters ? `${trigger} → Check ${filters} condition${filters === 1 ? '' : 's'} → ${action}` : `${trigger} → ${action}`;
}

function syncAutomationsHubShell(activeTab) {
  const tabs = document.querySelectorAll('#automationsHubTabs .auto-hub-tab');
  tabs.forEach((tab) => {
    const isActive = tab.dataset.autoTab === activeTab;
    const key = tab.dataset.autoTab;
    const panel = document.getElementById(({ all: 'automationsAllPanel', rules: 'automationsRulesPanel' })[key] || key + 'View');
    tab.id = 'hub-' + key;
    tab.setAttribute('aria-controls', panel.id);
    panel.setAttribute('aria-labelledby', tab.id);
    panel.classList.toggle('hidden', !isActive);
    tab.classList.toggle('active', isActive);
    tab.setAttribute('aria-selected', String(isActive));
    tab.setAttribute('tabindex', isActive ? '0' : '-1');
  });

  const strip = document.getElementById('automationsHubTabs');
  bindChoiceKeys(strip);
  // Reveal the selected label within the strip without scrolling the page.
  const selected = strip.querySelector('[aria-selected=true]').getBoundingClientRect();
  const bounds = strip.getBoundingClientRect();
  strip.scrollLeft += Math.min(0, selected.left - bounds.left) + Math.max(0, selected.right - bounds.right);
  // Toggle contextual page actions in the stationary header slot without shifting height.
  document.getElementById('autoActionNewRule')?.classList.toggle('hidden', !(activeTab === 'all' || activeTab === 'rules'));
  document.getElementById('moderationRefresh')?.classList.toggle('hidden', activeTab !== 'moderation');
  document.getElementById('autoActionNewMod')?.classList.toggle('hidden', activeTab !== 'moderation');
  document.getElementById('eventsRefresh')?.classList.toggle('hidden', activeTab !== 'events');

  if (activeTab === 'all') {
    automationsHubMode = 'all';
    renderAutomationsAllTab();
  } else if (activeTab === 'rules') {
    automationsHubMode = 'rules';
    refreshRuleList('automation');
  }
}

async function renderAutomationsAllTab() {
  // Keep readNotice and its retry inside this tab, even for late responses.
  const panel = document.getElementById('automationsAllContent');
  if (!panel) return;
  if (!panel.children.length) panel.innerHTML = '<div role="status" class="placeholder">Loading automations…</div>';
  const reads = await Promise.allSettled([
    automationData.automation ? Promise.resolve() : loadAutomations('automation'),
    automationData.moderation ? Promise.resolve() : loadAutomations('moderation'),
    automationData.events ? Promise.resolve() : loadAutomations('events'),
    welcomeData ? Promise.resolve() : loadWelcomeFlow()
  ]);

  if (reads.some(read => read.status === 'rejected')) {
    if (reads.some(read => read.reason?.stale)) return;
    if (!panel.querySelector('#autoAllSearch')) panel.replaceChildren();
    readNotice(panel, 'all automations', { retry: renderAutomationsAllTab, stale: !!panel.children.length });
    return;
  }
  readNotice(panel);
  updateAutomationsAllTab();
}

function updateAutomationsAllTab() {
  const panel = document.getElementById('automationsAllContent');
  const focused = document.activeElement?.dataset.autoAllOpen;
  const rulesList = automationData.automation?.rules || [];
  const modList = automationData.moderation?.rules || [];
  const eventsList = automationData.events?.rules || [];

  const items = [];
  rulesList.forEach((r) => items.push({
    id: r.id, kind: 'rules', typeLabel: 'Rule', name: r.name || 'Untitled',
    enabled: !!r.enabled, icon: AUTO_TRIGGER_ICONS[r.trigger?.kind] || 'zap', color: '#f59e0b',
    summary: automationPlainSummary(r, automationData.automation),
    category: 'automation'
  }));
  modList.forEach((r) => items.push({
    id: r.id, kind: 'moderation', typeLabel: 'Moderation', name: r.name || 'Untitled',
    enabled: !!r.enabled, icon: AUTO_TRIGGER_ICONS[r.trigger?.kind] || 'shield', color: '#ef4444',
    summary: automationPlainSummary(r, automationData.moderation),
    category: 'moderation'
  }));
  WELCOME_TEMPLATES.forEach((t) => {
    const enabled = welcomeRuleEnabled(t.id);
    items.push({
      id: `welcome-${t.id}`, kind: 'welcome', typeLabel: 'Welcome Flow', name: t.title,
      enabled, icon: sfSymbolToLucide(t.symbol), color: AUTO_TEMPLATE_TINTS[t.tint] || '#30d158',
      summary: `${t.on === 'leave' ? 'Member leaves' : 'Member joins'} → ${enabled && typeof welcomeRuleSubtitle === 'function' ? welcomeRuleSubtitle(t.id) : t.subtitle}`,
      open: () => openWelcomeEditor(t.id)
    });
  });
  eventsList.forEach((r) => items.push({
    id: r.id, kind: 'events', typeLabel: 'Event', name: r.name || 'Event announcement',
    enabled: !!r.enabled, icon: 'calendar-days', color: '#0a84ff',
    summary: automationPlainSummary(r, automationData.events),
    category: 'events'
  }));

  const enabledCount = items.filter((i) => i.enabled).length;
  const disabledCount = items.length - enabledCount;

  // Derive last real activity timestamp strictly from authoritative backend data (never fabricate).
  const timestamps = [
    ...(automationData.moderation?.recentModeration || []).map((e) => e.time),
    ...(automationData.automation?.diagnostics || []).map((d) => d.updatedAt),
    ...(automationData.moderation?.diagnostics || []).map((d) => d.updatedAt),
    ...(automationData.events?.diagnostics || []).map((d) => d.updatedAt)
  ].filter(Boolean).map((t) => new Date(t).getTime()).filter((ms) => Number.isFinite(ms));
  const latestMs = timestamps.length ? Math.max(...timestamps) : null;
  const lastActivityTitle = latestMs ? formatShortDateTime(new Date(latestMs)) : 'No recent runs';
  const lastActivitySub = latestMs ? 'Latest recorded automation activity' : 'Runs appear after workflows execute';

  const typeCounts = [
    rulesList.length ? `${rulesList.length} ${rulesList.length === 1 ? 'rule' : 'rules'}` : null,
    modList.length ? `${modList.length} moderation` : null,
    `${WELCOME_TEMPLATES.length} welcome`,
    eventsList.length ? `${eventsList.length} ${eventsList.length === 1 ? 'event' : 'events'}` : null
  ].filter(Boolean).join(' · ');

  const q = automationsAllSearch.trim().toLowerCase();
  const filtered = items.filter((it) => {
    if (automationsAllType !== 'all' && it.kind !== automationsAllType) return false;
    if (!q) return true;
    return it.name.toLowerCase().includes(q) || it.summary.toLowerCase().includes(q) || it.typeLabel.toLowerCase().includes(q);
  });

  const header = `
    <div id="automationsAllTop" class="ub-status glass">
      ${ubStatusCell(`${enabledCount} of ${items.length} enabled`, `${disabledCount} disabled`, 'neutral')}
      ${ubStatusCell(`${items.length} total automations`, typeCounts)}
      ${ubStatusCell(escapeHTML(lastActivityTitle), lastActivitySub)}
    </div>
    <div class="page-filters">
      <label class="search-field"><i class="lucide" data-lucide="search"></i><input id="autoAllSearch" type="search" placeholder="Search all automations" aria-label="Search all automations" value="${escapeHTML(automationsAllSearch)}"></label>
      <select id="autoAllType" class="field-select" aria-label="Filter automation type">
        <option value="all" ${automationsAllType === 'all' ? 'selected' : ''}>All types (${items.length})</option>
        <option value="rules" ${automationsAllType === 'rules' ? 'selected' : ''}>Rules (${rulesList.length})</option>
        <option value="moderation" ${automationsAllType === 'moderation' ? 'selected' : ''}>Moderation (${modList.length})</option>
        <option value="welcome" ${automationsAllType === 'welcome' ? 'selected' : ''}>Welcome Flow (${WELCOME_TEMPLATES.length})</option>
        <option value="events" ${automationsAllType === 'events' ? 'selected' : ''}>Events (${eventsList.length})</option>
      </select>
    </div>
  `;
  const results = `<section class="ub-group">
      <div class="ub-group-head"><h2>All automations · ${filtered.length}${filtered.length !== items.length ? ` of ${items.length}` : ''}</h2></div>
      ${filtered.length ? `<div class="ub-list glass">${filtered.map(it => `
        <div class="ub-item${it.enabled ? '' : ' is-off'}">
          <button class="ub-item-main" type="button" data-auto-all-open="${escapeHTML(it.kind + '/' + it.id)}">
            <span class="ub-item-icon" style="--brand:${it.color};"><i class="lucide" data-lucide="${it.icon}"></i></span>
            <span class="ub-item-text">
              <span class="ub-item-title">${escapeHTML(it.name)} <span class="badge">${escapeHTML(it.typeLabel)}</span></span>
              <span class="ub-item-sub">${escapeHTML(it.summary)}</span>
            </span>
            <span class="badge">${it.enabled ? 'Enabled' : 'Disabled'}</span>
            <i class="lucide ub-item-chevron" data-lucide="chevron-right"></i>
          </button>
        </div>`).join('')}</div>`
      : `<div class="ub-empty glass"><div class="ub-empty-title">No matching automations</div><div class="ub-empty-sub">Try clearing your search or choosing another automation type.</div></div>`}
    </section>`;

  if (!panel.querySelector('#autoAllSearch')) {
    panel.innerHTML = header + results;
    panel.querySelector('#autoAllSearch').addEventListener('input', e => {
      automationsAllSearch = e.target.value;
      renderAutomationsAllTab();
    });
    panel.querySelector('#autoAllType').addEventListener('change', e => {
      automationsAllType = e.target.value;
      renderAutomationsAllTab();
    });
  } else {
    const template = document.createElement('template');
    template.innerHTML = header;
    panel.querySelector('#automationsAllTop').replaceWith(template.content.querySelector('#automationsAllTop'));
    panel.querySelector('#autoAllType').innerHTML = template.content.querySelector('#autoAllType').innerHTML;
    panel.querySelector('.ub-group').outerHTML = results;
  }
  panel.querySelectorAll('[data-auto-all-open]').forEach((btn) => {
    if (focused === btn.dataset.autoAllOpen) btn.focus({ preventScroll: true });
    btn.addEventListener('click', () => {
      const item = filtered.find(it => it.kind + '/' + it.id === btn.dataset.autoAllOpen);
      if (item?.open) return item.open();
      const rule = automationData[item.category]?.rules.find(r => r.id === item.id);
      if (rule) openAutomationEditor(structuredClone(rule), item.category, false);
    });
  });
  if (focused && document.activeElement === document.body) panel.querySelector('#autoAllSearch').focus({ preventScroll: true });
  refreshIcons();
}

document.addEventListener('click', (event) => {
  const tab = event.target.closest('.auto-hub-tab');
  if (!tab) return;
  selectView(tab.dataset.autoTab === 'all' ? 'automations/all' : tab.dataset.view);
});

function showEventAnnouncements() {
  if (automationData.events) renderAutomationsView('events');
  loadAutomations('events')
    .then(() => { if (currentView === 'events') renderAutomationsView('events'); })
    .catch(e => {
      if (e?.stale || currentView !== 'events') return;
      const msg = requestErrorText(e, 'Could not load events.');
      if (automationData.events) renderDiscordEvents(automationData.events, { staleError: msg });
      else setMessage(msg, 'error');
    });
}

// ===== Automations / Moderation =====================================

// Each category keeps its own snapshot when the user switches tabs.
const automationData = { automation: null, moderation: null, events: null };
let moderationRefreshTimer;

const AUTO_TRIGGER_LABELS = {
  userJoinedVoice: 'Someone joins voice',
  userLeftVoice: 'Someone leaves voice',
  userMovedVoice: 'Someone switches voice channels',
  messageCreated: 'A message is posted',
  memberJoined: 'A member joins the server',
  memberLeft: 'A member leaves the server',
  reactionAdded: 'Someone reacts',
  slashCommand: 'A slash command runs',
  mediaAdded: 'Media is added',
  schedule: 'A scheduled time arrives',
  scheduledEvent: 'A Discord event announcement is due'
};
const AUTO_STEP_LABELS = {
  sendMessage: 'Send a message',
  modifyMember: 'Modify the member',
  modifyMessage: 'Modify the message',
  log: 'Write to the log',
  webhook: 'Call a webhook',
  delay: 'Wait',
  aiTransform: 'Transform with Apple Intelligence',
  branch: 'If', otherwise: 'Otherwise', endBranch: 'End If',
  incrementCounter: 'Remember an occurrence', resetCounter: 'Reset a counter'
};
const AUTO_MEMBER_OPS = {
  addRole: 'Add role',
  removeRole: 'Remove role',
  timeout: 'Timeout',
  removeTimeout: 'Remove timeout',
  kick: 'Kick',
  ban: 'Ban',
  moveVoice: 'Move voice'
};
const AUTO_FILTER_LABELS = {
  inChannel: 'In a channel',
  directMessage: 'Where (DM vs channel)',
  userIsOneOf: 'User is one of',
  userHasAnyRole: 'User has any of these roles',
  userHasAllRoles: 'User has all of these roles',
  userHasNoneOfRoles: 'User has none of these roles',
  messageContains: 'Message contains',
  messageContainsAny: 'Message contains any of',
  messageEquals: 'Message is exactly',
  messageDoesNotContain: 'Message does NOT contain',
  messageMatchesRegex: 'Message matches regex',
  messageIsReply: 'Message is a reply',
  fromBot: 'Posted by bot / person',
  minVoiceDurationSeconds: 'Voice duration ≥',
  reactionEmoji: 'Reaction emoji',
  mediaSource: 'Media source',
  messageContainsSpamLink: 'Contains a spam link',
  messageCapsPercentage: 'Caps percentage ≥',
  messageMentionsCount: 'Mentions ≥',
  counterAtLeast: 'Remembered occurrences ≥', counterBelow: 'Remembered occurrences <'
};
const AUTO_FILTER_MENU = {
  messageCreated: ['inChannel', 'directMessage', 'messageContains', 'messageContainsAny',
                   'messageEquals', 'messageDoesNotContain', 'messageMatchesRegex',
                   'messageIsReply', 'fromBot', 'userIsOneOf',
                   'userHasAnyRole', 'userHasAllRoles', 'userHasNoneOfRoles',
                   'messageContainsSpamLink', 'messageCapsPercentage', 'messageMentionsCount'],
  userJoinedVoice: ['inChannel', 'minVoiceDurationSeconds', 'userIsOneOf',
                    'userHasAnyRole', 'userHasAllRoles', 'userHasNoneOfRoles'],
  userLeftVoice:  ['inChannel', 'minVoiceDurationSeconds', 'userIsOneOf',
                   'userHasAnyRole', 'userHasAllRoles', 'userHasNoneOfRoles'],
  userMovedVoice: ['inChannel', 'minVoiceDurationSeconds', 'userIsOneOf',
                   'userHasAnyRole', 'userHasAllRoles', 'userHasNoneOfRoles'],
  memberJoined:   ['userIsOneOf'],
  memberLeft:     ['userIsOneOf'],
  reactionAdded:  ['inChannel', 'reactionEmoji', 'userHasAnyRole', 'userHasNoneOfRoles'],
  slashCommand:   ['inChannel', 'userIsOneOf', 'userHasAnyRole'],
  mediaAdded:     ['mediaSource']
};

function autoNewID() {
  if (window.crypto && crypto.randomUUID) return crypto.randomUUID();
  // randomUUID only exists in secure contexts (https/localhost); the
  // WebUI is often served over plain http on a LAN address. Build an
  // RFC 4122 v4 UUID by hand so Swift's UUID decoding still accepts it.
  const bytes = new Uint8Array(16);
  crypto.getRandomValues(bytes);
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  const hex = [...bytes].map(b => b.toString(16).padStart(2, '0')).join('');
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}

function autoBlankFilter(kind) {
  const f = { id: autoNewID(), kind };
  switch (kind) {
    case 'inChannel':                f.channelIds = []; break;
    case 'directMessage':            f.boolValue = true; break;
    case 'userIsOneOf':              f.userIds = []; break;
    case 'userHasAnyRole':
    case 'userHasAllRoles':
    case 'userHasNoneOfRoles':       f.roleIds = []; break;
    case 'messageContains':
    case 'messageEquals':
    case 'messageDoesNotContain':
    case 'messageMatchesRegex':
    case 'reactionEmoji':
    case 'mediaSource':              f.text = ''; break;
    case 'messageContainsAny':       f.textValues = []; break;
    case 'messageIsReply':           f.boolValue = true; break;
    case 'fromBot':                  f.boolValue = false; break;
    case 'minVoiceDurationSeconds':  f.intValue = 60; break;
    case 'messageCapsPercentage':    f.intValue = 70; break;
    case 'messageMentionsCount':     f.intValue = 3; break;
  }
  return f;
}

function autoBlankRule(category) {
  const isMod = category === 'moderation';
  return {
    id: autoNewID(),
    name: isMod ? 'New moderation rule' : 'New automation',
    enabled: true,
    category,
    trigger: { kind: 'messageCreated' },
    filterLogic: 'all',
    filters: [],
    steps: [isMod
      ? { id: autoNewID(), kind: 'modifyMessage', messageOp: 'delete' }
      : { id: autoNewID(), kind: 'sendMessage', sendTarget: 'replyToTrigger', content: '' }]
  };
}

async function loadAutomations(category) {
  const data = await SwiftBotAPI.getJSON(`/api/automations?category=${encodeURIComponent(category)}`, {
    channel: `automations:${category}`,
    fallbackError: 'Automations unavailable'
  });
  automationData[category] = data;
  return data;
}

async function refreshRuleList(category) {
  const host = document.getElementById(currentRoute() === 'automations/all'
    ? 'automationsAllContent' : category === 'automation' ? 'automationsRules' : category + 'Rules');
  if (automationData[category]) renderAutomationsView(category);
  readNotice(host, 'rules');
  try {
    await loadAutomations(category);
    readNotice(host);
    renderAutomationsView(category);
  } catch (error) {
    if (!error.stale) readNotice(host, 'rules', {
      stale: !!automationData[category], retry: () => refreshRuleList(category)
    });
    return false;
  }
}

function renderAutomationsView(category) {
  const data = automationData[category];
  if (!data) return;
  if (category === 'automation') renderRulesOverview(data);
  renderAutomationRules(category, data.rules, data.templates);
  renderAutomationHistory(category, data);
  if (category === 'events') renderDiscordEvents(data);
  if (category === 'moderation') renderModerationOverview(data);
  if (currentRoute() === 'automations/all') updateAutomationsAllTab();
  refreshIcons();
}

// Filtered-empty is not "nothing configured": say how much is hidden and
// offer the reset in place (audit H6 / Empty state contract).
function filteredEmptyHTML(total, noun) {
  return `<div class="ub-empty glass"><div class="ub-empty-title">No ${noun} match</div>
    <div class="ub-empty-sub">${total} ${total === 1 ? noun.replace(/s$/, '') : noun} hidden by your search or filter.</div>
    <div class="ub-empty-actions"><button class="tertiary-action" type="button" data-clear-filters>Clear search and filter</button></div></div>`;
}

function rulesMatching(rules) {
  const query = (document.getElementById('rulesSearch')?.value || '').trim().toLowerCase();
  const state = document.getElementById('rulesRuleState')?.value || 'all';
  return (rules || []).filter(rule =>
    (state === 'all' || (state === 'on' ? rule.enabled : !rule.enabled)) &&
    (!query || `${rule.name} ${(rule.steps || []).map(autoStepSummary).join(' ')} ${(rule.filters || []).map(f => AUTO_FILTER_LABELS[f.kind] || f.kind).join(' ')}`.toLowerCase().includes(query)));
}

function renderRulesOverview(data) {
  const top = document.getElementById('rulesTop');
  if (!top) return;
  const rules = data.rules || [];
  const enabled = rules.filter(r => r.enabled);
  const runs = automationRuns(data);
  const latest = Math.max(0, ...runs.map(r => Date.parse(r.updatedAt) || 0));
  top.innerHTML =
    ubStatusCell(`${enabled.length} of ${rules.length} enabled`, '', enabled.length ? 'healthy' : 'neutral') +
    ubStatusCell(latest ? 'Last run ' + escapeHTML(relativeTime(new Date(latest))) : 'No runs yet');
  const refreshRules = () => { renderAutomationRules('automation', rules, data.templates); refreshIcons(); };
  const search = document.getElementById('rulesSearch');
  const state = document.getElementById('rulesRuleState');
  if (search) search.oninput = refreshRules;
  if (state) state.onchange = refreshRules;
}

function autoStepSummary(step) {
  if (step.kind === 'modifyMember') {
    const label = AUTO_MEMBER_OPS[step.memberOp] || 'Modify the member';
    return step.memberOp === 'timeout' ? `${label} (${step.timeoutSeconds ?? 60}s)` : label;
  }
  if (step.kind === 'modifyMessage') return step.messageOp === 'react' ? 'React to message' : 'Delete message';
  if (step.kind === 'sendMessage' && step.sendTarget === 'directMessage') return 'DM the user';
  return AUTO_STEP_LABELS[step.kind] || step.kind;
}

function moderationRulesMatching(rules) {
  const query = (document.getElementById('moderationSearch')?.value || '').trim().toLowerCase();
  const state = document.getElementById('moderationRuleState')?.value || 'all';
  return (rules || []).filter(rule =>
    (state === 'all' || (state === 'on' ? rule.enabled : !rule.enabled)) &&
    (!query || `${rule.name} ${(rule.steps || []).map(autoStepSummary).join(' ')} ${(rule.filters || []).map(f => AUTO_FILTER_LABELS[f.kind] || f.kind).join(' ')}`.toLowerCase().includes(query)));
}

function renderModerationOverview(data) {
  if (SwiftBotLifecycle.getActiveView() === 'moderation') {
    SwiftBotLifecycle.cancelViewTimer('moderation', moderationRefreshTimer);
    moderationRefreshTimer = SwiftBotLifecycle.setViewTimeout('moderation', async () => {
      if (document.hidden) { renderModerationOverview(data); return; }
      try {
        await loadAutomations('moderation');
        if (currentView === 'moderation') renderAutomationsView('moderation');
      } catch (error) {
        if (!error.stale && currentView === 'moderation') renderModerationOverview(data);
      }
    }, 15000);
  }
  const rules = data.rules || [];
  const enabled = rules.filter(rule => rule.enabled);
  const recent = data.recentModeration || [];
  document.getElementById('moderationTop').innerHTML =
    ubStatusCell(`${enabled.length} of ${rules.length} rules on`, enabled.length ? 'Moderation runs before other automations' : 'No moderation rules are enforcing', enabled.length ? 'healthy' : 'neutral') +
    ubStatusCell(`${enabled.filter(r => r.steps?.some(s => s.kind === 'modifyMember' && ['timeout', 'kick', 'ban'].includes(s.memberOp))).length} with member enforcement`, 'Timeout, kick or ban') +
    ubStatusCell(`${recent.length} recent events`, 'Latest saved moderation activity');
  const refreshRules = () => { renderAutomationRules('moderation', rules, data.templates); refreshIcons(); };
  document.getElementById('moderationSearch').oninput = refreshRules;
  document.getElementById('moderationRuleState').onchange = refreshRules;
  document.getElementById('moderationRefresh').onclick = async (event) => {
    const button = event.currentTarget;
    button.disabled = true;
    try { await loadAutomations('moderation'); renderAutomationsView('moderation'); }
    catch (error) { setMessage(error.message || 'Could not refresh moderation.', 'error'); }
    finally { button.disabled = false; }
  };
  document.getElementById('moderationActivity').innerHTML = `
    <section class="ub-group">
      <div class="ub-group-head"><h2>Recent moderation activity</h2></div>
      ${recent.length ? `<div class="ub-list glass">${recent.map(entry => `
        <div class="ub-item activity-row is-${escapeHTML(entry.level)}">
          <span class="ub-item-icon" style="--brand:var(--status-${entry.level === 'error' ? 'failed' : (entry.level === 'warning' ? 'degraded' : 'healthy')});"><i class="lucide" data-lucide="${entry.level === 'error' ? 'circle-alert' : (entry.level === 'warning' ? 'alert-triangle' : 'shield-check')}"></i></span>
          <span class="ub-item-text"><span class="ub-item-title">${escapeHTML(entry.action)}</span>
            <span class="ub-item-sub">${escapeHTML(entry.actor)}${entry.detail ? ` · ${escapeHTML(entry.detail)}` : ''}</span></span>
          <span class="ub-item-time" title="${escapeHTML(formatTime(entry.time))}">${escapeHTML(formatShortDateTime(entry.time))}</span>
        </div>`).join('')}</div>` : `<div class="ub-empty glass"><div class="ub-empty-title">No moderation activity yet</div><div class="ub-empty-sub">Enforcement actions and failed rule runs appear here after they happen.</div></div>`}
    </section>`;
}

const AUTO_TRIGGER_ICONS = {
  userJoinedVoice: 'mic', userLeftVoice: 'mic-off', userMovedVoice: 'shuffle',
  messageCreated: 'message-square', memberJoined: 'user-plus', memberLeft: 'user-minus',
  reactionAdded: 'smile-plus', slashCommand: 'slash', mediaAdded: 'film', schedule: 'clock', scheduledEvent: 'calendar-days'
};
const AUTO_TEMPLATE_TINTS = { blue: '#3b82f6', green: '#22c55e', purple: '#a855f7', orange: '#f97316', red: '#ef4444', indigo: '#6366f1' };

// defaultSendTargetForTrigger / allowedSendTargetsForTrigger are provided by /js/utils.js.

function autoRuleFromTemplate(template, category) {
  const rule = JSON.parse(JSON.stringify(template.rule));
  rule.id = autoNewID();
  rule.category = category;
  rule.filters = (rule.filters || []).map(f => ({ ...f, id: autoNewID() }));
  rule.steps = (rule.steps || []).map(s => ({ ...s, id: autoNewID() }));
  return rule;
}

// Picker sections, keyed by what triggers the rule.
const AUTO_TEMPLATE_GROUPS = [
  { title: 'Voice', kinds: ['userJoinedVoice', 'userLeftVoice', 'userMovedVoice'] },
  { title: 'Messages', kinds: ['messageCreated'] },
  { title: 'Members', kinds: ['memberJoined', 'memberLeft'] },
  { title: 'Reactions & commands', kinds: ['reactionAdded', 'slashCommand'] },
  { title: 'Media', kinds: ['mediaAdded'] }
];

function autoTemplateGroupsHTML(templates) {
  const used = new Set();
  const sections = AUTO_TEMPLATE_GROUPS.map(group => {
    const items = (templates || []).filter(t => group.kinds.includes(t.rule?.trigger?.kind));
    items.forEach(t => used.add(t.id));
    return items.length ? `<div class="ub-tile-group-title">${group.title}</div><div class="ub-tile-grid">${autoTemplateTilesHTML(items)}</div>` : '';
  }).join('');
  const rest = (templates || []).filter(t => !used.has(t.id));
  return sections + (rest.length ? `<div class="ub-tile-group-title">Other</div><div class="ub-tile-grid">${autoTemplateTilesHTML(rest)}</div>` : '');
}

function autoTemplateTilesHTML(templates) {
  return (templates || []).map(t => {
    const colour = AUTO_TEMPLATE_TINTS[t.tint] || '#3b82f6';
    return `
      <button class="ub-tile" type="button" data-template-id="${escapeHTML(t.id)}">
        <span class="ub-item-icon" style="--brand:${colour};"><i class="lucide" data-lucide="${sfSymbolToLucide(t.symbol)}"></i></span>
        <span class="ub-tile-text">
          <span class="ub-tile-title">${escapeHTML(t.title)}</span>
          <span class="ub-tile-sub">${escapeHTML(t.subtitle)}</span>
        </span>
      </button>`;
  }).join('');
}

// Rules first. Templates appear inline only while there are no rules;
// otherwise they live behind New Rule.
function renderAutomationRules(category, rules, templates) {
  const root = document.getElementById(category === 'events' ? 'eventsRules' : (category === 'moderation' ? 'moderationRules' : 'automationsRules'));
  if (!root) return;
  const noun = category === 'events' ? 'announcement' : (category === 'moderation' ? 'moderation rule' : 'automation');
  rules = rules || [];

  const totalRules = rules.length;
  if (category === 'automation' && totalRules) {
    rules = rulesMatching(rules);
    if (!rules.length) {
      root.innerHTML = filteredEmptyHTML(totalRules, 'rules');
      root.querySelector('[data-clear-filters]').addEventListener('click', () => {
        document.getElementById('rulesSearch').value = '';
        document.getElementById('rulesRuleState').value = 'all';
        renderAutomationsView('automation');
        document.getElementById('rulesSearch').focus();
      });
      return;
    }
  }
  if (category === 'moderation' && totalRules) {
    rules = moderationRulesMatching(rules);
    if (!rules.length) {
      root.innerHTML = filteredEmptyHTML(totalRules, 'moderation rules');
      root.querySelector('[data-clear-filters]').addEventListener('click', () => {
        document.getElementById('moderationSearch').value = '';
        document.getElementById('moderationRuleState').value = 'all';
        renderAutomationsView('moderation');
        document.getElementById('moderationSearch').focus();
      });
      return;
    }
  }

  if (!rules.length) {
    if (category === 'events') {
      root.innerHTML = `
        <section class="ub-group page-section">
          <div class="ub-group-head"><h2>Announcements · 0</h2></div>
          <div class="ub-list glass"><div class="placeholder">No announcements scheduled yet. Choose a server event above to schedule one.</div></div>
        </section>`;
      return;
    }
    root.innerHTML = `
      <div class="ub-empty glass">
        <div class="ub-empty-title">No ${noun}s yet</div>
        <div class="ub-empty-sub">Start from a template, or use New Rule to build one or describe it in plain English.</div>
        ${templates?.length ? `<div class="ub-tile-grid">${autoTemplateTilesHTML(templates.slice(0, 6))}</div>` : ''}
        ${templates?.length > 6 ? `<div class="ub-empty-more">${templates.length - 6} more in <strong>New Rule</strong></div>` : ''}
      </div>`;
    root.querySelectorAll('[data-template-id]').forEach(tile => tile.addEventListener('click', () => {
      const template = templates.find(t => t.id === tile.dataset.templateId);
      if (template) openAutomationEditor(autoRuleFromTemplate(template, category), category, true);
    }));
    return;
  }

  const sectionTitle = category === 'events'
    ? `Announcements · ${rules.length}`
    : (category === 'moderation' ? `Moderation rules · ${rules.length}` : `Rules · ${rules.length}`);
  const ruleBadgeLabel = (rule) => {
    if (category === 'events') return 'Announcement';
    if (category === 'moderation') return 'Moderation';
    const k = rule.trigger?.kind || '';
    if (k.includes('Voice')) return 'Voice';
    if (k === 'messageCreated') return 'Message';
    if (k === 'schedule' || k === 'scheduledEvent') return 'Schedule';
    if (k === 'slashCommand') return 'Command';
    if (k === 'reactionAdded') return 'Reaction';
    if (k.includes('member')) return 'Member';
    return 'Rule';
  };
  root.innerHTML = `
    <section class="ub-group">
      <div class="ub-group-head"><h2>${sectionTitle}</h2></div>
      <div class="ub-list glass">
        ${rules.map(rule => {
          return `
            <div class="ub-item${rule.enabled ? '' : ' is-off'}" data-rule-id="${escapeHTML(rule.id)}">
              <button class="ub-item-main" type="button" data-rule-edit>
                <span class="ub-item-icon" style="--brand:${category === 'moderation' ? '#ef4444' : '#f59e0b'};"><i class="lucide" data-lucide="${AUTO_TRIGGER_ICONS[rule.trigger?.kind] || 'zap'}"></i></span>
                <span class="ub-item-text">
                  <span class="ub-item-title">${escapeHTML(rule.name || 'Untitled')} <span class="badge">${escapeHTML(ruleBadgeLabel(rule))}</span></span>
                  <span class="ub-item-sub">${escapeHTML(automationPlainSummary(rule, automationData[category]))}</span>
                </span>
                <i class="lucide ub-item-chevron" data-lucide="chevron-right"></i>
              </button>
              ${category === 'events' ? `<button class="mini-btn is-destructive" data-announcement-remove type="button" title="Remove announcement" aria-label="Remove ${escapeHTML(rule.name || 'announcement')}"><i class="lucide" data-lucide="trash-2"></i></button>` : `<label class="switch" title="${rule.enabled ? 'On' : 'Off'}">
                <input class="auto-rule-enabled" type="checkbox" ${rule.enabled ? 'checked' : ''} aria-label="Rule enabled">
                <span class="switch-track"><span class="switch-knob"></span></span>
              </label>`}
            </div>`;
        }).join('')}
      </div>
    </section>`;

  if (category === 'moderation') {
    root.insertAdjacentHTML('beforeend', `<details class="auto-template-disclosure glass"><summary><i class="lucide" data-lucide="sparkles"></i> Add a protection from a template</summary><div class="ub-tile-grid">${autoTemplateTilesHTML(templates || [])}</div></details>`);
    root.querySelectorAll('[data-template-id]').forEach(tile => tile.addEventListener('click', () => {
      const template = templates.find(t => t.id === tile.dataset.templateId);
      if (template) openAutomationEditor(autoRuleFromTemplate(template, category), category, true);
    }));
  }

  root.querySelectorAll('[data-rule-id]').forEach(row => {
    const ruleID = row.dataset.ruleId;
    const rule = rules.find(r => r.id === ruleID);
    row.querySelector('[data-rule-edit]')?.addEventListener('click', () => {
      if (rule) openAutomationEditor(JSON.parse(JSON.stringify(rule)), category, false);
    });
    row.querySelector('[data-announcement-remove]')?.addEventListener('click', () => confirmRemoveEventAnnouncement(rule));
    row.querySelector('.auto-rule-enabled')?.addEventListener('change', async () => {
      const toggle = row.querySelector('.auto-rule-enabled');
      if (toggle.checked && rule.steps?.some(s => s.kind === 'modifyMember' && s.memberOp === 'ban') && !(await confirmDialog({
        title: `Enable “${rule.name}”?`,
        message: 'Matching members will be banned. Review its conditions and use Simulate first.',
        confirmLabel: 'Enable',
        destructive: true
      }))) {
        toggle.checked = false;
        return;
      }
      toggle.disabled = true;
      try {
        await postJSON('/api/automations/toggle', { id: ruleID });
        await loadAutomations(category);
        renderAutomationsView(category);
      } catch (error) {
        toggle.checked = !!rule.enabled;
        setMessage(error.message || 'Could not update the rule.', 'error');
      } finally { toggle.disabled = false; }
    });
  });
}

function confirmRemoveEventAnnouncement(rule) {
  confirmDestructive('Remove announcement?', `This cancels the scheduled announcement “${escapeHTML(rule.name)}”.`, 'Remove', async () => {
    await postJSON('/api/automations/delete', { id: rule.id });
    automationData.events.rules = automationData.events.rules.filter(item => item.id !== rule.id);
    await refreshRuleList('events');
  });
}

// New Rule: blank, describe it to Apple Intelligence, or a template.
function openAutomationNewRule(category) {
  const templates = automationData[category]?.templates || [];
  const isMod = category === 'moderation';
  const placeholder = isMod ? 'e.g. Delete messages containing spam.com' : "e.g. When someone says they're tired, react with 😴";
  showModal(isMod ? 'New moderation rule' : 'New automation', `
    <div class="automation-editor-section">
      <h3><i class="lucide" data-lucide="sparkles"></i> Describe it</h3>
      <div class="auto-draft">
        <textarea id="autoDraftPrompt" class="field-input" rows="2" placeholder="${escapeHTML(placeholder)}"></textarea>
        <button id="autoDraftSubmit" class="primary-action" type="button" disabled><i class="lucide" data-lucide="wand-sparkles"></i> Draft with AI</button>
      </div>
      <div id="autoDraftStatus" class="ub-help"></div>
    </div>
    <div class="automation-editor-section">
      <h3><i class="lucide" data-lucide="layout-grid"></i> Or start from</h3>
      <div class="ub-tile-grid">
        <button class="ub-tile" type="button" data-blank-rule>
          <span class="ub-item-icon" style="--brand:#8e8e93;"><i class="lucide" data-lucide="plus"></i></span>
          <span class="ub-tile-text"><span class="ub-tile-title">Blank rule</span><span class="ub-tile-sub">Build it step by step</span></span>
        </button>
      </div>
      ${autoTemplateGroupsHTML(templates)}
    </div>
  `, '<button class="secondary-action" type="button" data-action="hideModal">Cancel</button>', { wide: true });

  const prompt = document.getElementById('autoDraftPrompt');
  const submit = document.getElementById('autoDraftSubmit');
  const status = document.getElementById('autoDraftStatus');
  prompt.addEventListener('input', () => { submit.disabled = !prompt.value.trim(); });
  submit.addEventListener('click', async () => {
    const text = prompt.value.trim();
    if (!text) return;
    submit.disabled = true;
    status.textContent = 'Drafting…';
    try {
      const payload = await postJSON('/api/automations/draft', { prompt: text, category });
      if (!payload?.rule) {
        status.textContent = payload?.error || payload?.unavailableReason || 'Could not draft a rule.';
        submit.disabled = false;
        return;
      }
      openAutomationEditor(payload.rule, category, true);
    } catch (error) {
      status.textContent = error.message || 'Could not draft a rule.';
      submit.disabled = false;
    }
  });
  document.querySelector('[data-blank-rule]')?.addEventListener('click', () => openAutomationEditor(autoBlankRule(category), category, true));
  document.querySelectorAll('#modalBody [data-template-id]').forEach(tile => tile.addEventListener('click', () => {
    const template = templates.find(t => t.id === tile.dataset.templateId);
    if (template) openAutomationEditor(autoRuleFromTemplate(template, category), category, true);
  }));
  refreshIcons();
  prompt.focus();
}

// ----- Editor modal --------------------------------------------------

let automationEditorState = { rule: null, category: 'automation', isNew: false };

function openAutomationEditor(rule, category, isNew) {
  if (category === 'events') rule.enabled = true;
  automationEditorState = { rule, category, isNew };
  const titleText = category === 'events' ? 'Event announcement' : (category === 'moderation' ? 'Moderation Rule' : 'Automation');
  const title = (isNew ? 'New ' : 'Edit ') + titleText;
  // The simulator sits outside the editor body, which re-renders on every
  // edit, so its sample values survive changes to the rule.
  showModal(title, '<div id="automationEditorBody"></div><div id="automationSimulator"></div>', `
    <div class="modal-footer-start">
      <button id="automationEditorValidate" class="secondary-action" type="button"><i class="lucide" data-lucide="check-circle-2"></i> Check</button>
      <button id="automationEditorSimulate" class="secondary-action" type="button"><i class="lucide" data-lucide="play"></i> Simulate</button>
      ${isNew ? '' : '<button id="automationEditorDelete" class="secondary-action is-destructive" type="button"><i class="lucide" data-lucide="trash-2"></i> Delete</button>'}
      <span id="automationValidationFeedback" class="auto-validation"></span>
    </div>
    <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
    <button id="automationEditorSave" class="primary-action" type="button">${isNew ? 'Create' : 'Save'}</button>
  `, { wide: true });
  renderAutomationEditorBody();
  document.getElementById('automationEditorSave')?.addEventListener('click', saveAutomationFromEditor);
  document.getElementById('automationEditorSimulate')?.addEventListener('click', openAutomationSimulator);
  bindEditorDelete('automationEditorDelete', { title: `Delete “${rule.name || 'this rule'}”?`, message: 'This can’t be undone.' },
    () => postJSON('/api/automations/delete', { id: rule.id }), () => {
      const data = automationData[category];
      data.rules = data.rules.filter(item => item.id !== rule.id);
      return refreshRuleList(category);
    });
  document.getElementById('automationEditorValidate')?.addEventListener('click', async () => {
    const feedback = document.getElementById('automationValidationFeedback');
    const btn = document.getElementById('automationEditorValidate');
    if (!feedback) return;
    feedback.innerHTML = '<span class="auto-checking">Checking...</span>';
    if (btn) btn.disabled = true;
    try {
      const r = automationEditorState.rule;
      r.category = automationEditorState.category;
      const payload = await postJSON('/api/automations/validate', { rule: r });
      if (payload.error) {
        feedback.innerHTML = `<span class="inline-result is-error"><i class="lucide" data-lucide="alert-circle"></i> ${escapeHTML(payload.message || 'Validation failed')}</span>`;
      } else {
        feedback.innerHTML = `<span class="inline-result is-ok"><i class="lucide" data-lucide="check-circle"></i> Valid</span>`;
      }
      refreshIcons();
    } catch (e) {
      feedback.innerHTML = `<span class="inline-result is-error"><i class="lucide" data-lucide="alert-circle"></i> ${escapeHTML(e.message || 'Validation could not run')}</span>`;
      refreshIcons();
    } finally {
      if (btn) btn.disabled = false;
    }
  });
}

// Dry run: the Mac checks the rule against a sample event and reports
// what each condition and step would do. Nothing is sent to Discord.
function openAutomationSimulator() {
  const host = document.getElementById('automationSimulator');
  if (!host) return;
  if (host.childElementCount) {
    host.scrollIntoView({ behavior: prefersReducedMotion() ? 'instant' : 'smooth', block: 'start' });
    return;
  }
  const ctx = automationData[automationEditorState.category]?.serverContext || { textChannels: [], voiceChannels: [] };
  host.innerHTML = `
    <div class="automation-editor-section">
      <h3><i class="lucide" data-lucide="play-circle"></i> Simulate</h3>
      <p class="ub-help">Tests the rule as it is now, saved or not, against a sample event. Nothing is sent to Discord. Leave a field blank to use a value that suits the rule.</p>
      <div class="automation-editor-row"><label>Username</label><input id="simUsername" class="field-input" placeholder="From the rule"></div>
      <div class="automation-editor-row"><label>Channel</label><select id="simChannel" class="field-select" data-channel-picker>
        <option value="">From the rule</option>
        ${ctx.textChannels.map(c => `<option value="${escapeHTML(c.id)}">#${escapeHTML(c.name)}</option>`).join('')}
        ${(ctx.voiceChannels || []).map(c => `<option value="${escapeHTML(c.id)}">🔊 ${escapeHTML(c.name)}</option>`).join('')}
      </select></div>
      <div class="automation-editor-row"><label>Message</label><textarea id="simMessage" class="field-input" rows="2" placeholder="From the rule (message triggers)"></textarea></div>
      <div class="automation-editor-row"><label>Time in voice (seconds)</label><input id="simDuration" type="number" min="0" class="field-input" placeholder="From the rule (leave and move triggers)"></div>
      <div class="section-actions simulation-actions">
        <button id="simRun" class="primary-action" type="button"><i class="lucide" data-lucide="play"></i> Run simulation</button>
      </div>
      <div id="simResult" role="status" aria-live="polite"></div>
    </div>`;
  refreshIcons();
  host.scrollIntoView({ behavior: prefersReducedMotion() ? 'instant' : 'smooth', block: 'start' });
  document.getElementById('simRun').addEventListener('click', runAutomationSimulation);
}

async function runAutomationSimulation() {
  const button = document.getElementById('simRun');
  const out = document.getElementById('simResult');
  if (!button || !out) return;
  button.disabled = true;
  out.innerHTML = '<div class="placeholder">Simulating…</div>';
  const duration = document.getElementById('simDuration').value;
  const rule = { ...automationEditorState.rule, category: automationEditorState.category };
  try {
    const payload = await postJSON('/api/automations/simulate', {
      rule,
      input: {
        username: document.getElementById('simUsername').value.trim(),
        channelId: document.getElementById('simChannel').value,
        messageContent: document.getElementById('simMessage').value,
        ...(duration === '' ? {} : { voiceDurationSeconds: Number(duration) })
      }
    });
    out.innerHTML = automationSimulationHTML(payload, rule);
  } catch (error) {
    out.innerHTML = `<div class="ac-note"><i class="lucide" data-lucide="triangle-alert"></i> ${escapeHTML(requestErrorText(error, 'Couldn’t run the simulation.'))}</div>`;
  } finally {
    button.disabled = false;
    applyBrokenImageFallbacks(out);
    refreshIcons();
  }
}

function automationSimulationHTML(payload, rule) {
  const r = payload.result;
  const ran = r.triggerMatched && r.filtersMatched;
  const line = (ok, title, detail) => `
    <div class="ub-row">
      <span class="ub-item-icon" style="--brand:var(--status-${ok ? 'healthy' : 'neutral'});"><i class="lucide" data-lucide="${ok ? 'check' : 'x'}"></i></span>
      <div class="ub-row-text"><div class="ub-row-title">${escapeHTML(title)}</div>${detail ? `<div class="ub-row-desc ub-preserve-lines">${escapeHTML(detail)}</div>` : ''}</div>
    </div>`;
  const coolingDown = (r.diagnostics||[]).some(d=>d.startsWith('Cooldown:')&&!d.includes('ready'));
  const summary = coolingDown ? 'The cooldown is still active, so no steps would run.' : !r.triggerMatched ? 'The trigger didn’t match this sample event, so nothing would run.'
    : (!r.filtersMatched ? 'The conditions didn’t match, so no steps would run.' : 'The rule would run.');
  const input = payload.input;
  const ctx = automationData[automationEditorState.category]?.serverContext || {};
  const channel = [...(ctx.textChannels || []), ...(ctx.voiceChannels || [])].find(c => c.id === input.channelId);
  const where = channel ? channel.name : (input.channelId === 'chan-123' ? 'a sample channel' : input.channelId);
  const saying = ['messageCreated', 'reactionAdded', 'slashCommand'].includes(rule.trigger.kind) && input.messageContent
    ? ` saying “${escapeHTML(input.messageContent)}”` : '';
  return `
    ${ubStatusCell(escapeHTML(ran ? 'Would run' : 'Wouldn’t run'), escapeHTML(summary), ran ? 'healthy' : 'warning')}
    <p class="ub-help">Tested as ${escapeHTML(input.username)} in ${escapeHTML(where)}${saying}.</p>
    <div class="ub-group-card glass">
      ${line(r.triggerMatched, `When: ${AUTO_TRIGGER_LABELS[rule.trigger.kind] || rule.trigger.kind}`, r.triggerMatched ? 'Matched' : 'Didn’t match')}
      ${(r.diagnostics||[]).map(d=>`<p class="ub-help">${escapeHTML(d)}</p>`).join('')}
      ${r.filterTraces.map(f => line(f.matched, `If: ${AUTO_FILTER_LABELS[f.kind] || f.kind}`, f.detail)).join('')}
      ${r.stepTraces.map((t, i) => line(t.executed, `${i + 1}. ${AUTO_STEP_LABELS[t.kind] || t.kind}`, t.detail)).join('')}
    </div>`;
}

async function saveAutomationFromEditor() {
  const { rule, category } = automationEditorState;
  if (!rule.name?.trim()) return editorFeedback('Give the rule a name.', document.getElementById('autoName'));
  if (!rule.steps?.length) return editorFeedback('Add at least one step.', document.getElementById('autoAddStep'));
  if (rule.enabled && rule.steps.some(s => s.kind === 'modifyMember' && s.memberOp === 'ban') && !(await confirmDialog({
    title: `Save “${rule.name}” with bans enabled?`,
    message: 'Every member matching its conditions will be banned.',
    confirmLabel: 'Save',
    destructive: true
  }))) return;
  rule.category = category;
  const saveButton = document.getElementById('automationEditorSave');
  const isNew = automationEditorState.isNew;
  const saved = await commitEditor(saveButton, () => postJSON('/api/automations/upsert', { rule }), () => {
    // The accepted draft must be safe to reopen even while the GET is pending.
    const rules = automationData[category].rules;
    const index = rules.findIndex(item => item.id === rule.id);
    rules[index < 0 ? rules.length : index] = structuredClone(rule);
    return refreshRuleList(category);
  });
  if (saved && isNew) offerAnnouncerFollowUps(rule, category).catch(() => {});
}

// Join/leave announcers come in sets. After creating one, offer the rest
// of its set and a Sweep rule for wherever the posts land (they pile up
// fast), in one dialog. Nothing is offered that already exists.
const ANNOUNCER_TRIGGERS = ['memberJoined', 'memberLeft', 'userJoinedVoice', 'userLeftVoice', 'userMovedVoice'];
const ANNOUNCER_TEMPLATE_SETS = [
  ['voice-join-notify', 'voice-leave-notify', 'voice-move-notify'],
  ['mod-voice-join-audit', 'mod-voice-leave-audit', 'mod-voice-move-audit'],
  ['mod-member-join-audit', 'mod-member-leave-audit']
];
const ANNOUNCER_VERBS = { userJoinedVoice: 'joins voice', userLeftVoice: 'leaves voice', userMovedVoice: 'switches voice channel', memberJoined: 'joins the server', memberLeft: 'leaves the server' };

async function offerAnnouncerFollowUps(rule, category) {
  const triggerKind = rule.trigger?.kind;
  if (!ANNOUNCER_TRIGGERS.includes(triggerKind)) return;
  const isVoice = triggerKind.endsWith('Voice');
  const data = automationData[category] || {};
  const ctx = data.serverContext || {};
  // Same default as AutomationService.defaultSendTarget: voice events post
  // in the channel, member join/leave events DM the member.
  const target = (step) => step.sendTarget || (isVoice ? 'sameChannel' : 'directMessage');
  const posts = (rule.steps || []).filter(step => step.kind === 'sendMessage' && target(step) !== 'directMessage');
  const stepKinds = new Set((rule.steps || []).map(step => step.kind));

  // Companions: the rest of the matching set that no existing rule covers.
  const templates = data.templates || [];
  const set = ANNOUNCER_TEMPLATE_SETS
    .map(ids => ids.map(id => templates.find(t => t.id === id)).filter(Boolean))
    .find(list => list.some(t => t.rule?.trigger?.kind === triggerKind && (t.rule.steps || []).some(st => stepKinds.has(st.kind)))) || [];
  const covered = (kind) => (data.rules || []).some(r => r.id !== rule.id && r.trigger?.kind === kind && (r.steps || []).some(st => stepKinds.has(st.kind)));
  const companions = set.filter(t => t.rule.trigger.kind !== triggerKind && !covered(t.rule.trigger.kind));

  // Sweep: where the messages land — a chosen channel, or the voice
  // channel's own chat (narrowed by an "In a channel" filter if set).
  let sweep = null;
  if (posts.length) {
    const specific = posts.map(step => target(step) === 'specificChannel' ? step.channelId : null).filter(Boolean);
    const voiceFilter = (rule.filters || []).find(f => f.kind === 'inChannel')?.channelIds || [];
    const candidates = [...new Set(specific.length ? specific : (isVoice ? voiceFilter : []))];
    await loadSweep().catch(() => null);
    const swept = new Set((sweepData?.policies || []).map(p => p.channelID));
    const unswept = candidates.filter(id => !swept.has(id));
    if (sweepData && (!candidates.length || unswept.length)) {
      const channelID = unswept.length === 1 ? unswept[0] : '';
      const channelName = [...(ctx.textChannels || []), ...(ctx.voiceChannels || [])].find(c => c.id === channelID)?.name || '';
      const where = channelID
        ? ((ctx.voiceChannels || []).some(c => c.id === channelID) ? `🔊 ${channelName}’s chat` : `#${channelName}`)
        : (isVoice && !specific.length ? 'each voice channel’s chat' : 'that channel');
      sweep = { channelID, channelName, where };
    }
  }
  if (!companions.length && !sweep) return;

  // Companions inherit where the new rule posts and which channels it watches.
  const sourcePost = posts[0];
  const inChannel = (rule.filters || []).find(f => f.kind === 'inChannel');
  const buildCompanion = (template) => {
    const companion = autoRuleFromTemplate(template, category);
    if (sourcePost && target(sourcePost) === 'specificChannel') {
      companion.steps = companion.steps.map(st => st.kind === 'sendMessage' ? { ...st, sendTarget: 'specificChannel', channelId: sourcePost.channelId } : st);
    }
    if (inChannel && isVoice && companion.trigger.kind.endsWith('Voice')) {
      companion.filters = [...(companion.filters || []).filter(f => f.kind !== 'inChannel'), { ...structuredClone(inChannel), id: autoNewID() }];
    }
    return companion;
  };

  const covers = ANNOUNCER_VERBS[triggerKind];
  showModal(companions.length ? 'Complete the set?' : 'Keep it tidy with Sweep?', `
    ${companions.length ? `
      <div class="automation-editor-section">
        <h3><i class="lucide" data-lucide="layers"></i> Also add</h3>
        <p class="ub-help"><strong>${escapeHTML(rule.name || 'This rule')}</strong> only runs when someone ${escapeHTML(covers)}.</p>
        ${companions.map(t => editorToggle(`followUp-${t.id}`, true, escapeHTML(t.title), escapeHTML(t.subtitle))).join('')}
      </div>` : ''}
    ${sweep ? `
      <div class="automation-editor-section">
        <h3><i class="lucide" data-lucide="brush"></i> Keep it tidy</h3>
        ${editorToggle('followUpSweep', true, 'Set up a Sweep rule', `These posts land in ${escapeHTML(sweep.where)} and pile up quickly on a busy server. Sweep can delete bot posts there once they’re a day old, checking hourly. You’ll review it${sweep.channelID ? '' : ' and pick the channel'} before it’s created.`)}
      </div>` : ''}
  `, `
    <span id="followUpHint" class="modal-hint"></span>
    <button class="secondary-action" type="button" data-action="hideModal">Not now</button>
    <button id="followUpAccept" class="primary-action" type="button">Add</button>
  `);
  refreshIcons();

  const accept = document.getElementById('followUpAccept');
  const chosen = () => companions.filter(t => document.getElementById(`followUp-${t.id}`)?.checked);
  const wantsSweep = () => !!document.getElementById('followUpSweep')?.checked;
  const update = () => {
    const n = chosen().length;
    accept.textContent = n && wantsSweep() ? `Add ${n} & set up Sweep` : n ? `Add ${n} ${n === 1 ? 'rule' : 'rules'}` : wantsSweep() ? 'Set up Sweep' : 'Add';
    accept.disabled = !n && !wantsSweep();
  };
  // #modalBody outlives this dialog, so listen on the dialog's own checkboxes.
  document.querySelectorAll('#modalBody input[id^="followUp"]').forEach(box => box.addEventListener('change', update));
  update();

  accept.addEventListener('click', async () => {
    accept.disabled = true;
    try {
      for (const template of chosen()) {
        await postJSON('/api/automations/upsert', { rule: buildCompanion(template) });
      }
      await loadAutomations(category);
      renderAutomationsView(category);
    } catch (error) {
      accept.disabled = false;
      document.getElementById('followUpHint').textContent = error.message || 'Could not add the rules.';
      return;
    }
    if (!wantsSweep()) { hideModal(); return; }
    const draft = newSweepPolicyDraft();
    Object.assign(draft, {
      name: 'Tidy join & leave posts',
      guildID: ctx.guildId || draft.guildID, guildName: ctx.guildName || '',
      channelID: sweep.channelID, channelName: sweep.channelName,
      strategies: [{ id: autoNewID(), kind: 'compact', ageHours: 24, keepCount: 1, fromBotsOnly: true }],
      schedule: { interval: { minutes: 60 } }
    });
    openSweepPolicyEditor(null, draft);
  });
}

function renderAutomationEditorBody() {
  const root = document.getElementById('automationEditorBody');
  if (!root) return;
  const { rule, category } = automationEditorState;
  const ctx = {...(automationData[category]?.serverContext || { textChannels: [], voiceChannels: [], roles: [] })};
  if (rule.trigger.guildId) ctx.textChannels = automationData[category]?.textChannelsByServer?.[rule.trigger.guildId] || [];

  root.innerHTML = `
    <div class="automation-editor-section">
      <h3><i class="lucide" data-lucide="tag"></i> Name</h3>
      <div class="automation-editor-row">
        <label for="autoName">Name</label>
        <input id="autoName" class="field-input" value="${escapeHTML(rule.name)}">
      </div>
      ${category === 'events' ? '' : `<div class="automation-editor-row">
        <label for="autoEnabled">Enabled</label>
        <input id="autoEnabled" type="checkbox" ${rule.enabled ? 'checked' : ''}>
      </div>`}
    </div>

    <div class="automation-editor-section">
      <h3><i class="lucide" data-lucide="zap"></i> WHEN this happens</h3>
      <div class="automation-editor-row">
        <label for="autoTrigger">When</label>
        <select id="autoTrigger" class="field-select">
          ${Object.entries(AUTO_TRIGGER_LABELS).filter(([k]) => category === 'events' ? k === 'scheduledEvent' : k !== 'scheduledEvent').map(([k, label]) =>
            `<option value="${k}" ${rule.trigger.kind === k ? 'selected' : ''}>${label}</option>`).join('')}
        </select>
      </div>
      ${automationTimingFields(rule, ctx)}
      ${rule.trigger.kind === 'slashCommand' ? `
        <div class="automation-editor-row">
          <label>Command</label>
          <input id="autoCommandName" class="field-input" value="${escapeHTML(rule.trigger.commandName || '')}" placeholder="report">
        </div>
        <p class="ub-help" id="autoCommandSlug">${automationSlashHint(rule.trigger.commandName)}</p>
      ` : ''}
      ${['messageCreated', 'reactionAdded', 'slashCommand'].includes(rule.trigger.kind) ? `
        <div class="automation-editor-row"><label>Trigger channel</label><select id="autoTriggerChannel" class="field-select" data-channel-picker><option value="">Any channel</option>${ctx.textChannels.map(channel => `<option value="${channel.id}" ${channel.id === rule.trigger.channelId ? 'selected' : ''}>#${escapeHTML(channel.name)}</option>`).join('')}</select></div>
      ` : ''}
      ${rule.trigger.kind === 'reactionAdded' ? `<div class="automation-editor-row"><label>Reaction emoji</label><input id="autoTriggerEmoji" class="field-input" value="${escapeHTML(rule.trigger.reactionEmoji || '')}" placeholder="Any emoji"></div>` : ''}
      ${rule.trigger.kind === 'userLeftVoice' ? `<div class="automation-editor-row"><label>Minimum stay (seconds)</label><input id="autoTriggerVoiceDuration" type="number" min="0" class="field-input" value="${rule.trigger.voiceDurationThreshold ?? ''}" placeholder="Any duration"></div>` : ''}
    </div>

    <div class="automation-editor-section">
      <h3><i class="lucide" data-lucide="filter"></i> IF these conditions match</h3>
      <div id="autoFiltersBody"></div>

    </div>

    <div class="automation-editor-section">
      <h3><i class="lucide" data-lucide="git-branch"></i> THEN do these steps</h3>
      <div id="autoStepsBody"></div>
      <button class="mini-btn" id="autoAddBranch" type="button">Add If / Otherwise</button>
      <button class="mini-btn" id="autoAddStep" type="button">
        <i class="lucide" data-lucide="plus"></i> Add step
      </button>
    </div>
    <div class="automation-editor-section"><h3>Execution</h3>
      <div class="automation-editor-row"><label for="autoFailure">On failure</label><select id="autoFailure" class="field-select"><option value="continueOnError" ${rule.failurePolicy !== 'stopOnError' ? 'selected' : ''}>Continue and report</option><option value="stopOnError" ${rule.failurePolicy === 'stopOnError' ? 'selected' : ''}>Stop remaining steps</option></select></div>
      <div class="automation-editor-row"><label for="autoCooldown">Cooldown (seconds)</label><input id="autoCooldown" type="number" min="0" max="2592000" class="field-input" value="${rule.cooldown?.seconds || 0}"><span class="ub-help">0 disables</span></div>
      <div class="automation-editor-row"><label for="autoCooldownScope">Cooldown scope</label><select id="autoCooldownScope" class="field-select">${automationScopes(rule.cooldown?.scope || (['schedule','scheduledEvent'].includes(rule.trigger.kind)?'rule':'user'))}</select></div>
    </div>
  `;

  bindAutomationTiming(root, rule);
  root.querySelector('#autoFailure').addEventListener('change', e => { rule.failurePolicy = e.target.value; });
  const cooldownChanged = () => { const seconds = Number(root.querySelector('#autoCooldown').value); rule.cooldown = seconds > 0 ? {seconds, scope: root.querySelector('#autoCooldownScope').value} : null; };
  root.querySelector('#autoCooldown').addEventListener('input', cooldownChanged);
  root.querySelector('#autoCooldownScope').addEventListener('change', cooldownChanged);
  root.querySelector('#autoAddBranch').addEventListener('click', () => {
    rule.steps.push({id: autoNewID(), kind:'branch', conditions:[{id:autoNewID(),kind:'counterAtLeast',counterName:'incidents',counterScope:['schedule','scheduledEvent'].includes(rule.trigger.kind)?'rule':'user',intValue:1}], conditionLogic:'all'}, {id:autoNewID(), kind:'sendMessage', content:'', sendTarget:'specificChannel'}, {id:autoNewID(),kind:'otherwise'}, {id:autoNewID(),kind:'endBranch'});
    renderAutomationEditorBody();
  });
  // Binders
  root.querySelector('#autoName').addEventListener('input', (e) => { rule.name = e.target.value; });
  root.querySelector('#autoEnabled')?.addEventListener('change', (e) => { rule.enabled = e.target.checked; });
  root.querySelector('#autoTrigger').addEventListener('change', (e) => {
    rule.trigger.kind = e.target.value;
    rule.filters = []; // reset incompatible filters
    rule.conditionGroups = [];
    rule.trigger.channelId = null;
    if (rule.trigger.kind === 'schedule') {
      rule.trigger.guildId ||= automationData[category]?.servers?.[0]?.id || ctx.guildId;
      rule.trigger.schedule ||= {startAt:new Date(Date.now()+3600000).toISOString(), timeZone:Intl.DateTimeFormat().resolvedOptions().timeZone, repeatKind:'once'};
    }
    const allowed = new Set(allowedSendTargetsForTrigger(rule.trigger.kind).map(([k]) => k));
    const fallbackTarget = defaultSendTargetForTrigger(rule.trigger.kind);
    rule.steps.filter(s => s.kind === 'sendMessage').forEach(s => {
      if (!s.sendTarget || !allowed.has(s.sendTarget)) s.sendTarget = fallbackTarget;
    });
    renderAutomationEditorBody();
  });
  root.querySelector('#autoCommandName')?.addEventListener('input', (e) => {
    rule.trigger.commandName = e.target.value;
    root.querySelector('#autoCommandSlug').textContent = automationSlashHint(e.target.value);
  });
  root.querySelector('#autoTriggerChannel')?.addEventListener('change', (e) => { rule.trigger.channelId = e.target.value || null; });
  root.querySelector('#autoTriggerEmoji')?.addEventListener('input', (e) => { rule.trigger.reactionEmoji = e.target.value || null; });
  root.querySelector('#autoTriggerVoiceDuration')?.addEventListener('input', (e) => {
    const value = parseInt(e.target.value, 10);
    rule.trigger.voiceDurationThreshold = Number.isFinite(value) ? value : null;
  });
  root.querySelector('#autoAddStep').addEventListener('click', () => {
    rule.steps.push({ id: autoNewID(), kind: 'sendMessage', sendTarget: defaultSendTargetForTrigger(rule.trigger.kind), content: '' });
    renderAutomationEditorBody();
  });

  renderAutomationFilters(ctx);
  renderAutomationSteps(ctx);
  refreshIcons();
}

function renderAutomationFilters(ctx) {
  renderAutomationConditionBuilder(document.getElementById('autoFiltersBody'), automationEditorState.rule, 'filters', 'filterLogic', ctx);
}

function renderAutomationFilterFields(f, idx, ctx) {
  const channelOpts = (pool) => pool.map(c => `<option value="${c.id}">${(pool === ctx.voiceChannels ? '' : '#') + escapeHTML(c.name)}</option>`).join('');
  const selectedSet = (arr) => new Set(arr || []);
  const isSelected = (sel, id) => sel.has(id) ? 'selected' : '';
  const multiList = (label, pool, arr, dataKey) => {
    const sel = selectedSet(arr);
    return `<div class="automation-editor-row">
      <label>${label}</label>
      <select multiple size="${Math.min(6, Math.max(3, pool.length))}" class="field-select auto-filter-multi" ${dataKey === 'channelIds' ? 'data-channel-picker' : ''} data-field="${dataKey}" data-filter-index="${idx}">
        ${pool.map(o => `<option value="${o.id}" ${isSelected(sel, o.id)}>${(dataKey === 'channelIds' && pool === ctx.textChannels) ? '#' : ''}${escapeHTML(o.name)}</option>`).join('')}
      </select>
    </div>`;
  };
  switch (f.kind) {
    case 'inChannel': {
      // Voice triggers want voice channels
      const isVoice = ['userJoinedVoice','userLeftVoice','userMovedVoice'].includes(automationEditorState.rule.trigger.kind);
      const pool = isVoice ? ctx.voiceChannels : ctx.textChannels;
      return multiList('Channels', pool, f.channelIds, 'channelIds');
    }
    case 'directMessage':
      return `<div class="automation-editor-row">
        <label>Where</label>
        <select class="field-select auto-filter-bool" data-filter-index="${idx}">
          <option value="true" ${f.boolValue ? 'selected' : ''}>DMs only</option>
          <option value="false" ${!f.boolValue ? 'selected' : ''}>In a channel</option>
        </select>
      </div>`;
    case 'userIsOneOf':
      return `<div class="automation-editor-row">
        <label>User IDs</label>
        <input class="field-input auto-filter-csv" data-field="userIds" data-filter-index="${idx}" value="${escapeHTML((f.userIds || []).join(', '))}" placeholder="comma-separated IDs">
      </div>`;
    case 'userHasAnyRole':
    case 'userHasAllRoles':
    case 'userHasNoneOfRoles':
      return multiList('Roles', ctx.roles, f.roleIds, 'roleIds');
    case 'messageContainsAny':
      return `<div class="automation-editor-row">
        <label>Any of</label>
        <input class="field-input auto-filter-csv" data-field="textValues" data-filter-index="${idx}" value="${escapeHTML((f.textValues || []).join(', '))}" placeholder="comma-separated phrases">
      </div>`;
    case 'messageContains':
    case 'messageEquals':
    case 'messageDoesNotContain':
    case 'messageMatchesRegex':
    case 'reactionEmoji':
    case 'mediaSource':
      return `<div class="automation-editor-row">
        <label>Text</label>
        <input class="field-input auto-filter-text" data-filter-index="${idx}" value="${escapeHTML(f.text || '')}">
      </div>`;
    case 'messageIsReply':
      return `<div class="automation-editor-row">
        <label>Reply</label>
        <select class="field-select auto-filter-bool" data-filter-index="${idx}">
          <option value="true" ${f.boolValue ? 'selected' : ''}>Is a reply</option>
          <option value="false" ${!f.boolValue ? 'selected' : ''}>Is not a reply</option>
        </select>
      </div>`;
    case 'fromBot':
      return `<div class="automation-editor-row">
        <label>Author</label>
        <select class="field-select auto-filter-bool" data-filter-index="${idx}">
          <option value="true" ${f.boolValue ? 'selected' : ''}>From a bot</option>
          <option value="false" ${!f.boolValue ? 'selected' : ''}>From a person</option>
        </select>
      </div>`;
    case 'minVoiceDurationSeconds':
    case 'messageCapsPercentage':
    case 'messageMentionsCount':
      return `<div class="automation-editor-row">
        <label>${f.kind === 'messageCapsPercentage' ? 'Percentage' : (f.kind === 'messageMentionsCount' ? 'Mentions' : 'Minimum (s)')}</label>
        <input type="number" class="field-input auto-filter-int" data-filter-index="${idx}" value="${f.intValue ?? 60}">
      </div>`;
    case 'messageContainsSpamLink':
      return '<div class="automation-editor-row"><label>Detection</label><span class="command-desc">Uses SwiftBot’s spam-link detector.</span></div>';
  }
  return '';
}

function renderAutomationSteps(ctx) {
  const body = document.getElementById('autoStepsBody');
  if (!body) return;
  const { rule } = automationEditorState;
  body.innerHTML = rule.steps.map((s, i) => `
    <div class="automation-step-card" data-step-index="${i}">
      <div class="automation-step-header">
        <span>Step ${i + 1}</span>
        <button class="mini-btn auto-step-up" type="button" ${i === 0 ? 'disabled' : ''} aria-label="Move step up"><i class="lucide" data-lucide="arrow-up" aria-hidden="true"></i></button><button class="mini-btn auto-step-down" type="button" ${i === rule.steps.length-1 ? 'disabled' : ''} aria-label="Move step down"><i class="lucide" data-lucide="arrow-down" aria-hidden="true"></i></button><button class="mini-btn auto-step-insert" type="button">Add after</button>
        ${rule.steps.length > 1 ? `<button class="mini-btn auto-step-remove" type="button"><i class="lucide" data-lucide="x"></i></button>` : ''}
      </div>
      <div class="automation-editor-row">
        <label>Action</label>
        <select aria-label="Step ${i + 1} action" class="field-select auto-step-kind" data-step-index="${i}">
          ${Object.entries(AUTO_STEP_LABELS).filter(([k])=>!['schedule','scheduledEvent'].includes(rule.trigger.kind)||!['modifyMember','modifyMessage'].includes(k)).map(([k, label]) =>
            `<option value="${k}" ${s.kind === k ? 'selected' : ''}>${label}</option>`).join('')}
        </select>
      </div>
      ${renderAutomationStepFields(s, i, ctx)}
    </div>
  `).join('');

  body.querySelectorAll('.auto-step-kind').forEach(el => {
    el.addEventListener('change', (e) => {
      const i = parseInt(e.target.dataset.stepIndex, 10);
      rule.steps[i] = { id: rule.steps[i].id, kind: e.target.value, ...(e.target.value==='sendMessage'&&['schedule','scheduledEvent'].includes(rule.trigger.kind)?{sendTarget:'specificChannel'}:{}) };
      renderAutomationEditorBody();
    });
  });
  body.querySelectorAll('.auto-step-remove').forEach(btn => {
    btn.addEventListener('click', (e) => {
      const i = parseInt(e.target.closest('[data-step-index]').dataset.stepIndex, 10);
      rule.steps.splice(i, 1);
      renderAutomationEditorBody();
    });
  });
  body.querySelectorAll('.auto-step-up,.auto-step-down,.auto-step-insert').forEach(btn => btn.addEventListener('click', () => {
    const i = Number(btn.closest('[data-step-index]').dataset.stepIndex);
    if (btn.classList.contains('auto-step-insert')) rule.steps.splice(i+1,0,{id:autoNewID(),kind:'sendMessage',sendTarget:['schedule','scheduledEvent'].includes(rule.trigger.kind)?'specificChannel':'replyToTrigger',content:''});
    else { const j = i + (btn.classList.contains('auto-step-up') ? -1 : 1); [rule.steps[i],rule.steps[j]] = [rule.steps[j],rule.steps[i]]; }
    renderAutomationEditorBody();
  }));
  rule.steps.forEach((step, i) => {
    if (step.kind === 'branch') renderAutomationConditionBuilder(body.querySelector(`#branchConditions${i}`), step, 'conditions', 'conditionLogic', ctx);
  });
  body.querySelectorAll('[data-embed-field]').forEach(el => el.addEventListener('input', () => {
    const step = rule.steps[Number(el.dataset.stepIndex)];
    step.embed ||= {};
    step.embed[el.dataset.embedField] = el.type === 'number' ? (el.value === '' ? null : Number(el.value)) : el.value;
    body.querySelector(`[data-embed-preview="${el.dataset.stepIndex}"]`).innerHTML = automationEmbedPreview(step.embed);
  }));
  body.querySelectorAll('[data-embed-toggle]').forEach(el => el.addEventListener('change', () => { rule.steps[Number(el.dataset.stepIndex)].embed = el.checked ? {title:'',description:''} : null; renderAutomationEditorBody(); }));
  bindAutomationStepFieldEvents();
}

// Variables a step can use, by trigger. Mirrors Automations.Variable.appliesTo.
function automationVariables(kind) {
  const voice = ['userJoinedVoice', 'userLeftVoice', 'userMovedVoice'].includes(kind);
  const noChannel = ['memberJoined', 'memberLeft', 'mediaAdded'].includes(kind);
  return [
    ...(['schedule','scheduledEvent'].includes(kind)?[]:['{username}', '{userMention}', '{userId}']), '{guildName}', '{guildId}',
    ...(noChannel ? [] : ['{channelName}', '{channelId}']),
    ...(kind === 'messageCreated' ? ['{message}', '{messageId}'] : []),
    ...(voice ? ['{duration}'] : []),
    ...(kind === 'mediaAdded' ? ['{mediaFile}', '{mediaSource}'] : []),
    ...(kind === 'scheduledEvent' ? ['{eventName}','{eventDescription}','{eventURL}','{eventStart}'] : []),
    '{ai_output}'
  ];
}

function automationVariableChips(field, idx) {
  const kind = automationEditorState?.rule?.trigger?.kind;
  return `<div class="wf-tokens"><span>Insert</span>${automationVariables(kind).map(t =>
    `<button type="button" class="cmd-opt wf-token auto-var-token" data-field="${field}" data-step-index="${idx}" data-token="${t}">${t}</button>`).join('')}</div>`;
}

function renderAutomationStepFields(s, idx, ctx) {
  const row = (label, html) => `<div class="automation-editor-row"><label>${label}</label>${html}</div>`;
  const channelOpts = (pool, selectedID) =>
    `<option value="">(any)</option>` +
    pool.map(c => `<option value="${c.id}" ${c.id === selectedID ? 'selected' : ''}>${pool === ctx.voiceChannels ? '' : '#'}${escapeHTML(c.name)}</option>`).join('');
  const roleOpts = (selectedID) =>
    `<option value="">(none)</option>` +
    ctx.roles.map(r => `<option value="${r.id}" ${r.id === selectedID ? 'selected' : ''}>@${escapeHTML(r.name)}</option>`).join('');

  switch (s.kind) {
    case 'branch': return `<div id="branchConditions${idx}"></div>`;
    case 'otherwise': return '<p class="ub-help">Steps below run when the matching If is false.</p>';
    case 'endBranch': return '<p class="ub-help">Continue after both branches.</p>';
    case 'incrementCounter':
    case 'resetCounter': return row('Counter name', `<input class="field-input auto-step-field" data-field="counterName" data-step-index="${idx}" value="${escapeHTML(s.counterName || '')}">`) + row('Scope', `<select class="field-select auto-step-field" data-field="counterScope" data-step-index="${idx}">${automationScopes(s.counterScope || 'user')}</select>`) + (s.kind === 'incrementCounter' ? row('Remember for (seconds)', `<input type="number" min="1" max="2592000" class="field-input auto-step-field" data-field="counterLifetimeSeconds" data-step-index="${idx}" value="${s.counterLifetimeSeconds || 600}">`) : '');
    case 'sendMessage': {
      const trigKind = automationEditorState.rule.trigger.kind;
      const targetOpts = allowedSendTargetsForTrigger(trigKind);
      const allowedSet = new Set(targetOpts.map(([k]) => k));
      const effectiveTarget = (s.sendTarget && allowedSet.has(s.sendTarget)) ? s.sendTarget : defaultSendTargetForTrigger(trigKind);
      if (s.sendTarget !== effectiveTarget) s.sendTarget = effectiveTarget;
      return [
        row('Send to', `<select class="field-select auto-step-field" aria-label="Send to, step ${idx + 1}" data-field="sendTarget" data-step-index="${idx}">
          ${targetOpts.map(([val, label]) => `<option value="${val}" ${effectiveTarget === val ? 'selected' : ''}>${label}</option>`).join('')}
        </select>`),
        (effectiveTarget === 'specificChannel' ? row('Channel <span class="req-mark" aria-hidden="true">*</span>',
          `<select class="field-select auto-step-field" data-channel-picker data-field="channelId" data-step-index="${idx}">${channelOpts(ctx.textChannels, s.channelId)}</select>`) : ''),
        row('Message', `<div><textarea class="field-input auto-step-field" data-field="content" data-step-index="${idx}" rows="3" placeholder="Hey {username}!">${escapeHTML(s.content || '')}</textarea>${automationVariableChips('content', idx)}</div>`),
        renderAutomationAIPromptRow(s, idx),
        renderAutomationEmbedFields(s, idx)
      ].join('');
    }
    case 'modifyMember':
      return [
        row('Operation', `<select class="field-select auto-step-field" data-field="memberOp" data-step-index="${idx}">
          ${Object.entries(AUTO_MEMBER_OPS).map(([k,l]) =>
            `<option value="${k}" ${(s.memberOp||'addRole')===k?'selected':''}>${l}</option>`).join('')}
        </select>`),
        (s.memberOp === 'addRole' || s.memberOp === 'removeRole' || !s.memberOp)
          ? row('Role', `<select class="field-select auto-step-field" data-field="roleId" data-step-index="${idx}">${roleOpts(s.roleId)}</select>`)
          : '',
        (s.memberOp === 'timeout')
          ? row('Seconds', `<input type="number" min="1" max="2419200" class="field-input auto-step-field" data-field="timeoutSeconds" data-step-index="${idx}" value="${s.timeoutSeconds ?? 60}"><span class="ub-help">1 second to 28 days</span>`)
          : '',
        (s.memberOp === 'kick' || s.memberOp === 'ban')
          ? row('Reason', `<div><input class="field-input auto-step-field" data-field="kickReason" data-step-index="${idx}" maxlength="512" value="${escapeHTML(s.kickReason || '')}">${automationVariableChips('kickReason', idx)}</div>`)
          : '',
        (s.memberOp === 'ban')
          ? row('Remove messages', `<div><input type="number" min="0" max="604800" class="field-input auto-step-field" data-field="banDeleteMessageSeconds" data-step-index="${idx}" value="${s.banDeleteMessageSeconds ?? 0}"><p class="ub-help">Seconds of recent messages to delete. 0 preserves history; maximum 604800 (7 days). Requires Ban Members and a higher bot role than the member.</p></div>`)
          : '',
        (s.memberOp === 'removeTimeout')
          ? '<p class="ub-help">Clears the triggering member’s timeout. Requires Moderate Members.</p>'
          : '',
        (s.memberOp === 'moveVoice')
          ? row('Voice channel', `<select class="field-select auto-step-field" data-channel-picker data-field="targetVoiceChannelId" data-step-index="${idx}">${channelOpts(ctx.voiceChannels, s.targetVoiceChannelId)}</select>`)
          : ''
      ].join('');
    case 'modifyMessage':
      return [
        row('Operation', `<select class="field-select auto-step-field" data-field="messageOp" data-step-index="${idx}">
          <option value="delete" ${(s.messageOp||'delete')==='delete'?'selected':''}>Delete the triggering message</option>
          <option value="react" ${s.messageOp==='react'?'selected':''}>React to the message</option>
        </select>`),
        (s.messageOp === 'react')
          ? row('Emoji', `<input class="field-input auto-step-field" data-field="reactEmoji" data-step-index="${idx}" value="${escapeHTML(s.reactEmoji || '')}" placeholder="👀">`)
          : ''
      ].join('');
    case 'log':
      return row('Log text', `<div><textarea class="field-input auto-step-field" data-field="logText" data-step-index="${idx}" rows="2">${escapeHTML(s.logText || '')}</textarea>${automationVariableChips('logText', idx)}</div>`);
    case 'webhook':
      // Saved URLs stay on the Mac (they usually contain the webhook's token):
      // the page only learns one exists, and a blank field keeps it.
      return row('URL', `<input class="field-input auto-step-field" data-field="webhookUrl" data-step-index="${idx}" value="${escapeHTML(s.webhookUrl || '')}" placeholder="${s.webhookCredentialId ? 'Saved. Enter a new URL to replace it' : 'https://...'}" autocomplete="off">`) +
             row('Body', `<div><textarea class="field-input auto-step-field" data-field="webhookContent" data-step-index="${idx}" rows="3">${escapeHTML(s.webhookContent || '')}</textarea>${automationVariableChips('webhookContent', idx)}</div>`);
    case 'delay':
      return row('Seconds', `<input type="number" class="field-input auto-step-field" data-field="delaySeconds" data-step-index="${idx}" value="${s.delaySeconds ?? 5}">`);
    case 'aiTransform':
      return row('Prompt', `<textarea class="field-input auto-step-field" data-field="aiPrompt" data-step-index="${idx}" rows="3" placeholder="Rewrite {message} as a short helpful reply">${escapeHTML(s.aiPrompt || '')}</textarea>`);
  }
  return '';
}

function renderAutomationAIPromptRow(s, idx) {
  return `<div class="automation-editor-row auto-ai-prompt-row">
    <label class="auto-ai-prompt-label">
      <span>AI prompt</span>
      <button class="mini-btn auto-ai-prompt-help" type="button" data-step-index="${idx}" title="Explain AI prompts" aria-label="Explain AI prompts">
        <i class="lucide" data-lucide="circle-help"></i>
      </button>
    </label>
    <div class="auto-ai-prompt-field">
      <textarea class="field-input auto-step-field" data-field="aiPrompt" data-step-index="${idx}" rows="2" placeholder="Optional - AI writes the message if set">${escapeHTML(s.aiPrompt || '')}</textarea>
      <div class="auto-ai-prompt-popover hidden" data-step-index="${idx}">
        <h4>AI Prompt</h4>
        <div class="auto-ai-help-row">
          <i class="lucide" data-lucide="message-square"></i>
          <div><div class="auto-ai-help-title">Message empty or static</div><div class="auto-ai-help-copy">If AI prompt is blank, SwiftBot sends the Message field exactly as written after replacing variables.</div></div>
        </div>
        <div class="auto-ai-help-row">
          <i class="lucide" data-lucide="sparkles"></i>
          <div><div class="auto-ai-help-title">AI prompt set</div><div class="auto-ai-help-copy">If AI prompt has text, SwiftBot uses it to generate the message body at runtime. This takes priority over Message.</div></div>
        </div>
        <div class="auto-ai-help-row">
          <i class="lucide" data-lucide="braces"></i>
          <div><div class="auto-ai-help-title">Variables work here</div><div class="auto-ai-help-copy">Use variables like {username}, {guildName}, {message}, or {channelName} when the trigger supports them.</div></div>
        </div>
        <div class="auto-ai-help-example">Write a short friendly reply to {username} about: {message}</div>
      </div>
    </div>
  </div>`;
}

function bindAutomationStepFieldEvents() {
  const body = document.getElementById('autoStepsBody');
  if (!body) return;
  const { rule } = automationEditorState;
  body.querySelectorAll('.auto-step-field').forEach(el => {
    const handler = (e) => {
      const i = parseInt(e.target.dataset.stepIndex, 10);
      const key = e.target.dataset.field;
      let v = e.target.value;
      if (e.target.type === 'number') {
        const n = parseInt(v, 10);
        v = Number.isFinite(n) ? n : null;
      }
      rule.steps[i][key] = v;
      // Re-render when the kind or sendTarget changes to swap fields
      if (key === 'sendTarget' || key === 'memberOp' || key === 'messageOp') {
        renderAutomationEditorBody();
      }
    };
    el.addEventListener('input', handler);
    el.addEventListener('change', handler);
  });
  body.querySelectorAll('.auto-var-token').forEach(btn => btn.addEventListener('click', () => {
    const field = body.querySelector(`.auto-step-field[data-field="${btn.dataset.field}"][data-step-index="${btn.dataset.stepIndex}"]`);
    if (!field) return;
    const start = field.selectionStart ?? field.value.length;
    const end = field.selectionEnd ?? start;
    field.value = field.value.slice(0, start) + btn.dataset.token + field.value.slice(end);
    field.focus();
    field.setSelectionRange(start + btn.dataset.token.length, start + btn.dataset.token.length);
    field.dispatchEvent(new Event('input', { bubbles: true }));
  }));
  body.querySelectorAll('.auto-ai-prompt-help').forEach(btn => {
    btn.addEventListener('click', (e) => {
      e.preventDefault();
      e.stopPropagation();
      const idx = e.currentTarget.dataset.stepIndex;
      body.querySelectorAll('.auto-ai-prompt-popover').forEach(popover => {
        const shouldOpen = popover.dataset.stepIndex === idx && popover.classList.contains('hidden');
        popover.classList.toggle('hidden', !shouldOpen);
      });
      refreshIcons();
    });
  });
}


function automationScopes(selected) {
  return ['user','channel','guild','rule'].map(k => `<option value="${k}" ${k===selected?'selected':''}>${k==='guild'?'Server':k[0].toUpperCase()+k.slice(1)}</option>`).join('');
}
// Mirrors Automations.Trigger.slashCommandName.
function automationSlashHint(name) {
  const slug = String(name || '').trim().replace(/^[\/!\s]+|[\/!\s]+$/g, '').toLowerCase()
    .replace(/[^\p{L}\p{N}_-]/gu, '-').replace(/-+/g, '-').replace(/^[-_]+|[-_]+$/g, '').slice(0, 32);
  return slug ? `Members type /${slug}` : 'Letters, numbers, - and _ only';
}
function automationLocalDate(iso) {
  const date = iso ? new Date(iso) : new Date(Date.now()+3600000);
  if (Number.isNaN(date.getTime())) return '';
  return new Date(date.getTime()-date.getTimezoneOffset()*60000).toISOString().slice(0,16);
}
function automationTimingFields(rule, ctx) {
  const trigger = rule.trigger;
  const data = automationData[automationEditorState.category] || {};
  if (trigger.kind === 'schedule') {
    trigger.schedule ||= {startAt:new Date(Date.now()+3600000).toISOString(),timeZone:Intl.DateTimeFormat().resolvedOptions().timeZone,repeatKind:'once',intervalSeconds:3600};
    return `<div class="automation-editor-row"><label>Server</label><select id="autoScheduleGuild" class="field-select"><option value="">Choose a server</option>${(data.servers||[]).map(g=>`<option value="${escapeHTML(g.id)}" ${g.id===trigger.guildId?'selected':''}>${escapeHTML(g.name)}</option>`).join('')}</select></div>
      <div class="automation-editor-row"><label>First run</label><input id="autoScheduleTime" type="datetime-local" class="field-input" value="${automationLocalDate(trigger.schedule.startAt)}"></div>
      <p class="ub-help">Enter time in ${escapeHTML(Intl.DateTimeFormat().resolvedOptions().timeZone)}. Repeats use ${escapeHTML(trigger.schedule.timeZone)} and retain their local time across daylight saving. Editing First run uses your time zone.</p>
      <div class="automation-editor-row"><label>Repeat</label><select id="autoScheduleRepeat" class="field-select">${['once','daily','weekly','interval'].map(k=>`<option value="${k}" ${trigger.schedule.repeatKind===k?'selected':''}>${k==='once'?'Once':k[0].toUpperCase()+k.slice(1)}</option>`).join('')}</select></div>
      ${trigger.schedule.repeatKind==='interval'?`<div class="automation-editor-row"><label>Every (seconds)</label><input id="autoScheduleInterval" type="number" min="60" class="field-input" value="${trigger.schedule.intervalSeconds||3600}"></div>`:''}
      <p class="ub-help">Only the active bot sends. A run missed by more than five minutes is skipped.</p>`;
  }
  if (trigger.kind !== 'scheduledEvent') return '';
  const events = (data.scheduledEvents||[]).filter(e => e.guild_id === trigger.guildId);
  return `<div class="automation-editor-row"><label for="autoEventGuild">Server</label><select id="autoEventGuild" class="field-select"><option value="">Choose a server</option>${(data.servers||[]).map(g=>`<option value="${escapeHTML(g.id)}" ${g.id===trigger.guildId?'selected':''}>${escapeHTML(g.name)}</option>`).join('')}</select></div>
    <div class="automation-editor-row"><label for="autoEventID">Discord event</label><select id="autoEventID" class="field-select"><option value="">Choose an event</option>${events.map(e=>`<option value="${escapeHTML(e.id)}" ${e.id===trigger.eventId?'selected':''}>${escapeHTML(e.name)}</option>`).join('')}</select></div>
    <div class="automation-editor-row"><label for="autoEventTiming">Announce</label><select id="autoEventTiming" class="field-select"><option value="start" ${!trigger.eventCustomTime&&!trigger.eventOffsetSeconds?'selected':''}>At scheduled start</option><option value="offset" ${!trigger.eventCustomTime&&trigger.eventOffsetSeconds?'selected':''}>Before or after start</option><option value="custom" ${trigger.eventCustomTime?'selected':''}>Custom date and time</option></select></div>
    ${trigger.eventCustomTime?`<div class="automation-editor-row"><label>Custom time</label><input id="autoEventCustom" type="datetime-local" class="field-input" value="${automationLocalDate(trigger.eventCustomTime)}"></div><p class="ub-help">Time zone: ${escapeHTML(Intl.DateTimeFormat().resolvedOptions().timeZone)}</p>`:trigger.eventOffsetSeconds?`<div class="automation-editor-row"><label>Offset (minutes)</label><input id="autoEventOffset" type="number" class="field-input" value="${trigger.eventOffsetSeconds/60}"><span class="ub-help">Negative = before; positive = after</span></div>`:''}
    <p class="ub-help">Start-relative timing follows event edits. Cancelled or removed events do not send. More than five minutes late is skipped.</p>`;
}
function bindAutomationTiming(root, rule) {
  const bind = (id, event, fn) => root.querySelector('#'+id)?.addEventListener(event,fn);
  bind('autoScheduleGuild','change',e=>{rule.trigger.guildId=e.target.value;renderAutomationEditorBody();});
  bind('autoScheduleTime','change',e=>{if(e.target.value) {rule.trigger.schedule.startAt=new Date(e.target.value).toISOString();rule.trigger.schedule.timeZone=Intl.DateTimeFormat().resolvedOptions().timeZone;}});
  bind('autoScheduleRepeat','change',e=>{rule.trigger.schedule.repeatKind=e.target.value;renderAutomationEditorBody();});
  bind('autoScheduleInterval','input',e=>{rule.trigger.schedule.intervalSeconds=Number(e.target.value);});
  bind('autoEventGuild','change',e=>{rule.trigger.guildId=e.target.value;rule.trigger.eventId=null;renderAutomationEditorBody();});
  bind('autoEventID','change',e=>{rule.trigger.eventId=e.target.value;});
  bind('autoEventTiming','change',e=>{rule.trigger.eventCustomTime=e.target.value==='custom'?new Date(Date.now()+3600000).toISOString():null;rule.trigger.eventOffsetSeconds=e.target.value==='offset'?-60:0;renderAutomationEditorBody();});
  bind('autoEventOffset','input',e=>{rule.trigger.eventOffsetSeconds=Number(e.target.value)*60;});
  bind('autoEventCustom','change',e=>{if(e.target.value)rule.trigger.eventCustomTime=new Date(e.target.value).toISOString();});
}
function automationEmbedPreview(embed) {
  const color = embed.color == null ? 'var(--accent)' : '#' + Math.max(0, Math.min(16777215, Number(embed.color))).toString(16).padStart(6, '0');
  return `<div class="ub-group-card glass auto-embed-preview" style="--embed-color:${color};"><strong>${escapeHTML(embed.title||'Embed title')}</strong><p class="ub-preserve-lines">${escapeHTML(embed.description||'Embed description')}</p><small>${escapeHTML(embed.footer||'')}</small></div>`;
}
function renderAutomationEmbedFields(step, i) {
  const e = step.embed;
  return `<div class="automation-editor-row"><label>Embed</label><input type="checkbox" aria-label="Embed, step ${i + 1}" data-embed-toggle data-step-index="${i}" ${e?'checked':''}></div>` + (e ? [
    ['title','Title',256],['description','Description',4096],['imageURL','Image URL',2048],['thumbnailURL','Thumbnail URL',2048],['footer','Footer',2048]
  ].map(([field,label,max])=>`<div class="automation-editor-row"><label>${label}</label><textarea class="field-input" aria-label="${label}, step ${i + 1}" data-embed-field="${field}" data-step-index="${i}" maxlength="${max}" rows="${field==='description'?3:1}">${escapeHTML(e[field]||'')}</textarea></div>`).join('') + `<div class="automation-editor-row"><label>Color (decimal)</label><input type="number" min="0" max="16777215" class="field-input" aria-label="Color (decimal), step ${i + 1}" data-embed-field="color" data-step-index="${i}" value="${e.color??''}"></div><div data-embed-preview="${i}">${automationEmbedPreview(e)}</div><p class="ub-help">Event variables resolve at send time. Embed messages do not ping roles or users.</p>` : '');
}
function renderAutomationConditionBuilder(host, owner, filterKey, logicKey, ctx) {
  if (!host) return;
  owner[filterKey] ||= []; owner.conditionGroups ||= []; owner[logicKey] ||= 'all';
  const refs=[];
  const logicOptions = value => ['all','any','none'].map(k=>`<option value="${k}" ${k===value?'selected':''}>${k==='all'?'All (AND)':k==='any'?'Any (OR)':'None (NOT)'}</option>`).join('');
  const allowed = [...(AUTO_FILTER_MENU[automationEditorState.rule.trigger.kind]||[]),'counterAtLeast','counterBelow'];
  const leaf = (filter, list) => {
    const i=refs.push({filter,list})-1;
    const memory = ['counterAtLeast','counterBelow'].includes(filter.kind);
    return `<div class="automation-filter-card" data-condition-ref="${i}"><div class="automation-filter-header"><span>${escapeHTML(AUTO_FILTER_LABELS[filter.kind]||filter.kind)}</span><button type="button" class="mini-btn" data-condition-remove="${i}" aria-label="Remove condition"><i class="lucide" data-lucide="x" aria-hidden="true"></i></button></div>${memory?`<div class="automation-editor-row"><label>Counter name</label><input class="field-input" data-counter-field="counterName" data-condition-ref="${i}" value="${escapeHTML(filter.counterName||'')}"></div><div class="automation-editor-row"><label>Scope</label><select class="field-select" data-counter-field="counterScope" data-condition-ref="${i}">${automationScopes(filter.counterScope||'user')}</select></div><div class="automation-editor-row"><label>Threshold</label><input type="number" min="0" class="field-input" data-counter-field="intValue" data-condition-ref="${i}" value="${filter.intValue??1}"></div>`:renderAutomationFilterFields(filter,i,ctx)}</div>`;
  };
  const tree = (id,depth=0) => {
    if(depth>32)return '';
    const group=id?owner.conditionGroups.find(g=>g.id===id):null;
    const list=group?group.filters:owner[filterKey];
    const children=owner.conditionGroups.filter(g=>(g.parentId||'')===(id||''));
    return `<div class="${id?'auto-condition-group':''}"><div class="automation-editor-row"><label>${id?'Group':'Match'}</label><select class="field-select" aria-label="${id ? 'Group' : 'Match'} conditions" data-condition-logic="${id||''}">${logicOptions(group?group.logic:owner[logicKey])}</select>${id?`<button class="mini-btn" type="button" data-group-remove="${id}">Remove group</button>`:''}</div>${list.map(f=>leaf(f,list)).join('')}${children.map(g=>tree(g.id,depth+1)).join('')}<div class="automation-editor-row"><select class="field-select" aria-label="Add condition" data-condition-add="${id||''}"><option value="">Add condition…</option>${allowed.map(k=>`<option value="${k}">${escapeHTML(AUTO_FILTER_LABELS[k])}</option>`).join('')}</select><button class="mini-btn" type="button" data-group-add="${id||''}">Add group</button></div></div>`;
  };
  host.innerHTML=tree(null);
  host.querySelectorAll('[data-condition-logic]').forEach(el=>el.addEventListener('change',()=>{const id=el.dataset.conditionLogic;if(id)owner.conditionGroups.find(g=>g.id===id).logic=el.value;else owner[logicKey]=el.value;}));
  host.querySelectorAll('[data-group-add]').forEach(el=>el.addEventListener('click',()=>{owner.conditionGroups.push({id:autoNewID(),parentId:el.dataset.groupAdd||null,logic:'all',filters:[]});renderAutomationEditorBody();}));
  host.querySelectorAll('[data-group-remove]').forEach(el=>el.addEventListener('click',()=>{const ids=new Set([el.dataset.groupRemove]);for(let n=0;n<32;n++)owner.conditionGroups.forEach(g=>{if(ids.has(g.parentId))ids.add(g.id);});owner.conditionGroups=owner.conditionGroups.filter(g=>!ids.has(g.id));renderAutomationEditorBody();}));
  host.querySelectorAll('[data-condition-add]').forEach(el=>el.addEventListener('change',()=>{if(!el.value)return;const id=el.dataset.conditionAdd;const list=id?owner.conditionGroups.find(g=>g.id===id).filters:owner[filterKey];const f=autoBlankFilter(el.value);if(el.value.startsWith('counter'))Object.assign(f,{counterName:'incidents',counterScope:'user',intValue:1});list.push(f);renderAutomationEditorBody();}));
  host.querySelectorAll('[data-condition-remove]').forEach(el=>el.addEventListener('click',()=>{const ref=refs[Number(el.dataset.conditionRemove)];ref.list.splice(ref.list.indexOf(ref.filter),1);renderAutomationEditorBody();}));
  host.querySelectorAll('.auto-filter-text,.auto-filter-bool,.auto-filter-int,.auto-filter-multi,.auto-filter-csv,[data-counter-field]').forEach(el=>{
    const update=()=>{const ref=refs[Number(el.dataset.filterIndex??el.dataset.conditionRef)].filter;let key=el.dataset.counterField||el.dataset.field;
      if(el.classList.contains('auto-filter-text')){key='text';ref[key]=el.value;}
      else if(el.classList.contains('auto-filter-bool'))ref.boolValue=el.value==='true';
      else if(el.classList.contains('auto-filter-int'))ref.intValue=Number(el.value);
      else if(el.classList.contains('auto-filter-multi'))ref[key]=Array.from(el.selectedOptions).map(o=>o.value);
      else if(el.classList.contains('auto-filter-csv'))ref[key]=el.value.split(',').map(v=>v.trim()).filter(Boolean);
      else ref[key]=el.type==='number'?Number(el.value):el.value;
    };el.addEventListener('input',update);el.addEventListener('change',update);
  });
}
function renderDiscordEvents(data, { staleError = null } = {}) {
  const top = document.getElementById('eventsTop');
  const events = data.scheduledEvents || [];
  const announcements = data.rules || [];
  const servers = data.servers || [];
  if (top) {
    const diagTimes = (data.diagnostics || []).map(d => d.updatedAt).filter(Boolean).map(t => new Date(t).getTime()).filter(Number.isFinite);
    const latestMs = diagTimes.length ? Math.max(...diagTimes) : null;
    const serverLabel = servers.length === 1 ? (servers[0].name || 'Server') : `${servers.length} servers`;
    top.innerHTML =
      ubStatusCell(`${events.length} server ${events.length === 1 ? 'event' : 'events'}`, `${announcements.length} ${announcements.length === 1 ? 'announcement' : 'announcements'} scheduled`, events.length ? 'healthy' : 'neutral') +
      ubStatusCell(escapeHTML(serverLabel), 'Synced from Discord') +
      ubStatusCell(latestMs ? escapeHTML(formatShortDateTime(new Date(latestMs))) : 'No runs yet', latestMs ? 'Latest announcement run' : 'Runs appear when announcements fire');
  }
  const host=document.getElementById('discordEvents');if(!host)return;
  const staleBanner = staleError
    ? `<div class="connection-lost-banner" role="alert"><span><strong>Showing previously loaded events.</strong> ${escapeHTML(staleError)}</span></div>`
    : '';
  host.innerHTML=`${staleBanner}<section class="ub-group"><div class="ub-group-head"><h2>Server events · ${events.length}</h2></div>${Object.entries(data.eventErrors||{}).map(([guild,error])=>`<div class="ac-note">${escapeHTML(servers.find(s=>s.id===guild)?.name||'Server')}: ${escapeHTML(error)}</div>`).join('')}<div class="ub-list glass">${events.map(e=>{const statusLabel=['','Scheduled','Active','Completed','Cancelled'][e.status]||'Unknown';return `<div class="ub-item"><div class="ub-item-main event-description"><span class="ub-item-icon" style="--brand:#0a84ff;"><i class="lucide" data-lucide="calendar-days"></i></span><span class="ub-item-text"><span class="ub-item-title">${escapeHTML(e.name)} <span class="badge">${escapeHTML(statusLabel)}</span></span><span class="ub-item-sub" title="${escapeHTML(new Date(e.scheduled_start_time).toLocaleString())}">${escapeHTML(servers.find(g=>g.id===e.guild_id)?.name||'Server')} · ${escapeHTML(formatShortDateTime(e.scheduled_start_time))}${e.description ? ` · ${escapeHTML(e.description)}` : ''}</span></span></div><button class="mini-btn auto-inline-action" type="button" data-event-announce="${escapeHTML(e.id)}" ${[1,2].includes(e.status)?'':'disabled'}>Add announcement</button></div>`;}).join('')||'<div class="placeholder">No Discord events found. Create an event in your server, then refresh.</div>'}</div></section>`;
  host.querySelectorAll('[data-event-announce]').forEach(btn=>btn.addEventListener('click',()=>{const event=data.scheduledEvents.find(e=>e.id===btn.dataset.eventAnnounce);openAutomationEditor({id:autoNewID(),name:event.name+' announcement',enabled:true,category:'events',trigger:{kind:'scheduledEvent',guildId:event.guild_id,eventId:event.id,eventOffsetSeconds:0},filterLogic:'all',filters:[],failurePolicy:'stopOnError',steps:[{id:autoNewID(),kind:'sendMessage',sendTarget:'specificChannel',channelId:'',content:'',embed:{title:event.name+' is now live!',description:'{eventDescription}\n\n[View event]({eventURL})',imageURL:event.image?`https://cdn.discordapp.com/guild-events/${event.id}/${event.image}.png`:null}}]},'events',true);}));
  document.getElementById('eventsRefresh').onclick=async()=>{
    try{
      await loadAutomations('events');
      setMessage('', '');
      renderAutomationsView('events');
    }catch(e){
      if (e?.stale) return;
      const msg = requestErrorText(e, 'Could not refresh events.');
      if (automationData.events) renderDiscordEvents(automationData.events, { staleError: msg });
      else setMessage(msg, 'error');
    }
  };
}
function automationTimingSummary(rule, data) {
  const trigger = rule.trigger || {};
  if (trigger.kind === 'scheduledEvent') {
    const event = (data?.scheduledEvents || []).find(e => e.id === trigger.eventId && e.guild_id === trigger.guildId);
    const date = trigger.eventCustomTime || (event && new Date(new Date(event.scheduled_start_time).getTime() + (trigger.eventOffsetSeconds || 0) * 1000));
    return (event?.name || 'Discord event') + (date ? ' · Announces ' + formatShortDateTime(date) : ' · Event unavailable');
  }
  if (trigger.kind === 'schedule' && trigger.schedule) {
    const schedule = trigger.schedule;
    return formatShortDateTime(schedule.startAt, schedule.timeZone) + ' (' + schedule.timeZone + ') · ' + schedule.repeatKind;
  }
  return AUTO_TRIGGER_LABELS[trigger.kind] || trigger.kind || 'Trigger';
}
// The journal owns execution history. Its cooldown is also mirrored to the
// analytics log with an unrelated UUID. Never join on rule name or proximity.
function automationRuns(data) {
  const runs = data.diagnostics || [];
  const journalSkips = runs.some(r => r.skipReason === 'cooldown' || r.errors?.includes('Skipped: cooldown'));
  const legacy = (data.history || []).filter(r => r.status?.startsWith('Skipped') &&
    !(journalSkips && r.status === 'Skipped: cooldown')).map(r => ({
    id: 'log-' + r.id, ruleName:r.ruleName, ruleId:r.ruleId, updatedAt:r.timestamp, status:'Skipped',
    skipReason:r.status === 'Skipped: cooldown' ? 'cooldown' : null, reason:r.status
  }));
  return runs.concat(legacy);
}

function automationHistoryRecord(category, data, run) {
  const rule = data.rules?.find(item => item.id === run.ruleId);
  const guild = data.servers?.find(item => item.id === run.guildId);
  const context = data.serverContext;
  const channels = data.textChannelsByServer?.[run.guildId] || context?.textChannels || [];
  const channel = id => channels.find(c => c.id === id) || context?.voiceChannels?.find(c => c.id === id);
  const source = channel(run.channelId);
  const status = run.status;
  const traces = run.traces || [];
  const errors = status === 'Skipped' ? [] : (run.errors || []).map(runDiagnosticText);
  const steps = [];
  if (run.triggerKind) steps.push({ name:'Trigger', detail:AUTO_TRIGGER_LABELS[run.triggerKind] || run.triggerKind, status:'Success' });
  const conditions = {all:'All conditions matched', any:'At least one condition matched', none:'No conditions matched'};
  if (run.matchedFilterLogic) steps.push({name:'Conditions', detail:conditions[run.matchedFilterLogic], status:'Success'});
  const results = {
    addRole:'Role assigned', removeRole:'Role removed', timeout:'Member timed out', removeTimeout:'Timeout removed',
    ban:'Member banned', kick:'Member kicked', moveVoice:'Member moved', delete:'Message deleted', react:'Reaction added',
    logged:'Log entry written', webhook:'Webhook called', directMessage:'Direct message step completed',
    matched:'Conditions matched', unmatched:'Conditions did not match', selected:'Branch selected',
    inactive:'Branch inactive', noAction:'No action taken'
  };
  const refused = traces.some(t => t.kind === 'sendMessage' && t.responseStatus === 403);
  const actions = [];
  for (const trace of traces) {
    const name = AUTO_STEP_LABELS[trace.kind] || trace.kind;
    const destination = channel(trace.destinationId);
    let detail = results[trace.outcome];
    if (trace.outcome === 'sent') detail = destination ? 'Message sent to #' + destination.name : 'Message sent';
    const branch = ['branch','otherwise','endBranch'].includes(trace.kind);
    const failed = trace.outcome === 'failed' || (!trace.outcome && !trace.executed && run.errors?.includes(trace.detail));
    // Older control-flow markers were always executed, even for the idle arm.
    const inactive = !trace.outcome && branch && ['Otherwise skipped','Skipped: parent branch inactive'].includes(trace.detail);
    const skipped = inactive || ['inactive','noAction'].includes(trace.outcome) || (!failed && trace.executed === false);
    if (detail && !branch && !skipped && !failed) actions.push(detail);
    const waiting = status === 'Waiting' && trace === traces.at(-1) && trace.kind === 'delay';
    steps.push({name, detail:failed ? 'Failed' : detail || runDiagnosticText(trace.detail) || (skipped ? 'Skipped' : 'Completed'),
      status:failed ? 'Failed' : skipped ? 'Skipped' : waiting ? 'Waiting' : 'Success'});
  }
  if (run.pendingKind) steps.push({name:AUTO_STEP_LABELS[run.pendingKind] || run.pendingKind,
    detail:status === 'Needs review' ? 'Result unconfirmed' : 'In progress', status});
  const completed = traces.filter(t => t.executed && t.outcome !== 'inactive' && t.outcome !== 'noAction').length;
  const outcome = ({
    Success:actions.length === 1 ? actions[0] : actions.length > 1 ? actions.length + ' actions completed'
      : completed ? completed + (completed === 1 ? ' step completed' : ' steps completed') :
      traces.length ? 'No actions taken' : 'Run completed',
    Failed:refused ? 'Discord refused the message' : errors[0] || 'Run failed',
    Skipped:run.skipReason === 'cooldown' || run.errors?.includes('Skipped: cooldown') ? 'Cooldown active' : runDiagnosticText(run.reason) || 'Rule skipped',
    Waiting:run.wakeAt ? 'Scheduled for ' + formatShortDateTime(run.wakeAt) : 'Waiting for the next step',
    Running:run.pendingKind ? AUTO_STEP_LABELS[run.pendingKind] : 'Execution in progress',
    'Needs review':'Action result unconfirmed'
  })[status] || 'Outcome unavailable';
  const facts = [
    ['Server', guild?.name], ['Channel', source && '#' + source.name],
    ['Current rule', rule ? (rule.name !== run.ruleName ? rule.name : '') : run.ruleId ? 'No longer available' : '']
  ];
  const diagnostic = {
    ruleId:run.ruleId, updatedAt:run.updatedAt, status, trigger:run.triggerKind, skipReason:run.skipReason,
    matchedFilterLogic:run.matchedFilterLogic, durationMS:run.durationMS, wakeAt:run.wakeAt, pending:run.pendingKind,
    steps:traces.map(t => ({kind:t.kind, executed:t.executed, outcome:t.outcome,
      responseStatus:t.responseStatus, detail:runDiagnosticText(t.detail)})), errors
  };
  return {
    key:run.id, title:run.ruleName || rule?.name || 'Untitled rule', timestamp:run.updatedAt, timeLabel:'Updated',
    durationMS:run.durationMS, status, outcome, facts, steps, diagnostic,
    guidance:status === 'Needs review' ? 'Check Discord before taking further action. SwiftBot held this run to avoid repeating an action.'
      : refused ? 'Check that SwiftBot can view the destination and send messages there.'
      : errors.slice(status === 'Failed' ? 1 : 0).join(' '),
    actions:rule ? [{label:'Edit rule', perform:() => {
      const current = automationData[category]?.rules.find(item => item.id === run.ruleId);
      if (current) openAutomationEditor(structuredClone(current), category, false);
      else setMessage('This rule is no longer available.', 'error');
    }}] : []
  };
}

function renderAutomationHistory(category,data) {
  const host = document.getElementById(category + 'History');
  if (!host) return;
  const empty = category === 'events' ? 'Scheduled announcements will appear here.'
    : category === 'moderation' ? 'Moderation runs will appear here. Enforcement events are listed below.'
    : 'No runs yet. Results appear here when a rule triggers.';
  renderRunHistory(host, {title:'Recent runs', empty, section:true,
    records:automationRuns(data).map(run => automationHistoryRecord(category,data,run))});
}
