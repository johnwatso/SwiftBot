// Activity feed view module: unified runtime feed, filters, search, export, and lifecycle-managed refresh.

    // The unified feed from /api/activity (ActivityFeed in the app). Filter
    // chips follow the native Activity view: errors and warnings can be shown
    // on their own, and system lines about Discord count as Gateway.
    const ACTIVITY_FILTERS = [
      { id: 'commands', label: 'Commands', icon: 'terminal' },
      { id: 'gateway', label: 'Gateway', icon: 'radio-tower' },
      { id: 'system', label: 'System', icon: 'file-text' },
      { id: 'mesh', label: 'Mesh', icon: 'network' },
      { id: 'audit', label: 'Audit', icon: 'shield-check' },
      { id: 'errors', label: 'Errors', icon: 'octagon-x' },
      { id: 'warnings', label: 'Warnings', icon: 'triangle-alert' }
    ];
    const ACTIVITY_CATEGORIES = {
      command: ['terminal', '#5865f2'], gateway: ['radio-tower', '#5865f2'], voice: ['users', '#ec4899'],
      mesh: ['network', '#14b8a6'], patchy: ['package-check', '#f97316'], ai: ['sparkles', '#a855f7'],
      wiki: ['scan-search', '#a16207'], swiftMiner: ['pickaxe', '#10b981'], audit: ['shield-check', '#8b5cf6'],
      system: ['info', '#8e8e93']
    };
    let activityData = null;
    let activityLimit = 400;
    let activitySearchText = '';
    let activityFilters = (() => {
      try {
        const saved = JSON.parse(localStorage.getItem('swiftbot.activity.filters') || 'null');
        if (Array.isArray(saved)) return new Set(saved);
      } catch {}
      return new Set(ACTIVITY_FILTERS.map(f => f.id));
    })();

    async function loadActivity() {
      const host = document.getElementById('logsPanels');
      if (!activityData) readNotice(host, 'activity');
      try {
        activityData = await SwiftBotAPI.getJSON(`/api/activity?limit=${activityLimit}`, { channel: 'activity' });
        readNotice(host);
      } catch (error) {
        if (!error.stale) readNotice(host, 'activity', { stale: !!activityData, retry: refreshActivity });
        throw error;
      }
      return activityData;
    }

    function activityMatchesFilter(entry) {
      const f = activityFilters;
      if (!f.size) return false;
      const isError = entry.level === 'error', isWarning = entry.level === 'warning';
      if (entry.kind === 'command') return (isError && f.has('errors')) || f.has('commands');
      if (entry.kind === 'mesh' || entry.kind === 'audit') {
        return (isError && f.has('errors')) || (isWarning && f.has('warnings')) || f.has(entry.kind);
      }
      const bucket = entry.category === 'gateway' ? 'gateway' : 'system';
      return (isError && f.has('errors')) || (isWarning && f.has('warnings')) || f.has(bucket);
    }

    function visibleActivityEntries() {
      const q = activitySearchText.trim().toLowerCase();
      return (activityData?.entries || []).filter(e => activityMatchesFilter(e) && (!q || `${e.title} ${e.detail || ''}`.toLowerCase().includes(q)));
    }

    async function refreshActivity() {
      try {
        await loadActivity();
        if (currentView === 'activity') renderActivityView();
      } catch { /* loadActivity owns the local retry. */ }
    }

    function scheduleActivityRefresh() {
      SwiftBotLifecycle.clearViewTimers('activity');
      SwiftBotLifecycle.setViewInterval('activity', () => {
        if (!document.hidden) refreshActivity();
      }, 15000);
    }

    function renderActivityView() {
      const top = document.getElementById('logsTop');
      const panels = document.getElementById('logsPanels');
      const chips = document.getElementById('activityFilters');
      if (!top || !panels || !chips) return;
      if (!activityData) {
        refreshActivity();
        return;
      }
      scheduleActivityRefresh();

      const entries = activityData.entries || [];
      const today = new Date().toDateString();
      const todayEntries = entries.filter(e => new Date(e.time).toDateString() === today);
      const errors = todayEntries.filter(e => e.level === 'error').length;
      const warnings = todayEntries.filter(e => e.level === 'warning').length;
      const commandsToday = todayEntries.filter(e => e.kind === 'command').length;
      top.innerHTML = [
        ubStatusCell(`${Number(dashboardStatus?.gatewayEventCount || 0).toLocaleString()} gateway events`, 'Since SwiftBot last started',
          String(dashboardStatus?.botStatus || '').toLowerCase() === 'running' ? 'healthy' : 'neutral'),
        ubStatusCell(`${commandsToday} ${commandsToday === 1 ? 'command' : 'commands'} today`, todayEntries.some(e => e.kind === 'command' && e.level === 'error') ? 'Some failed' : 'All succeeded'),
        ubStatusCell(errors || warnings ? `${errors} ${errors === 1 ? 'error' : 'errors'} · ${warnings} ${warnings === 1 ? 'warning' : 'warnings'}` : 'No problems today',
          'In today’s activity', errors ? 'critical' : warnings ? 'warning' : 'healthy')
      ].join('');

      if (!chips.childElementCount) {
        chips.innerHTML = ACTIVITY_FILTERS.map(f => `
          <button type="button" class="filter-chip" data-activity-filter="${f.id}">
            <i class="lucide" data-lucide="${f.icon}"></i>${f.label}
          </button>`).join('') +
          '<button type="button" class="tertiary-action" data-activity-all></button>';
        chips.addEventListener('click', event => {
          const button = event.target.closest('button');
          if (!button) return;
          const id = button.dataset.activityFilter;
          if (!id) activityFilters = activityFilters.size === ACTIVITY_FILTERS.length ? new Set() : new Set(ACTIVITY_FILTERS.map(f => f.id));
          else if (activityFilters.has(id)) activityFilters.delete(id);
          else activityFilters.add(id);
          try { localStorage.setItem('swiftbot.activity.filters', JSON.stringify([...activityFilters])); } catch {}
          renderActivityView();
        });
      }
      chips.querySelectorAll('[data-activity-filter]').forEach(button => {
        const on = activityFilters.has(button.dataset.activityFilter);
        button.classList.toggle('is-on', on);
        button.setAttribute('aria-pressed', String(on));
      });
      chips.querySelector('[data-activity-all]').textContent = activityFilters.size === ACTIVITY_FILTERS.length ? 'Deselect all' : 'Reset filters';

      const visible = visibleActivityEntries();
      const dayLabel = (d) => {
        const date = new Date(d);
        const yesterday = new Date(Date.now() - 86400000).toDateString();
        if (date.toDateString() === today) return 'Today';
        if (date.toDateString() === yesterday) return 'Yesterday';
        return date.toLocaleDateString(undefined, { weekday: 'long', day: 'numeric', month: 'long' });
      };
      const groups = [];
      visible.forEach(e => {
        const key = new Date(e.time).toDateString();
        let g = groups.find(x => x.key === key);
        if (!g) { g = { key, label: dayLabel(e.time), items: [] }; groups.push(g); }
        g.items.push(e);
      });
      const row = (e) => {
        const [icon, color] = ACTIVITY_CATEGORIES[e.category] || ACTIVITY_CATEGORIES.system;
        const clock = new Date(e.time).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit', second: '2-digit' });
        return `
          <div class="ub-item activity-row is-${e.level}${e.kind === 'command' && e.level === 'error' ? ' is-failed' : ''}">
            <span class="ub-item-icon" style="--brand:${color};"><i class="lucide" data-lucide="${icon}"></i></span>
            <span class="ub-item-text">
              <span class="ub-item-title">${(() => {
                // Audit titles arrive as "[Web Auth] Logged in"; show the source as a label.
                const m = /^\[([^\]]+)\]\s*(.*)$/.exec(e.title);
                return m ? `<span class="activity-source">${escapeHTML(m[1])}</span>${escapeHTML(m[2])}` : escapeHTML(e.title);
              })()}</span>
              ${e.detail ? `<span class="ub-item-sub">${escapeHTML(e.detail)}</span>` : ''}
            </span>
            ${e.level === 'error' ? '<span class="activity-level is-error">Error</span>' : e.level === 'warning' ? '<span class="activity-level is-warning">Warning</span>' : ''}
            <span class="ub-item-time" title="${escapeHTML(formatTime(e.time))}">${escapeHTML(clock)}</span>
          </div>`;
      };
      const hasMore = (activityData.totalCount || 0) > entries.length;
      panels.innerHTML = groups.length ? groups.map(g => `
        <section class="ub-group">
          <div class="ub-group-head"><h2>${escapeHTML(g.label)} · ${g.items.length}</h2></div>
          <div class="ub-list glass">${g.items.map(row).join('')}</div>
        </section>`).join('') + (hasMore ? `<div class="wiki-actions"><button id="activityMore" class="secondary-action" type="button">Show older activity</button></div>` : '')
        : `<div class="ub-empty glass">
             <div class="ub-empty-title">${!activityFilters.size ? 'Choose at least one filter' : activitySearchText.trim() ? 'Nothing matches your search' : 'No activity yet'}</div>
             <div class="ub-empty-sub">${activitySearchText.trim() ? 'Try a different word, or turn on more filters.' : 'Commands, sign-ins, setting changes and bot events show up here as they happen.'}</div>
           </div>`;
      panels.querySelector('#activityMore')?.addEventListener('click', async (e) => {
        e.currentTarget.disabled = true;
        activityLimit += 400;
        try { await loadActivity(); } catch {}
        renderActivityView();
      });
      const search = document.getElementById('activitySearch');
      if (search && !search.dataset.bound) {
        search.dataset.bound = 'true';
        search.addEventListener('input', () => { activitySearchText = search.value; renderActivityView(); });
      }
      const copy = document.getElementById('activityCopy');
      if (copy && !copy.dataset.bound) {
        copy.dataset.bound = 'true';
        copy.addEventListener('click', async () => {
          const text = visibleActivityEntries().map(e => `[${formatTime(e.time)}] [${e.kind}/${e.level}] ${e.title}${e.detail ? ` · ${e.detail}` : ''}`).join('\n');
          try { await navigator.clipboard.writeText(text); copy.innerHTML = '<i class="lucide" data-lucide="check"></i> Copied'; }
          catch { copy.textContent = 'Copy failed'; }
          refreshIcons();
          setTimeout(() => { copy.innerHTML = '<i class="lucide" data-lucide="copy"></i> Copy'; refreshIcons(); }, 1500);
        });
      }
      const clear = document.getElementById('activityClear');
      if (clear && !clear.dataset.bound) {
        clear.dataset.bound = 'true';
        clear.addEventListener('click', () => confirmDestructive('Clear all activity?',
          'Commands, system logs and audit entries will be removed. This can’t be undone.',
          'Clear', async () => {
            await postJSON('/api/activity/clear');
            try { await loadActivity(); } catch {}
            renderActivityView();
            setMessage('Activity cleared.', 'success');
          }));
      }
      refreshIcons();
    }


if (typeof SwiftBotLifecycle !== "undefined") {
  SwiftBotLifecycle.registerView("activity", {
    deactivate() { SwiftBotLifecycle.clearViewTimers('activity'); }
  });
}
