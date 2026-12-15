    let dashboardOverview = null;
    // The Overview re-renders every 15 seconds. Rewriting identical markup
    // reloads avatars and redraws icons, which flickers, so skip the write
    // when nothing changed. `key` covers markup with ticking time labels.
    function setHTMLIfChanged(node, html, key = html) {
      if (!node || node.renderKey === key) return false;
      node.renderKey = key;
      node.innerHTML = html;
      return true;
    }

    function voiceDuration(timestamp) {
      const minutes = Math.max(0, Math.floor((Date.now() - Date.parse(timestamp)) / 60000));
      if (!Number.isFinite(minutes)) return 'Duration unavailable';
      return minutes < 60 ? `${minutes}m in voice` : `${Math.floor(minutes / 60)}h ${minutes % 60}m in voice`;
    }

    function renderActiveVoice(list) {
      document.getElementById('activeVoiceCount').textContent = `${list?.length || 0} ${list?.length === 1 ? 'person' : 'people'}`;
      const node = document.getElementById('activeVoiceList');
      if (!node) return;
      if (!list || list.length === 0) {
        setHTMLIfChanged(node, `
          <div class="cv-empty-voice">
            <div class="cv-empty-voice-icon" aria-hidden="true">😴</div>
            <div class="cv-empty-voice-title">All quiet</div>
            <div class="cv-empty-voice-sub">No one is in voice right now.</div>
          </div>
        `);
        return;
      }

      const grouped = new Map();
      for (const item of list) {
        const key = `${item.channelName}||${item.serverName}`;
        if (!grouped.has(key)) grouped.set(key, []);
        grouped.get(key).push(item);
      }

      // Initial-letter bubble when there's no avatar or it fails to load,
      // tinted per member so neighbours don't all look the same.
      const hueFor = (id) => [...String(id || '')].reduce((h, c) => (h * 31 + c.charCodeAt(0)) % 360, 0);
      const blocks = [];
      for (const [key, members] of grouped.entries()) {
        const [channelName, serverName] = key.split('||');
        const tiles = members.map(member => {
          const name = member.username || 'Member';
          const initial = escapeHTML(name.trim().charAt(0).toUpperCase() || '?');
          return `
          <button class="vc-member" type="button" data-voice-user="${escapeHTML(member.userId)}" data-voice-guild="${escapeHTML(member.guildId || '')}">
            <span class="vc-avatar" style="--vc-hue:${hueFor(member.userId)};" aria-hidden="true">
              ${member.avatarURL ? `<img src="${escapeHTML(member.avatarURL)}" alt="" data-fallback="next-sibling">` : ''}
              <span class="vc-avatar-fallback">${initial}</span>
            </span>
            <span class="vc-name" title="${escapeHTML(name)}">${escapeHTML(name)}</span>
            <span class="vc-time">${member.joinedAt ? `<span data-voice-joined="${escapeHTML(member.joinedAt)}">${voiceDuration(member.joinedAt)}</span>` : escapeHTML(member.joinedText)}</span>
            <span class="visually-hidden">, actions</span>
            <i class="lucide vc-action-icon" data-lucide="ellipsis" aria-hidden="true"></i>
          </button>`;
        }).join('');
        blocks.push(`
          <div class="vc-channel">
            <div class="vc-channel-head">
              <i class="lucide" data-lucide="volume-2"></i>
              <span class="vc-channel-name">${escapeHTML(channelName)}</span>
              <span class="vc-channel-server">· ${escapeHTML(serverName)}</span>
            </div>
            <div class="vc-members">${tiles}</div>
          </div>
        `);
      }
      if (setHTMLIfChanged(node, blocks.join(''), JSON.stringify(list))) {
        node.querySelectorAll('[data-voice-user]').forEach(tile => {
          tile.addEventListener('click', () => {
            const member = list.find(item => item.userId === tile.dataset.voiceUser && item.guildId === tile.dataset.voiceGuild);
            if (member) openVoiceMemberActions(member);
          });
        });
        applyBrokenImageFallbacks(node);
        refreshIcons();
      }
    }

    function openVoiceMemberActions(member) {
      const name = member.username || 'Member';
      const location = `${member.channelName || 'Voice channel'} · ${member.serverName || 'Server'}`;
      showModal(`${name} · Voice`, `
        <div class="voice-member">
          <div class="ub-item-text">
            <div class="ub-item-title">${escapeHTML(name)}</div>
            <div class="ub-row-desc">Currently in ${escapeHTML(location)}.</div>
          </div>
        </div>
        <p class="ub-help">Choose a moderation action. Each action asks for confirmation before it reaches Discord.</p>
      `, `
        <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
        <button id="voiceDisconnect" class="secondary-action is-destructive" type="button"><i class="lucide" data-lucide="volume-x"></i> Disconnect</button>
        <button id="voiceKick" class="primary-action is-destructive" type="button"><i class="lucide" data-lucide="user-x"></i> Kick from server</button>
      `);
      document.getElementById('voiceDisconnect').addEventListener('click', () => confirmVoiceMemberAction(member, 'disconnect'));
      document.getElementById('voiceKick').addEventListener('click', () => confirmVoiceMemberAction(member, 'kick'));
      refreshIcons();
    }

    function confirmVoiceMemberAction(member, action) {
      const name = member.username || 'this member';
      const isKick = action === 'kick';
      const label = isKick ? 'Kick member' : 'Disconnect member';
      const detail = isKick
        ? `Kick <strong>${escapeHTML(name)}</strong> from this server? They can only return with a new invite.`
        : `Disconnect <strong>${escapeHTML(name)}</strong> from voice? They can join a voice channel again.`;
      confirmDestructive(label, detail, label, async () => {
        await postJSON('/api/voice/member/action', {
          guildID: member.guildId,
          userID: member.userId,
          action
        });
        setMessage(isKick ? `${name} was kicked from the server.` : `${name} was disconnected from voice.`, 'success');
        await loadOverview();
      });
    }

    function enterOverview({ initial }) {
      updateHomeGreeting();
      if (!currentUser) return;
      if (initial && dashboardOverview && !overviewRefreshFailed) loadOverviewUsage();
      else refreshOverview();
    }

    function reconcileOverviewHealth() {
      if (dashboardOverview && !overviewRefreshFailed) renderOverviewHealth(dashboardOverview.health);
    }

    let overviewRequest = null;
    let overviewSummary = null;
    let overviewUpdatedAt = 0;
    let overviewRefreshFailed = false;
    let overviewActivityFilter = 'all';
    let overviewUsage = null;
    let overviewUsageUpdatedAt = 0;
    let overviewUsageFailed = false;

    function updateOverviewFreshness() {
      const age = overviewUpdatedAt ? Math.floor((Date.now() - overviewUpdatedAt) / 1000) : null;
      const stale = overviewRefreshFailed || age === null || age >= 45;
      document.getElementById('overviewView').classList.toggle('overview-stale', stale);
      const elapsed = age < 60 ? `${age} second${age === 1 ? '' : 's'}` : `${Math.floor(age / 60)} minute${Math.floor(age / 60) === 1 ? '' : 's'}`;
      const updated = age === null ? 'No update received' : `Updated ${elapsed} ago`;
      document.getElementById('overviewFreshness').textContent = stale
        ? `${navigator.onLine ? 'Reconnecting' : 'Offline'} · ${updated}${age === null ? '' : ' · showing cached values'}` : updated;
      const overall = document.getElementById('opsOverall');
      overall.dataset.state = stale ? 'neutral' : overviewSummary?.state || 'neutral';
      document.getElementById('opsOverallTitle').textContent = stale ? 'Status unverified' : overviewSummary?.title || '';
      document.getElementById('connectionLostBanner')?.classList.toggle('hidden', !overviewRefreshFailed);
    }

    function loadOverview() {
      if (overviewRequest) return overviewRequest;
      overviewRequest = fetchOverview().finally(() => { overviewRequest = null; updateOverviewFreshness(); });
      updateOverviewFreshness();
      return overviewRequest;
    }

    async function fetchOverview() {
      try {
        const data = await SwiftBotAPI.getJSON('/api/overview', {
          signal: AbortSignal.timeout(12000), fallbackError: 'Overview unavailable'
        });
        renderHomeVitals(data);
        renderActiveVoice(data.activeVoice || []);
        dashboardOverview = data;
        renderOverviewHealth(data.health);
        renderOverviewActivity();
        updateSidebarAlerts();
        overviewUpdatedAt = Date.now();
        overviewRefreshFailed = false;
        return data;
      } catch (error) {
        overviewRefreshFailed = true;
        throw error;
      }
    }

    function updateHomeGreeting() {
      const greeting = document.getElementById('homeGreeting');
      const dateNode = document.getElementById('homeDate');
      if (!greeting || !dateNode) return;
      const now = new Date();
      const hour = now.getHours();
      const part = hour < 5 ? 'Good night' : hour < 12 ? 'Good morning' : hour < 18 ? 'Good afternoon' : 'Good evening';
      const name = (currentUser?.globalName || currentUser?.username || '').trim();
      greeting.textContent = name ? `${part}, ${name.split(' ')[0]}` : part;
      dateNode.textContent = now.toLocaleDateString(undefined, { weekday: 'long', month: 'long', day: 'numeric' })
        + ' · ' + now.toLocaleTimeString(undefined, { hour: 'numeric', minute: '2-digit' });
      const avatar = document.getElementById('homeAvatar');
      const source = document.getElementById('sidebarAvatar')?.getAttribute('src');
      if (avatar) {
        if (source) avatar.src = source;
        avatar.style.display = source ? '' : 'none';
      }
    }

    // ---- Overview at-a-glance chips ----
    function renderHomeVitals(data) {
      const host = document.getElementById('homeVitals');
      if (!host) return;
      const metric = (title) => (data.metrics || []).find(m => m.title === title);
      const chip = ({ label, value, state, view, scrollTo }) => {
        const dot = state ? `<span class="ops-dot" data-state="${state}"></span>` : '';
        const body = `${dot}<strong>${escapeHTML(value)}</strong> <span class="home-vital-soft">${escapeHTML(label)}</span>`;
        if (view) return `<button class="home-vital" type="button" data-vital-view="${view}">${body}</button>`;
        if (scrollTo) return `<button class="home-vital" type="button" data-vital-scroll="${scrollTo}">${body}</button>`;
        return `<span class="home-vital">${body}</span>`;
      };
      const chips = [];

      const bot = metric('Bot Status');
      if (bot) {
        const value = String(bot.value || '');
        const state = /running/i.test(value) ? 'healthy' : /connect/i.test(value) ? 'warning' : 'neutral';
        chips.push(chip({ value, label: bot.subtitle && bot.subtitle !== '--' ? bot.subtitle : '', state }));
      }
      const servers = metric('Servers Connected');
      if (servers) chips.push(chip({ value: servers.value, label: Number(servers.value) === 1 ? 'server' : 'servers' }));
      const inVoice = (data.activeVoice || []).length;
      chips.push(chip({ value: String(inVoice), label: 'in voice', scrollTo: 'overviewPanelActiveVoice' }));
      const commands = metric('Commands Run');
      if (commands) chips.push(chip({ value: commands.value, label: Number(commands.value) === 1 ? 'command' : 'commands', view: 'commands' }));
      const recordings = metric('New Recordings');
      if (recordings) chips.push(chip({ value: recordings.value, label: Number(recordings.value) === 1 ? 'new recording' : 'new recordings', view: 'recordings' }));
      const errors = Number(data.botInfo?.errors) || 0;
      if (errors) chips.push(chip({ value: String(errors), label: errors === 1 ? 'error' : 'errors', state: 'warning', view: 'activity' }));

      setHTMLIfChanged(host, chips.join(''));
    }

    document.getElementById('homeVitals')?.addEventListener('click', (event) => {
      const target = event.target.closest('[data-vital-view], [data-vital-scroll]');
      if (!target) return;
      if (target.dataset.vitalView) selectView(target.dataset.vitalView);
      else document.getElementById(target.dataset.vitalScroll)?.scrollIntoView({ behavior: prefersReducedMotion() ? 'instant' : 'smooth', block: 'center' });
    });

    // ---- Overview health (mirrors the native Overview) ----
    const opsActivityTones = {
      join: 'healthy', leave: 'critical', move: 'info', command: 'info', commandFailed: 'critical',
      info: 'neutral', warning: 'warning', error: 'critical', patchy: 'info'
    };
    const opsSeveritySymbols = { critical: 'octagon-alert', warning: 'triangle-alert', info: 'info' };

    // Operational status taxonomy (OPERATIONAL_STATUS, normalizeOperationalStatus,
    // operationalStatusBadge, readableOverviewOverall) is provided by /js/status.js.

    // Interpret the shared health snapshot without changing its diagnostics.
    function readableOverviewStatus(tile, data) {
      const result = { ...tile };
      const botState = String(data?.botInfo?.state || '').toLowerCase();
      const connected = botState === 'running' || botState === 'connected';
      switch (tile.id) {
        case 'discord': {
          result.title = 'Discord';
          result.icon = 'cloud';
          if (botState === 'reconnecting' || botState === 'connecting') {
            result.value = botState === 'reconnecting' ? 'Reconnecting' : 'Connecting';
            result.detail = 'Waiting for the Discord connection.';
            result.state = 'warning';
          } else if (botState === 'stopped') {
            result.value = 'Not connected';
            result.detail = 'Start the bot to connect to Discord.';
            result.state = 'neutral';
          } else if (tile.state === 'critical') {
            result.value = connected ? 'Limited access' : 'Unavailable';
            result.detail = connected ? 'Connected, but requests to Discord are failing.' : 'Unable to reach Discord. Review the connection details.';
          } else if (connected) {
            result.value = 'Connected';
            result.detail = 'Receiving activity from Discord.';
          } else {
            result.value = 'Not confirmed';
            result.detail = 'Waiting for connection information.';
            result.state = 'neutral';
          }
          break;
        }
        case 'gateway-latency':
          result.title = 'Connection quality';
          result.icon = 'wifi';
          if (['stopped', 'connecting', 'reconnecting'].includes(botState)) {
            result.value = botState === 'stopped' ? 'Not connected' : 'Waiting';
            result.detail = 'Measured when the bot connects to Discord.';
            result.state = 'neutral';
          } else if (!/^\d+(?:\.\d+)? ms$/.test(tile.value || '')) {
            result.value = 'Not measured';
            result.detail = 'Waiting for a connection check.';
          } else {
            result.value = tile.state === 'healthy' ? 'Responsive' : tile.state === 'neutral' ? 'Not confirmed' : 'Slow';
            result.detail = `Discord connection check: ${tile.value}.`;
          }
          break;
        case 'cluster-role': {
          result.title = 'Mac role';
          result.icon = 'monitor';
          const role = String(tile.value || '').toLowerCase().replace(/[ -]/g, '');
          if (role === 'standalone') { result.value = 'Independent'; result.detail = 'Runs the bot on its own.'; }
          else if (role === 'primary' || role === 'leader') { result.value = 'Primary'; result.detail = 'Runs the bot and sends Discord replies.'; }
          else if (role === 'standby' || role === 'failover') { result.value = 'Backup'; result.detail = 'Monitors the primary and can take over.'; }
          else if (role === 'worker') { result.value = 'Helper'; result.detail = 'Processes work for the primary; sends no replies.'; }
          else { result.value = 'Not confirmed'; result.detail = 'Waiting for this Mac’s role.'; result.state = 'neutral'; }
          if (tile.state === 'warning' || tile.state === 'critical') result.detail += ' Check SwiftMesh for connection issues.';
          break;
        }
        case 'throughput': {
          result.title = 'Bot activity';
          result.icon = 'activity';
          const match = String(tile.value || '').match(/^(\d+(?:\.\d+)?)\/min$/);
          if (!match) { result.value = 'Not measured'; result.detail = 'Waiting for activity information.'; result.state = 'neutral'; }
          else if (Number(match[1]) === 0) { result.value = 'Quiet'; result.detail = 'No events in the last 5 minutes.'; }
          else { result.value = `${Number(match[1]).toLocaleString()} per minute`; result.detail = 'Events averaged over the last 5 minutes.'; }
          break;
        }
      }
      return result;
    }

    function renderOverviewHealth(health) {
      const panel = document.getElementById('opsPanel');
      if (!panel) return;
      panel.classList.toggle('hidden', !health);
      if (!health) { overviewSummary = null; return; }

      const attention = (health.attention || []).slice();
      // Surface real backend-reported service failures already loaded on the client.
      if (Array.isArray(patchyData?.targets)) {
        const failedPatchy = patchyData.targets.filter(t => t.isEnabled && /^failed/i.test(t.lastStatus || ''));
        if (failedPatchy.length && !attention.some(a => a.id === 'patchy-failing')) {
          const first = failedPatchy[0];
          attention.push({
            id: 'patchy-failing',
            title: `Patchy — ${first.source}${first.githubRepo ? ` (${first.githubRepo})` : ''}`,
            detail: failedPatchy.length > 1 ? `${first.lastStatus} (+${failedPatchy.length - 1} more)` : first.lastStatus,
            severity: 'critical'
          });
        }
      }
      if (Array.isArray(sweepData?.recentReports)) {
        const failedPolicies = new Map();
        sweepData.recentReports.forEach(r => { if (!failedPolicies.has(r.policyID)) failedPolicies.set(r.policyID, r); });
        const sweepErr = Array.from(failedPolicies.values()).find(r => r.error);
        if (sweepErr && !attention.some(a => a.id === 'sweep-failing')) {
          attention.push({
            id: 'sweep-failing',
            title: `Sweep — ${sweepErr.policyName || 'Channel cleanup'}`,
            detail: sweepErr.error,
            severity: 'warning'
          });
        }
      }

      const effectiveState = attention.some(a => a.severity === 'critical') ? 'critical'
        : attention.length ? 'warning' : (health.state || 'neutral');
      overviewSummary = {
        state: effectiveState,
        title: readableOverviewOverall({ ...health, state: effectiveState }, attention.length)
      };
      updateOverviewFreshness();

      const tileHTML = tile => `
        <div class="ops-tile" data-state="${escapeHTML(tile.state)}">
          <div class="ops-tile-head">
            <span class="ops-chip"><i class="lucide" data-lucide="${escapeHTML(tile.icon)}"></i></span>
            <span class="ops-tile-title">${escapeHTML(tile.title)}</span>
            <span class="ops-dot"></span>
          </div>
          <div class="ops-tile-value">${escapeHTML(tile.value)}</div>
          <div class="ops-tile-detail" title="${escapeHTML(tile.detail)}">${escapeHTML(tile.detail)}</div>
        </div>`;
      const extraRowHTML = tile => `
        <div class="ops-extra-row" data-state="${escapeHTML(tile.state)}">
          <span class="ops-extra-key"><span class="ops-dot"></span>${escapeHTML(tile.title)}</span>
          <span class="ops-extra-val">${escapeHTML(tile.value)}</span>
          <span class="ops-extra-detail" title="${escapeHTML(tile.detail)}">${escapeHTML(tile.detail)}</span>
        </div>`;
      const essentialIDs = ['discord', 'gateway-latency', 'cluster-role', 'throughput'];
      const tiles = health.tiles || [];
      setHTMLIfChanged(document.getElementById('opsTiles'), essentialIDs.map(id => tiles.find(t => t.id === id)).filter(Boolean).map(tile => readableOverviewStatus(tile, dashboardOverview)).map(tileHTML).join(''));
      // Show only non-duplicated extra diagnostics in Details.
      const extraTiles = tiles.filter(t => !essentialIDs.includes(t.id));
      setHTMLIfChanged(document.getElementById('opsExtraTiles'), extraTiles.map(extraRowHTML).join(''));
      const diagDetails = document.getElementById('opsDiagnostics');
      if (diagDetails) {
        diagDetails.classList.toggle('hidden', !extraTiles.length);
        if (!diagDetails.dataset.toggleBound) {
          diagDetails.dataset.toggleBound = 'true';
          diagDetails.addEventListener('toggle', () => {
            const lbl = diagDetails.querySelector('.ops-diag-label');
            if (lbl) lbl.textContent = diagDetails.open ? 'Hide details' : 'Show details';
          });
        }
      }

      const inlineAttention = document.getElementById('opsAttentionInline');
      const attentionHTML = attention.length
        ? attention.map(item => {
          const destination = overviewAttentionDestination(item.id);
          return `
          <div class="ops-attention" data-state="${escapeHTML(item.severity)}">
            <i class="lucide" data-lucide="${opsSeveritySymbols[item.severity] || 'info'}"></i>
            <div>
              <div class="ops-attention-title">${escapeHTML(item.title)}</div>
              <div class="ops-attention-detail">${escapeHTML(item.detail)}</div>
            </div>
            <button type="button" class="ops-review" data-review-view="${destination.view}" ${destination.filter ? `data-review-filter="${destination.filter}"` : ''}>${destination.label} <i class="lucide" data-lucide="chevron-right" aria-hidden="true"></i></button>
          </div>`; }).join('') : '';
      inlineAttention.classList.toggle('hidden', !attention.length);
      setHTMLIfChanged(inlineAttention, attentionHTML);
      refreshIcons();
    }

    function overviewAttentionDestination(id) {
      if (id.startsWith('cluster-')) return { view: 'swiftmesh', label: 'Review nodes' };
      if (id === 'patchy-targets' || id === 'patchy-failing') return { view: 'patchy', label: 'Open Patchy' };
      if (id === 'sweep-failing') return { view: 'sweep', label: 'Open Sweep' };
      if (id === 'rules') return { view: 'automations', label: 'Review automations' };
      if (id === 'failed-commands') return { view: 'activity', label: 'Review failures', filter: 'errors' };
      if (id === 'gateway-status') return { view: 'settings', label: 'Review bot' };
      if (id === 'gateway-close' || id === 'latency') return { view: 'activity', label: 'Review gateway', filter: 'gateway' };
      return { view: 'activity', label: 'Review activity' };
    }
    document.getElementById('opsAttentionInline').addEventListener('click', event => {
      const button = event.target.closest('[data-review-view]');
      if (!button) return;
      if (button.dataset.reviewView === 'activity') {
        activityFilters = new Set(button.dataset.reviewFilter ? [button.dataset.reviewFilter] : ACTIVITY_FILTERS.map(f => f.id));
        activitySearchText = '';
      }
      selectView(button.dataset.reviewView);
    });

    function renderOverviewActivity() {
      const data = dashboardOverview;
      if (!data) return;
      const items = Array.isArray(data.health?.activity) ? data.health.activity : [
        ...(data.recentVoice || []).map((item, i) => ({ id: `voice-${i}`, title: 'Voice activity', detail: item.description, timeText: item.timeText, icon: 'audio-waveform', tone: 'join' })),
        ...(data.recentCommands || []).map((item, i) => ({ id: `command-${i}`, title: item.ok ? 'Command Executed' : 'Command Failed', detail: item.title, timeText: item.timeText, icon: 'terminal', tone: item.ok ? 'command' : 'commandFailed' }))
      ];
      const matches = items.filter(item => overviewActivityFilter === 'all'
        || overviewActivityFilter === 'voice' && ['join', 'leave', 'move'].includes(item.tone)
        || overviewActivityFilter === 'commands' && ['command', 'commandFailed'].includes(item.tone)
        || overviewActivityFilter === 'errors' && ['commandFailed', 'error', 'warning'].includes(item.tone));
      matches.sort((a, b) => (Date.parse(b.timestamp) || 0) - (Date.parse(a.timestamp) || 0));
      const shown = matches.slice(0, 6);
      if (!setHTMLIfChanged(document.getElementById('opsActivity'), shown.length ? shown.map(item => `
        <div class="ops-activity" data-state="${opsActivityTones[item.tone] || 'neutral'}">
          <span class="ops-chip"><i class="lucide" data-lucide="${escapeHTML(item.icon)}"></i></span>
          <div class="ops-activity-text"><div class="ops-activity-title">${escapeHTML(item.title)}</div><div class="ops-activity-detail">${escapeHTML(item.detail)}</div></div>
          <span class="ops-activity-time" ${item.timestamp ? `data-ops-time="${escapeHTML(item.timestamp)}"` : ''}>${item.timestamp ? relativeTime(item.timestamp) : escapeHTML(item.timeText || '')}</span>
        </div>`).join('') : '<div class="ops-empty"><strong>No matching activity</strong>New events will appear here.</div>',
        JSON.stringify(shown))) return;
      refreshIcons();
    }
    const overviewFilters = document.getElementById('overviewActivityFilters');
    bindChoiceKeys(overviewFilters);
    overviewFilters.addEventListener('click', event => {
      const button = event.target.closest('[data-activity-filter]');
      if (!button) return;
      overviewActivityFilter = button.dataset.activityFilter;
      document.querySelectorAll('#overviewActivityFilters [data-activity-filter]').forEach(node => node.setAttribute('aria-pressed', String(node === button)));
      bindChoiceKeys(overviewFilters);
      renderOverviewActivity();
    });

    let overviewUsageRequest = null;
    // Last attempt, successful or not, so a slow or failing analytics build
    // is retried once a minute rather than on every 15-second tick.
    let overviewUsageAttemptAt = 0;
    function loadOverviewUsage() {
      if (overviewUsageRequest) return overviewUsageRequest;
      overviewUsageAttemptAt = Date.now();
      const metrics = document.getElementById('weeklyMetrics');
      overviewUsageRequest = (async () => {
        try {
          const usage = await SwiftBotAPI.getJSON('/api/analytics?period=7d', {
            signal: AbortSignal.timeout(30000), fallbackError: 'Usage unavailable'
          });
          if (!usage) throw new Error('Usage unavailable');
          overviewUsage = usage;
          overviewUsageUpdatedAt = Date.now();
          overviewUsageFailed = false;
          readNotice(metrics);
        } catch {
          overviewUsageFailed = true;
          readNotice(metrics, 'weekly activity', { stale: !!overviewUsage, retry: loadOverviewUsage });
        }
        finally { renderOverviewWeekly(); }
      })().finally(() => { overviewUsageRequest = null; });
      return overviewUsageRequest;
    }
    function refreshOverview() { return Promise.allSettled([loadOverview(), loadOverviewUsage()]); }
    // Overview's clocks and polling run only while it is showing: SwiftBotLifecycle clears these
    // timers when another view opens. Every element they update lives inside #overviewView.
    function tickOverviewClocks() {
      updateOverviewFreshness();
      if (overviewUsageUpdatedAt && Date.now() - overviewUsageUpdatedAt >= 90000) renderOverviewWeekly();
      document.querySelectorAll('[data-voice-joined]').forEach(node => { node.textContent = voiceDuration(node.dataset.voiceJoined); });
    }
    SwiftBotLifecycle.registerView('overview', {
      activate() {
        tickOverviewClocks();
        SwiftBotLifecycle.setViewInterval('overview', tickOverviewClocks, 1000);
        SwiftBotLifecycle.setViewInterval('overview', () => {
          if (currentUser && document.visibilityState === 'visible') {
            document.querySelectorAll('[data-ops-time]').forEach(node => { node.textContent = relativeTime(node.dataset.opsTime); });
            loadOverview().catch(() => {});
            if (Date.now() - overviewUsageAttemptAt >= 60000) loadOverviewUsage();
          }
        }, 15000);
        SwiftBotLifecycle.setViewInterval('overview', () => {
          if (document.visibilityState === 'visible') updateHomeGreeting();
        }, 30000);
      }
    });
    document.addEventListener('visibilitychange', () => {
      if (document.visibilityState === 'visible' && SwiftBotLifecycle.getActiveView() === 'overview') refreshOverview();
    });
    window.addEventListener('online', () => { if (SwiftBotLifecycle.getActiveView() === 'overview') refreshOverview(); });
    window.addEventListener('offline', () => {
      if (SwiftBotLifecycle.getActiveView() !== 'overview') return;
      overviewRefreshFailed = true;
      updateOverviewFreshness();
    });
    document.getElementById('connectionRetryBtn')?.addEventListener('click', () => { refreshOverview(); });

    // Weekly overview uses its own rolling seven-day snapshot.
    function overviewWeeklyHighlights(period) {
      const totals = period.totals || {};
      const count = value => Number(value).toLocaleString();
      const candidates = [];
      // Compare relative usage within each feature, since a spoken message,
      // a clip and an hour in voice are different units. No slot is reserved.
      const usage = (key, amount, reference, item) => {
        if (!(amount > 0)) return;
        candidates.push({ ...item, key, score: 200 + Math.min(700, 80 * Math.log2(1 + amount / reference)) });
      };
      const change = (key, current, previous, minimumDifference, label, unit, series) => {
        if (!(current > 0)) return;
        const difference = current - previous;
        if (Math.abs(difference) < minimumDifference) return;
        const percent = previous > 0 ? difference / previous * 100 : null;
        if (percent !== null && Math.abs(percent) < 10) return;
        const format = value => unit === 'time' ? anDuration(value) : `${count(value)} ${unit}`;
        candidates.push({ key, series, score: 350 + Math.min(150, Math.abs(percent ?? 100)), label,
          value: percent === null ? format(current) : `${Math.round(Math.abs(percent))}% ${difference > 0 ? 'more' : 'less'}`,
          detail: `${format(current)} this week${previous > 0 ? `, compared with ${format(previous)} in the previous 7 days` : '; new activity'}.` });
      };
      if (totals.failedCommands > 0) candidates.push({ key: 'commands', score: 1000, label: 'Command failures',
        value: `${count(totals.failedCommands)} failed`, detail: `Out of ${count(totals.commands)} commands this week.`, series: 'commands' });
      change('voice', totals.voiceSessions, totals.previousVoiceSessions, 5, 'Voice sessions', 'sessions', 'voice');
      change('voice', totals.voiceSeconds, totals.previousVoiceSeconds, 3600, 'Time in voice', 'time', 'voice');
      if (period.messagesAvailable) change('messages', totals.messages, totals.previousMessages, 50, 'Conversations', 'messages', 'messages');
      const features = [
        ['announcer', 'Announcer', 5, 'read aloud', 'Messages spoken in Discord this week.', 'announcer'],
        ['patchy', 'Patchy', 3, 'sent', 'Update notifications delivered this week.', 'patchy'],
        ['gametracker', 'Game Tracker', 3, 'sessions', 'Tracked play sessions completed this week.', 'gametracker'],
        ['sweep', 'Sweep', 20, 'tidied', 'Messages deleted by Sweep this week.', 'sweep']
      ];
      features.forEach(([key, label, reference, unit, detail, view]) => {
        const amount = period.featureUses?.[key] || 0;
        usage(key, amount, reference, { label, value: `${count(amount)} ${unit}`, detail, view });
      });
      const topCommand = (period.topCommands || []).find(item => item.count > 0);
      usage('commands', totals.commands, 20, { label: 'Commands', value: `${count(totals.commands)} used`,
        detail: topCommand ? `${topCommand.title} was most used (${count(topCommand.count)} times).` : 'Commands used this week.', series: 'commands' });
      const clips = (period.clipsByGame || []).reduce((sum, item) => sum + Math.max(0, Number(item.count) || 0), 0);
      usage('recordings', clips, 3, { label: 'Recordings', value: `${count(clips)} clips`, detail: 'Clips added to this Mac’s library this week.', view: 'recordings' });
      usage('voice', totals.voiceSeconds, 36000, { label: 'Time in voice', value: anDuration(totals.voiceSeconds),
        detail: totals.voiceSessions > 0 ? `${count(totals.voiceSessions)} voice sessions this week.` : 'Time spent in voice this week.', series: 'voice' });
      usage('voice', totals.voiceSessions, 20, { label: 'Voice sessions', value: `${count(totals.voiceSessions)} sessions`, detail: 'Voice sessions this week.', series: 'voice' });
      if (period.messagesAvailable) usage('messages', totals.messages, 1000, { label: 'Conversations',
        value: `${count(totals.messages)} messages`, detail: 'Messages recorded by Rewind this week.', series: 'messages' });
      const selected = [];
      candidates.sort((a, b) => b.score - a.score || a.key.localeCompare(b.key)).forEach(item => {
        if (selected.length < 3 && !selected.some(existing => existing.key === item.key)) selected.push(item);
      });
      return selected;
    }

    function renderOverviewWeekly() {
      const report = overviewUsage;
      const period = report?.period?.period === '7d' ? report.period : null;
      const metrics = document.getElementById('weeklyMetrics');
      const stale = overviewUsageFailed || overviewUsageUpdatedAt && Date.now() - overviewUsageUpdatedAt >= 90000;
      const dateText = date => new Date(date).toLocaleDateString(undefined, { month: 'short', day: 'numeric' });
      const buckets = period?.buckets || [];
      const range = buckets.length && Number.isFinite(Date.parse(buckets[0].start)) && Number.isFinite(Date.parse(buckets.at(-1).start))
        ? `${dateText(buckets[0].start)} – ${dateText(buckets.at(-1).start)}` : 'Last 7 days';
      document.getElementById('weeklyPeriod').textContent = `${range} · across connected servers${period && stale ? ' · cached data' : ''}`;
      if (!period) {
        metrics.style.setProperty('--weekly-columns', '1');
        setHTMLIfChanged(metrics, report ? '<div class="weekly-detail">Weekly breakdown unavailable on this server.</div>' : '');
        return;
      }
      const highlights = overviewWeeklyHighlights(period);
      metrics.style.setProperty('--weekly-columns', String(Math.max(1, highlights.length)));
      setHTMLIfChanged(metrics, highlights.length ? highlights.map(item => `<button type="button" class="weekly-metric" ${item.view ? `data-weekly-view="${item.view}"` : `data-weekly-series="${item.series}"`}>
        <span class="weekly-label">${escapeHTML(item.label)}<i class="lucide" data-lucide="chevron-right" aria-hidden="true"></i></span><strong class="weekly-value">${escapeHTML(item.value)}</strong><span class="weekly-detail">${escapeHTML(item.detail)}</span></button>`).join('')
        : `<div class="weekly-steady"><strong>No activity recorded this week</strong><span class="weekly-detail">Highlights appear here as features are used.</span></div>`);

    }

    document.getElementById('overviewPanelUsage').addEventListener('click', event => {
      const button = event.target.closest('[data-weekly-series], [data-weekly-view]');
      if (!button) return;
      if (button.dataset.weeklyView) { selectView(button.dataset.weeklyView); return; }
      analyticsSeries = button.dataset.weeklySeries;
      selectView('analytics', { period: '7d' });
    });
