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
