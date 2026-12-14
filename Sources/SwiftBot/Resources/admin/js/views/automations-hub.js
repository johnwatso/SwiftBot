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
    tab.classList.toggle('active', isActive);
    tab.setAttribute('aria-selected', String(isActive));
    tab.setAttribute('tabindex', isActive ? '0' : '-1');
  });

  // Show only the matching tab panel inside the single shared #automationsView shell.
  document.getElementById('automationsAllPanel')?.classList.toggle('hidden', activeTab !== 'all');
  document.getElementById('automationsRulesPanel')?.classList.toggle('hidden', activeTab !== 'rules');
  document.getElementById('moderationView')?.classList.toggle('hidden', activeTab !== 'moderation');
  document.getElementById('welcomeView')?.classList.toggle('hidden', activeTab !== 'welcome');
  document.getElementById('eventsView')?.classList.toggle('hidden', activeTab !== 'events');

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
  }
}

function setAutomationsHubMode(mode) {
  syncAutomationsHubShell(mode === 'all' ? 'all' : 'rules');
}

async function renderAutomationsAllTab() {
  const panel = document.getElementById('automationsAllPanel');
  if (!panel) return;
  await Promise.allSettled([
    automationData.automation ? Promise.resolve() : loadAutomations('automation'),
    automationData.moderation ? Promise.resolve() : loadAutomations('moderation'),
    automationData.events ? Promise.resolve() : loadAutomations('events'),
    welcomeData ? Promise.resolve() : loadWelcomeFlow()
  ]);

  const rulesList = automationData.automation?.rules || [];
  const modList = automationData.moderation?.rules || [];
  const eventsList = automationData.events?.rules || [];

  const items = [];
  rulesList.forEach((r) => items.push({
    id: r.id, kind: 'rules', typeLabel: 'Rule', name: r.name || 'Untitled',
    enabled: !!r.enabled, icon: AUTO_TRIGGER_ICONS[r.trigger?.kind] || 'zap', color: '#f59e0b',
    summary: automationPlainSummary(r, automationData.automation),
    open: () => openAutomationEditor(structuredClone(r), 'automation', false)
  }));
  modList.forEach((r) => items.push({
    id: r.id, kind: 'moderation', typeLabel: 'Moderation', name: r.name || 'Untitled',
    enabled: !!r.enabled, icon: AUTO_TRIGGER_ICONS[r.trigger?.kind] || 'shield', color: '#ef4444',
    summary: automationPlainSummary(r, automationData.moderation),
    open: () => openAutomationEditor(structuredClone(r), 'moderation', false)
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
    open: () => openAutomationEditor(structuredClone(r), 'events', false)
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

  panel.innerHTML = `
    <div id="automationsAllTop" class="ub-status glass">
      ${ubStatusCell(`${enabledCount} of ${items.length} enabled`, `${disabledCount} disabled`, enabledCount ? 'healthy' : 'neutral')}
      ${ubStatusCell(`${items.length} total automations`, typeCounts)}
      ${ubStatusCell(escapeHTML(lastActivityTitle), lastActivitySub)}
    </div>
    <div class="section-actions auto-toolbar">
      <input id="autoAllSearch" class="field-input" type="search" placeholder="Search all automations" aria-label="Search all automations" value="${escapeHTML(automationsAllSearch)}" style="flex:1;min-width:180px;">
      <select id="autoAllType" class="field-select" aria-label="Filter automation type" style="width:auto;">
        <option value="all" ${automationsAllType === 'all' ? 'selected' : ''}>All types (${items.length})</option>
        <option value="rules" ${automationsAllType === 'rules' ? 'selected' : ''}>Rules (${rulesList.length})</option>
        <option value="moderation" ${automationsAllType === 'moderation' ? 'selected' : ''}>Moderation (${modList.length})</option>
        <option value="welcome" ${automationsAllType === 'welcome' ? 'selected' : ''}>Welcome Flow (${WELCOME_TEMPLATES.length})</option>
        <option value="events" ${automationsAllType === 'events' ? 'selected' : ''}>Events (${eventsList.length})</option>
      </select>
    </div>
    <section class="ub-group">
      <div class="ub-group-head"><h2>All automations · ${filtered.length}${filtered.length !== items.length ? ` of ${items.length}` : ''}</h2></div>
      ${filtered.length ? `<div class="ub-list glass">${filtered.map((it, idx) => `
        <div class="ub-item${it.enabled ? '' : ' is-off'}">
          <button class="ub-item-main" type="button" data-auto-all-open="${idx}">
            <span class="ub-item-icon" style="--brand:${it.color};"><i class="lucide" data-lucide="${it.icon}"></i></span>
            <span class="ub-item-text">
              <span class="ub-item-title">${escapeHTML(it.name)} <span class="badge">${escapeHTML(it.typeLabel)}</span></span>
              <span class="ub-item-sub">${escapeHTML(it.summary)}</span>
            </span>
            ${operationalStatusBadge(it.enabled ? 'healthy' : 'disabled', it.enabled ? 'Enabled' : 'Disabled')}
            <i class="lucide ub-item-chevron" data-lucide="chevron-right"></i>
          </button>
        </div>`).join('')}</div>`
      : `<div class="ub-empty glass"><div class="ub-empty-title">No matching automations</div><div class="ub-empty-sub">Try clearing your search or choosing another automation type.</div></div>`}
    </section>`;

  panel.querySelector('#autoAllSearch')?.addEventListener('input', (e) => { automationsAllSearch = e.target.value; renderAutomationsAllTab(); });
  panel.querySelector('#autoAllType')?.addEventListener('change', (e) => { automationsAllType = e.target.value; renderAutomationsAllTab(); });
  panel.querySelectorAll('[data-auto-all-open]').forEach((btn) => {
    btn.addEventListener('click', () => { filtered[Number(btn.dataset.autoAllOpen)]?.open?.(); });
  });
  refreshIcons();
}

document.addEventListener('keydown', (event) => {
  const tab = event.target.closest?.('.auto-hub-tab');
  if (!tab) return;
  const bar = tab.closest('.auto-hub-tabs');
  if (!bar) return;
  const tabs = [...bar.querySelectorAll('.auto-hub-tab')];
  const idx = tabs.indexOf(tab);
  if (idx < 0) return;
  let next = -1;
  if (event.key === 'ArrowRight') next = (idx + 1) % tabs.length;
  else if (event.key === 'ArrowLeft') next = (idx - 1 + tabs.length) % tabs.length;
  else if (event.key === 'Home') next = 0;
  else if (event.key === 'End') next = tabs.length - 1;
  if (next >= 0) {
    event.preventDefault();
    tabs[next].focus();
    tabs[next].click();
  }
});

document.addEventListener('click', (event) => {
  const tab = event.target.closest('.auto-hub-tab');
  if (!tab) return;
  const targetTab = tab.dataset.autoTab;
  if (targetTab === 'all') {
    automationsHubMode = 'all';
    if (currentView !== 'automations') selectView('automations');
    else syncAutomationsHubShell('all');
  } else if (targetTab === 'rules') {
    automationsHubMode = 'rules';
    if (currentView !== 'automations') selectView('automations');
    else syncAutomationsHubShell('rules');
  } else if (targetTab === 'moderation') {
    selectView('moderation');
  } else if (targetTab === 'welcome') {
    selectView('welcome');
  } else if (targetTab === 'events') {
    selectView('events');
  }
});
