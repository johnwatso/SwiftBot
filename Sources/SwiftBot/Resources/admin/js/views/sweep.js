// Sweep: channel clean-up rules, suggestions, the rule editor and run reports.
// Loaded before index.html's inline script; uses its globals (sweepData, loadSweep, showModal, postJSON…)
// only when called.
    // ---- Sweep ----------------------------------------------------------
    // Rules list, suggestions, recent runs, and one editor for new and
    // existing rules (the server's update call inserts unknown IDs).
    const SWEEP_KINDS = {
      compact: { label: 'Trim old messages', icon: 'scissors', params: ['age', 'bots'], blurb: 'Deletes messages older than the chosen age. Turn on “Bots only” to leave people’s messages alone.' },
      reduceNoise: { label: 'Clean a noisy channel', icon: 'activity', params: ['age'], blurb: 'Deletes duplicates, then bot messages older than the chosen age. Best for busy notification channels.' },
      keepLatest: { label: 'Keep only the newest', icon: 'list-ordered', params: ['keep'], blurb: 'Keeps the most recent posts and deletes everything older.' },
      deduplicate: { label: 'Remove duplicates', icon: 'copy', params: ['age'], blurb: 'Deletes repeated messages, keeping the freshest copy of each.' },
      archive: { label: 'Archive quiet threads', icon: 'archive', params: ['age'], blurb: 'Archives threads that have been quiet for the chosen time. They stay visible but collapsed.' },
      summarise: { label: 'AI digest', icon: 'sparkles', params: [], blurb: 'Writes an on-device digest of matching messages into the run report. Discord isn’t touched.' },
      quietChannel: { label: 'Mute bot chatter (in-app)', icon: 'bell-off', params: [], blurb: 'Marks routine bot chatter as muted in SwiftBot’s own views. Nothing changes in Discord.' },
      clearAll: { label: 'Clear the whole channel', icon: 'trash-2', params: [], blurb: 'Deletes every message in the channel. Pinned and reacted messages are kept when those protections are on.' }
    };

    const SWEEP_ACTIONS = {
      delete: { icon: 'trash-2', state: 'warning' }, keep: { icon: 'circle-check', state: 'neutral' },
      archive: { icon: 'archive', state: 'info' }, summarise: { icon: 'sparkles', state: 'info' },
      pin: { icon: 'pin', state: 'info' }, quiet: { icon: 'bell-off', state: 'neutral' }, skip: { icon: 'shield-check', state: 'healthy' }
    };

    const SWEEP_WEEKDAYS = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];

    // SweepSchedule uses Swift's synthesized enum coding.
    function sweepScheduleLabel(schedule) {
      if (schedule?.interval) {
        const m = Number(schedule.interval.minutes) || 0;
        return m % 60 === 0 ? `Every ${m / 60 === 1 ? 'hour' : `${m / 60} hours`}` : `Every ${m} min`;
      }
      if (schedule?.daily) return `Daily at ${gameTrackerHourLabel(Number(schedule.daily.hour) || 0)}`;
      return 'Manual only';
    }

    function sweepTaskSummary(policy) {
      return (policy.strategies || []).map(s => SWEEP_KINDS[s.kind]?.label || s.kind).join(' + ') || 'No task';
    }

    // Biggest clean-ups come first (the server ranks them); the rest wait
    // behind "Show more" so a busy server doesn't get a wall of cards.
    const SWEEP_SUGGESTION_LIMIT = 4;

    let sweepShowAllSuggestions = false;

    function renderSweepView() {
      if (!sweepData) return;
      const metrics = document.getElementById('sweepMetrics');
      const suggestionsNode = document.getElementById('sweepSuggestions');
      const rulesList = document.getElementById('sweepRulesList');
      const auditList = document.getElementById('sweepAuditList');
      const pauseButton = document.getElementById('sweepPauseAll');
      const newButton = document.getElementById('sweepNewRule');
      if (!metrics || !suggestionsNode || !rulesList || !auditList || !pauseButton || !newButton) return;

      pauseButton.innerHTML = sweepData.globalPaused
        ? '<i class="lucide" data-lucide="play"></i> Resume'
        : '<i class="lucide" data-lucide="pause"></i> Pause All';
      pauseButton.onclick = async () => {
        await postJSON('/api/sweep/pause', { paused: !sweepData.globalPaused });
        await loadSweep();
        renderSweepView();
      };
      newButton.onclick = () => openSweepNewRule();

      metrics.innerHTML = [
        ubStatusCell(escapeHTML(sweepData.state), sweepData.globalPaused ? 'Paused by an admin' : `${sweepData.enabledPolicyCount} of ${sweepData.totalPolicyCount} rules on`,
          sweepData.globalPaused ? 'warning' : toneToState(sweepData.stateTone)),
        ubStatusCell(escapeHTML(sweepData.nextRunDescription || 'No run scheduled'), 'Across all rules'),
        ubStatusCell(`${sweepData.messagesTodayCount} tidied today`, `${sweepData.suppressedTodayCount || 0} protected`)
      ].join('');

      // Suggestions: always shown, so scanning is discoverable.
      const suggestions = sweepData.suggestions || [];
      const scanning = !!sweepData.isScanningSuggestions;
      const scanLabel = scanning
        ? `Scanning ${sweepData.scanProgressDone || 0} of ${sweepData.scanProgressTotal || '…'}`
        : (sweepData.lastSuggestionScanAt ? `Last scan ${relativeTime(sweepData.lastSuggestionScanAt)}` : 'Never scanned');
      // Suggestions aren't rescanned on their own, so after a couple of weeks
      // their counts describe channels as they were, not as they are.
      const scanAgeDays = (Date.now() - (Date.parse(sweepData.lastSuggestionScanAt || '') || Date.now())) / 86400000;
      const suggestionsStale = !scanning && suggestions.length > 0 && scanAgeDays > 14;
      suggestionsNode.innerHTML = `
        <section class="ub-group">
          <div class="ub-group-head">
            <h2>Suggestions · ${escapeHTML(scanLabel)}</h2>
            <button id="sweepScan" class="secondary-action" type="button" ${scanning ? 'disabled' : ''}><i class="lucide" data-lucide="sparkles"></i> Scan channels</button>
          </div>
          ${suggestionsStale ? `
          <div class="ub-notice glass" style="--notice:var(--status-degraded);"><i class="lucide" data-lucide="history"></i>
            <span><strong>These suggestions are from ${escapeHTML(relativeTime(sweepData.lastSuggestionScanAt))}.</strong><br>The channels have probably changed since. Scan again before applying one.</span>
          </div>` : ''}
          ${suggestions.length ? `<div class="sweep-suggestions">${suggestions.slice(0, sweepShowAllSuggestions ? suggestions.length : SWEEP_SUGGESTION_LIMIT).map(s => {
            const kind = SWEEP_KINDS[s.strategyKind] || {};
            const report = s.projection;
            // The dry run already ran during the scan, so show what it found
            // rather than the scanner's rough confidence score.
            const impact = report
              ? `${suggestionsStale ? 'At last scan: would tidy' : 'Would tidy'} ${report.matched} of ${report.scanned} messages${report.suppressed ? ` · ${report.suppressed} protected` : ''}`
              : `${s.evidenceCount} matching ${s.evidenceCount === 1 ? 'message' : 'messages'}`;
            return `
            <div class="sweep-suggestion glass" data-suggestion-id="${escapeHTML(s.id)}">
              <div class="sweep-suggestion-head">
                <span class="ub-item-icon" style="--brand:#8b5cf6;"><i class="lucide" data-lucide="${kind.icon || 'sparkles'}"></i></span>
                <div class="sweep-suggestion-text">
                  <div class="ub-item-title sweep-wrap">${escapeHTML(s.title)}</div>
                  <div class="ub-item-sub sweep-wrap">${escapeHTML(s.rationale)}</div>
                </div>
              </div>
              <div class="sweep-suggestion-facts">
                <span class="sweep-fact is-impact"><i class="lucide" data-lucide="${report ? 'eraser' : 'search'}"></i>${escapeHTML(impact)}</span>
                <span class="sweep-fact"><i class="lucide" data-lucide="hash"></i>${escapeHTML(s.channelName)}</span>
                <span class="sweep-fact"><i class="lucide" data-lucide="clock"></i>${escapeHTML(sweepScheduleLabel(s.proposedSchedule))}</span>
              </div>
              <div class="sweep-suggestion-actions">
                <button class="tertiary-action" type="button" data-suggestion-dismiss>Dismiss</button>
                ${report ? '<button class="mini-btn" type="button" data-suggestion-preview><i class="lucide" data-lucide="eye"></i> Preview</button>' : ''}
                <button class="mini-btn" type="button" data-suggestion-review>Review</button>
              </div>
            </div>`;
          }).join('')}</div>
          ${suggestions.length > SWEEP_SUGGESTION_LIMIT ? `<div class="wiki-actions"><button id="sweepMoreSuggestions" class="cmd-row-link" type="button">${sweepShowAllSuggestions ? 'Show fewer' : `Show ${suggestions.length - SWEEP_SUGGESTION_LIMIT} more`}</button></div>` : ''}`
          : `<div class="placeholder">${scanning ? 'Looking for channels that could use a tidy…' : 'No suggestions right now. Scan to look for noisy or duplicate-heavy channels.'}</div>`}
        </section>`;
      suggestionsNode.querySelector('#sweepMoreSuggestions')?.addEventListener('click', () => {
        sweepShowAllSuggestions = !sweepShowAllSuggestions;
        renderSweepView();
      });
      suggestionsNode.querySelector('#sweepScan')?.addEventListener('click', async (e) => {
        e.currentTarget.disabled = true;
        try { await postJSON('/api/sweep/suggestions/scan', {}); } catch (error) { setMessage(error.message || 'Scan failed.', 'error'); }
        await loadSweep();
        renderSweepView();
      });
      suggestionsNode.querySelectorAll('[data-suggestion-id]').forEach(card => {
        const id = card.dataset.suggestionId;
        card.querySelector('[data-suggestion-preview]')?.addEventListener('click', () => showSweepReportById(id, true));
        card.querySelector('[data-suggestion-review]')?.addEventListener('click', () => reviewSweepSuggestion(id));
        card.querySelector('[data-suggestion-dismiss]')?.addEventListener('click', () => dismissSweepSuggestion(id));
      });

      // Rules
      const policies = sweepData.policies || [];
      rulesList.innerHTML = policies.length ? `
        <section class="ub-group">
          <div class="ub-group-head"><h2>Rules · ${policies.filter(p => p.isEnabled).length} of ${policies.length} on</h2></div>
          <div class="ub-list glass">
            ${policies.map(p => {
              const kind = SWEEP_KINDS[p.strategies?.[0]?.kind] || {};
              const latestReport = (sweepData.recentReports || []).find(r => r.policyID === p.id);
              const lastRunTime = p.lastRunAt || latestReport?.startedAt || null;
              const lastRun = latestReport?.error
                ? `last run failed ${lastRunTime ? relativeTime(lastRunTime) : ''}`.trim()
                : (lastRunTime ? `ran ${relativeTime(lastRunTime)}` : 'never run');
              return `
                <div class="ub-item${p.isEnabled ? '' : ' is-off'}" data-policy-id="${escapeHTML(p.id)}">
                  <button class="ub-item-main" type="button" data-policy-edit>
                    <span class="ub-item-icon" style="--brand:${p.strategies?.some(s => s.kind === 'clearAll') ? '#ef4444' : '#0a84ff'};"><i class="lucide" data-lucide="${kind.icon || 'layers'}"></i></span>
                    <span class="ub-item-text">
                      <span class="ub-item-title">${escapeHTML(p.name)}${p.safety?.dryRunOnly ? ' <span class="badge">Dry run</span>' : ''}</span>
                      <span class="ub-item-sub">#${escapeHTML(p.channelName)} · ${escapeHTML(sweepTaskSummary(p))} · ${escapeHTML(sweepScheduleLabel(p.schedule))} · ${escapeHTML(lastRun)}</span>
                    </span>
                    <i class="lucide ub-item-chevron" data-lucide="chevron-right"></i>
                  </button>
                  <label class="switch" title="${p.isEnabled ? 'On' : 'Off'}">
                    <input class="sweep-policy-enabled" type="checkbox" ${p.isEnabled ? 'checked' : ''} aria-label="Rule on">
                    <span class="switch-track"><span class="switch-knob"></span></span>
                  </label>
                </div>`;
            }).join('')}
          </div>
        </section>`
        : `<div class="ub-empty glass">
             <div class="ub-empty-title">No Sweep rules yet</div>
             <div class="ub-empty-sub">Rules keep busy channels tidy on a schedule — trimming old bot posts, removing duplicates or keeping only the newest messages. Scan for suggestions or use <strong>New Rule</strong>.</div>
           </div>`;
      rulesList.querySelectorAll('[data-policy-id]').forEach(row => {
        const id = row.dataset.policyId;
        row.querySelector('[data-policy-edit]')?.addEventListener('click', () => openSweepPolicyEditor(id));
        row.querySelector('.sweep-policy-enabled')?.addEventListener('change', e => toggleSweepPolicy(id, e.target.checked));
      });

      // Recent runs
      const reports = (sweepData.recentReports || []).slice(0, 10);
      auditList.innerHTML = `
        <section class="ub-group">
          <div class="ub-group-head"><h2>Recent runs</h2></div>
          ${reports.length ? `<div class="ub-list glass">${reports.map(r => `
            <div class="ub-item">
              <button class="ub-item-main" type="button" data-report-id="${escapeHTML(r.id)}">
                <span class="ub-item-icon" style="--brand:var(--status-${r.error ? 'failed' : (r.dryRun ? 'neutral' : 'healthy')});"><i class="lucide" data-lucide="${r.error ? 'triangle-alert' : (r.dryRun ? 'eye' : 'check')}"></i></span>
                <span class="ub-item-text">
                  <span class="ub-item-title">${escapeHTML(r.policyName)}${r.dryRun ? ' <span class="badge">Dry run</span>' : ''}</span>
                  <span class="ub-item-sub">${r.error ? escapeHTML(r.error) : `${r.dryRun ? r.matched : r.executed} tidied · ${r.suppressed} protected · ${r.scanned} scanned`}</span>
                </span>
                <span class="ub-item-time-only">${timeAgoHTML(r.startedAt)}</span>
                <i class="lucide ub-item-chevron" data-lucide="chevron-right"></i>
              </button>
            </div>`).join('')}</div>`
          : '<div class="placeholder">Runs appear here after a rule runs or you try one.</div>'}
        </section>`;
      auditList.querySelectorAll('[data-report-id]').forEach(btn => btn.addEventListener('click', () => showSweepReportById(btn.dataset.reportId)));

      refreshIcons();
    }

    async function toggleSweepPolicy(id, enabled) {
      await postJSON('/api/sweep/policy/toggle', { policyID: id, enabled });
      await loadSweep();
      renderSweepView();
    }

    function newSweepPolicyDraft() {
      const guildID = (sweepData?.servers || [])[0]?.id || '';
      const now = isoDateNoMillis();
      return {
        id: autoNewID(), name: '', guildID, guildName: '', channelID: '', channelName: '',
        strategies: [{ id: autoNewID(), kind: 'reduceNoise', ageHours: 48, keepCount: 1, fromBotsOnly: true }],
        schedule: { interval: { minutes: 60 } },
        safety: { maxMessagesPerRun: 200, dryRunOnly: false, minMessageAgeMinutes: 5, protectPinned: true, protectReacted: true },
        notice: { isEnabled: false, template: ':swiftbird: Swiftbot is managing this channel — it is cleared {time} {frequency}.', showVoiceAverages: false, pinnedMessageID: null },
        weeklyMVP: { isEnabled: false, weekday: 2, hour: 20, template: "🏆 This week's MVP is {winner} with {duration} this week!", lastPostedWeekKey: null, pinnedMessageID: null },
        isEnabled: true, createdAt: now, updatedAt: now, lastRunAt: null, nextRunAt: null
      };
    }

    // Starting points for New Rule. Each fills in tasks and a schedule; the
    // channel is always picked in the editor. `bots` covers webhooks too.
    const SWEEP_TEMPLATE_GROUPS = [
      { title: 'Bots, webhooks & feeds', items: [
        { id: 'trim-webhooks', title: 'Trim webhook & bot posts', sub: 'Delete bot and webhook posts older than a day. People’s messages stay.', icon: 'webhook', tint: '#0a84ff',
          tasks: [{ kind: 'compact', ageHours: 24, fromBotsOnly: true }], schedule: { interval: { minutes: 60 } } },
        { id: 'notification-channel', title: 'Clean a notification channel', sub: 'Remove repeats, then bot posts older than two days.', icon: 'bell-ring', tint: '#0a84ff',
          tasks: [{ kind: 'reduceNoise', ageHours: 48 }], schedule: { interval: { minutes: 120 } } },
        { id: 'latest-feed-post', title: 'Keep only the latest post', sub: 'For status or patch-note feeds where only the newest matters.', icon: 'list-ordered', tint: '#0a84ff',
          tasks: [{ kind: 'keepLatest', keepCount: 1 }], schedule: { interval: { minutes: 180 } } },
        { id: 'feed-repeats', title: 'Remove repeated feed posts', sub: 'Delete duplicate announcements, keeping the freshest copy.', icon: 'copy', tint: '#0a84ff',
          tasks: [{ kind: 'deduplicate', ageHours: 24 }], schedule: { interval: { minutes: 60 } } },
        { id: 'weekly-bot-clearout', title: 'Weekly bot clear-out', sub: 'Every night, delete bot and webhook posts older than a week.', icon: 'bot', tint: '#0a84ff',
          tasks: [{ kind: 'compact', ageHours: 168, fromBotsOnly: true }], schedule: { daily: { hour: 4 } } }
      ] },
      { title: 'Chat channels', items: [
        { id: 'reposted-links', title: 'Remove reposted links', sub: 'Delete messages that repeat something posted in the last week.', icon: 'link', tint: '#30d158',
          tasks: [{ kind: 'deduplicate', ageHours: 168 }], schedule: { interval: { minutes: 120 } } },
        { id: 'rolling-week', title: 'Keep a rolling week', sub: 'Every night, delete messages older than seven days.', icon: 'calendar-days', tint: '#30d158',
          tasks: [{ kind: 'compact', ageHours: 168, fromBotsOnly: false }], schedule: { daily: { hour: 4 } } },
        { id: 'rolling-month', title: 'Keep a rolling month', sub: 'Every night, delete messages older than 30 days.', icon: 'calendar', tint: '#30d158',
          tasks: [{ kind: 'compact', ageHours: 720, fromBotsOnly: false }], schedule: { daily: { hour: 4 } } },
        { id: 'last-50', title: 'Keep the last 50 messages', sub: 'Hourly, delete everything older than the newest 50.', icon: 'message-square', tint: '#30d158',
          tasks: [{ kind: 'keepLatest', keepCount: 50 }], schedule: { interval: { minutes: 60 } } }
      ] },
      { title: 'Temporary channels', items: [
        { id: 'bot-commands', title: 'Bot command channel', sub: 'Every 30 minutes, delete anything older than an hour.', icon: 'terminal', tint: '#ff9f0a',
          tasks: [{ kind: 'compact', ageHours: 1, fromBotsOnly: false }], schedule: { interval: { minutes: 30 } } },
        { id: 'looking-for-group', title: 'Looking-for-group posts', sub: 'Clear LFG posts once they’re six hours old.', icon: 'users', tint: '#ff9f0a',
          tasks: [{ kind: 'compact', ageHours: 6, fromBotsOnly: false }], schedule: { interval: { minutes: 30 } } },
        { id: 'nightly-reset', title: 'Nightly reset', sub: 'Clear the whole channel at 5am. Pinned and reacted messages are kept.', icon: 'rotate-ccw', tint: '#ff453a',
          tasks: [{ kind: 'clearAll' }], schedule: { daily: { hour: 5 } } }
      ] },
      { title: 'Threads & digests', items: [
        { id: 'archive-threads', title: 'Archive quiet threads', sub: 'Collapse threads nobody has posted in for three days.', icon: 'archive', tint: '#bf5af2',
          tasks: [{ kind: 'archive', ageHours: 72 }], schedule: { daily: { hour: 4 } } },
        { id: 'daily-digest', title: 'Daily AI digest', sub: 'Write an on-device summary into the run report. Discord isn’t touched.', icon: 'sparkles', tint: '#bf5af2',
          tasks: [{ kind: 'summarise' }], schedule: { daily: { hour: 9 } } }
      ] }
    ];

    function openSweepNewRule() {
      const tile = (t) => `
        <button class="ub-tile" type="button" data-sweep-template="${escapeHTML(t.id)}">
          <span class="ub-item-icon" style="--brand:${t.tint};"><i class="lucide" data-lucide="${t.icon}"></i></span>
          <span class="ub-tile-text"><span class="ub-tile-title">${escapeHTML(t.title)}</span><span class="ub-tile-sub">${escapeHTML(t.sub)}</span></span>
        </button>`;
      showModal('New Sweep rule', `
        <div class="automation-editor-section">
          <h3><i class="lucide" data-lucide="layout-grid"></i> Start from</h3>
          <div class="ub-tile-grid">
            <button class="ub-tile" type="button" data-sweep-template="">
              <span class="ub-item-icon" style="--brand:#8e8e93;"><i class="lucide" data-lucide="plus"></i></span>
              <span class="ub-tile-text"><span class="ub-tile-title">Blank rule</span><span class="ub-tile-sub">Choose tasks and a schedule yourself</span></span>
            </button>
          </div>
          ${SWEEP_TEMPLATE_GROUPS.map(g => `<div class="ub-tile-group-title">${escapeHTML(g.title)}</div><div class="ub-tile-grid">${g.items.map(tile).join('')}</div>`).join('')}
          <div class="ub-help">Every template can be changed before it’s created, and <strong>Try run</strong> shows what it would delete first.</div>
        </div>
      `, '<button class="secondary-action" type="button" data-action="hideModal">Cancel</button>', { wide: true });
      document.querySelectorAll('#modalBody [data-sweep-template]').forEach(btn => btn.addEventListener('click', () => {
        const template = SWEEP_TEMPLATE_GROUPS.flatMap(g => g.items).find(t => t.id === btn.dataset.sweepTemplate);
        if (!template) { openSweepPolicyEditor(null); return; }
        const draft = newSweepPolicyDraft();
        draft.name = template.title;
        draft.strategies = template.tasks.map(task => ({ id: autoNewID(), ageHours: 24, keepCount: 1, fromBotsOnly: false, ...task }));
        draft.schedule = structuredClone(template.schedule);
        openSweepPolicyEditor(null, draft);
      }));
      refreshIcons();
    }

    // `resumeDraft` reopens the editor with unsaved edits (after a Try run).
    function openSweepPolicyEditor(policyID, resumeDraft = null) {
      const existing = policyID ? sweepData?.policies?.find(item => item.id === policyID) : null;
      if (policyID && !existing) {
        setMessage('Sweep rule could not be found.', 'error');
        return;
      }
      const isNew = !existing;
      const draft = resumeDraft || (existing ? structuredClone(existing) : newSweepPolicyDraft());
      draft.notice = draft.notice || newSweepPolicyDraft().notice;
      draft.weeklyMVP = draft.weeklyMVP || newSweepPolicyDraft().weeklyMVP;
      const footer = `
        <div class="modal-footer-start">
          <button id="sweepEditorTry" class="secondary-action" type="button" title="Preview what this rule would do, without changing anything"><i class="lucide" data-lucide="eye"></i> Try run</button>
          ${isNew ? '' : `
            <button id="sweepEditorRun" class="secondary-action" type="button" title="Run this rule now"><i class="lucide" data-lucide="play"></i> Run now</button>
            <button id="sweepEditorDelete" class="secondary-action is-destructive" type="button"><i class="lucide" data-lucide="trash-2"></i> Delete</button>`}
        </div>
        <span id="sweepEditorHint" class="modal-hint"></span>
        <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
        <button id="sweepEditorSave" class="primary-action" type="button">${isNew ? 'Create Rule' : 'Save'}</button>`;
      if (isNew) {
        showModal('New Sweep Rule', '<div id="sweepEditorBody"></div>', footer, { wide: true });
      } else {
        showModal('Edit Sweep Rule', '<div id="sweepEditorBody"></div>', footer, { wide: true });
      }
      renderSweepEditor(draft);

      const finalize = () => {
        readSweepEditorInto(draft);
        const server = (sweepData.servers || []).find(s => s.id === draft.guildID);
        const channel = [...(sweepData.textChannelsByServer?.[draft.guildID] || []), ...(sweepData.voiceChannelsByServer?.[draft.guildID] || [])]
          .find(c => c.id === draft.channelID);
        return {
          ...draft,
          name: draft.name.trim() || `Tidy #${channel?.name || 'channel'}`,
          guildName: server?.name || draft.guildName,
          channelName: channel?.name || draft.channelName,
          updatedAt: isoDateNoMillis()
        };
      };
      document.getElementById('sweepEditorTry')?.addEventListener('click', async (e) => {
        readSweepEditorInto(draft);
        if (sweepEditorIssue(draft)) return;
        e.currentTarget.disabled = true;
        try {
          const payload = finalize();
          const report = await postJSON('/api/sweep/draft/preview', payload);
          showSweepReport(report, { channelName: payload.channelName, onBack: () => openSweepPolicyEditor(isNew ? null : draft.id, draft) });
        } catch (error) {
          e.currentTarget.disabled = false;
          setMessage(error.message || 'Try run failed. The bot may be offline.', 'error');
        }
      });
      // Delegated: the MVP section is re-rendered as the draft changes.
      document.getElementById('sweepEditorBody')?.addEventListener('click', async (e) => {
        const button = e.target.closest('#seMVPTest');
        if (!button) return;
        const hint = document.getElementById('seMVPTestHint');
        button.disabled = true;
        try {
          await postJSON('/api/sweep/draft/test-mvp', finalize());
          hint.textContent = 'Test MVP sent. It doesn’t count as this week’s announcement.';
        } catch (error) {
          hint.textContent = hostErrorMessage(error, 'Couldn’t send a test MVP.');
        }
        button.disabled = false;
      });
      document.getElementById('sweepEditorRun')?.addEventListener('click', async () => {
        if (!(await confirmDialog({ title: `Run “${existing.name}” now?`, message: 'This acts on Discord immediately.', confirmLabel: 'Run now' }))) return;
        await runSweepPolicy(existing.id);
        hideModal();
      });
      document.getElementById('sweepEditorDelete')?.addEventListener('click', async () => {
        if (!(await confirmDialog({ title: `Delete “${existing.name}”?`, message: 'This can’t be undone.', confirmLabel: 'Delete', destructive: true }))) return;
        await postJSON('/api/sweep/policy/delete', { policyID: existing.id });
        await loadSweep();
        renderSweepView();
        hideModal();
      });
      document.getElementById('sweepEditorSave')?.addEventListener('click', async (e) => {
        readSweepEditorInto(draft);
        if (sweepEditorIssue(draft)) return;
        e.currentTarget.disabled = true;
        try {
          const saved = finalize();
          const suggestionChannel = saved.fromSuggestionChannelID;
          delete saved.fromSuggestionChannelID;
          await postJSON('/api/sweep/policy/update', saved);
          if (suggestionChannel) await clearSweepSuggestionsForChannel(suggestionChannel);
          await loadSweep();
          renderSweepView();
          hideModal();
        } catch (error) {
          e.currentTarget.disabled = false;
          alert(error.message || 'Sweep rule could not be saved.');
        }
      });
    }

    function sweepEditorIssue(draft) {
      if (!draft.guildID) return 'Choose a server.';
      if (!draft.channelID) return 'Choose a channel to tidy.';
      if (!(draft.strategies || []).length) return 'Add at least one task.';
      if (draft.schedule?.interval && !(Number(draft.schedule.interval.minutes) >= 5)) return 'Run at most every 5 minutes.';
      if (draft.weeklyMVP?.isEnabled && !String(draft.weeklyMVP.template || '').includes('{winner}')) return 'The MVP message needs the {winner} placeholder.';
      return '';
    }

    function updateSweepEditorValidity(draft) {
      const probe = structuredClone(draft);
      readSweepEditorInto(probe);
      const issue = sweepEditorIssue(probe);
      const save = document.getElementById('sweepEditorSave');
      const tryRun = document.getElementById('sweepEditorTry');
      if (save) save.disabled = !!issue;
      if (tryRun) tryRun.disabled = !!issue;
      const hint = document.getElementById('sweepEditorHint');
      if (hint) hint.textContent = issue;
    }

    function renderSweepEditor(draft) {
      const root = document.getElementById('sweepEditorBody');
      if (!root) return;
      const rerender = () => { readSweepEditorInto(draft); renderSweepEditor(draft); };
      const row = (label, html) => `<div class="automation-editor-row"><label>${label}</label><div>${html}</div></div>`;
      const section = (icon, title, body) => `<div class="automation-editor-section"><h3><i class="lucide" data-lucide="${icon}"></i> ${title}</h3>${body}</div>`;
      const toggle = (id, on, title, desc) => `
        <label class="ac-toggle"><input id="${id}" type="checkbox" ${on ? 'checked' : ''}>
          <span class="ac-toggle-text"><span class="ac-toggle-title">${title}</span>${desc ? `<span class="ac-toggle-desc">${desc}</span>` : ''}</span></label>`;
      const number = (id, value, min, max, unit) => `<div class="patchy-interval"><input id="${id}" aria-label="${({ seInterval: 'Every', seMax: 'Max per run', seMinAge: 'Skip newer than' })[id]} (${unit})" class="field-input" type="number" min="${min}" max="${max}" value="${escapeHTML(String(value))}"><span>${unit}</span></div>`;

      const servers = sweepData.servers || [];
      const channels = sweepData.textChannelsByServer?.[draft.guildID] || [];
      const voiceChannels = sweepData.voiceChannelsByServer?.[draft.guildID] || [];
      const scheduleKind = draft.schedule?.interval ? 'interval' : (draft.schedule?.daily ? 'daily' : 'manual');

      const tasks = (draft.strategies || []).map((strategy, i) => {
        const kind = SWEEP_KINDS[strategy.kind] || SWEEP_KINDS.compact;
        return `
          <div class="sweep-task" data-task-index="${i}">
            <div class="sweep-task-head">
              <span class="ub-item-icon" style="--brand:${strategy.kind === 'clearAll' ? '#ef4444' : '#0a84ff'};"><i class="lucide" data-lucide="${kind.icon}"></i></span>
              <select aria-label="Task ${i + 1} type" class="field-select se-task-kind" data-index="${i}">${Object.entries(SWEEP_KINDS).map(([value, k]) => `<option value="${value}" ${value === strategy.kind ? 'selected' : ''}>${k.label}</option>`).join('')}</select>
              ${(draft.strategies || []).length > 1 ? `<button class="icon-btn we-remove" type="button" data-remove-task="${i}" aria-label="Remove task"><i class="lucide" data-lucide="x"></i></button>` : ''}
            </div>
            <div class="ub-help">${kind.blurb}</div>
            <div class="sweep-task-params">
              ${kind.params.includes('age') ? `<label class="sweep-param">Older than ${number(`seAge${i}`, strategy.ageHours, 1, 720, 'hours')}</label>` : ''}
              ${kind.params.includes('keep') ? `<label class="sweep-param">Keep ${number(`seKeep${i}`, strategy.keepCount, 1, 20, 'newest')}</label>` : ''}
              ${kind.params.includes('bots') ? `<label class="patchy-role-chip"><input type="checkbox" id="seBots${i}" ${strategy.fromBotsOnly ? 'checked' : ''}><span>Bots only</span></label>` : ''}
            </div>
            ${strategy.kind === 'clearAll' ? '<div class="ac-note patchy-dup-note"><i class="lucide" data-lucide="triangle-alert"></i> Deletes every message on each run. Try a run first.</div>' : ''}
          </div>`;
      }).join('');

      const hourOptions = (selected) => Array.from({ length: 24 }, (_, h) => `<option value="${h}" ${h === selected ? 'selected' : ''}>${gameTrackerHourLabel(h)}</option>`).join('');
      const notice = draft.notice;
      const mvp = draft.weeklyMVP;

      root.innerHTML = `
        ${section('hash', 'Channel',
          row('Server', `<select id="seGuild" aria-label="Server" class="field-select">${servers.map(s => `<option value="${escapeHTML(s.id)}" ${s.id === draft.guildID ? 'selected' : ''}>${escapeHTML(s.name)}</option>`).join('')}</select>`)
          + row('Channel', `<select id="seChannel" class="field-select" data-channel-picker><option value="">Select a channel</option>${
              voiceChannels.length ? `<optgroup label="Text channels">` : ''}${channels.map(c => `<option value="${escapeHTML(c.id)}" ${c.id === draft.channelID ? 'selected' : ''}>#${escapeHTML(c.name)}</option>`).join('')}${
              voiceChannels.length ? `</optgroup><optgroup label="Voice channel chats">${voiceChannels.map(c => `<option value="${escapeHTML(c.id)}" ${c.id === draft.channelID ? 'selected' : ''}>🔊 ${escapeHTML(c.name)}</option>`).join('')}</optgroup>` : ''}</select>`)
          + row('Rule name', `<input id="seName" class="field-input" value="${escapeHTML(draft.name)}" placeholder="Defaults to “Tidy #channel”">`))}
        ${section('list-checks', 'Tasks', `${tasks}<div class="wiki-actions"><button id="seAddTask" class="secondary-action" type="button"><i class="lucide" data-lucide="plus"></i> Add task</button></div>`)}
        ${section('calendar-clock', 'Schedule',
          `<div class="segmented sweep-segment" role="radiogroup">${['manual', 'interval', 'daily'].map(k => `
            <label class="sweep-segment-option"><input type="radio" name="seScheduleKind" value="${k}" ${k === scheduleKind ? 'checked' : ''}><span>${({ manual: 'Manual', interval: 'Repeat', daily: 'Daily' })[k]}</span></label>`).join('')}</div>`
          + (scheduleKind === 'interval' ? row('Every', number('seInterval', draft.schedule.interval.minutes, 5, 43200, 'minutes')) : '')
          + (scheduleKind === 'daily' ? row('At', `<select id="seDailyHour" class="field-select prefs-control">${hourOptions(Number(draft.schedule.daily.hour) || 0)}</select>`) : '')
          + (scheduleKind === 'manual' ? '<div class="ub-help">Only runs when you press Run now.</div>' : ''))}
        ${section('shield-check', 'Safety',
          toggle('sePinned', draft.safety.protectPinned, 'Protect pinned messages', '')
          + toggle('seReacted', draft.safety.protectReacted, 'Protect messages with reactions', '')
          + toggle('seDryRun', draft.safety.dryRunOnly, 'Dry run only', 'Report what would happen without touching Discord.')
          + row('Max per run', number('seMax', draft.safety.maxMessagesPerRun, 1, 1000, 'messages'))
          + row('Skip newer than', number('seMinAge', draft.safety.minMessageAgeMinutes, 0, 43200, 'minutes')))}
        <details class="automation-editor-section wiki-advanced" ${notice.isEnabled || mvp.isEnabled || draft.__extrasOpen ? 'open' : ''}>
          <summary><i class="lucide" data-lucide="pin"></i> Channel notice &amp; weekly MVP</summary>
          ${toggle('seNotice', notice.isEnabled, 'Pin a managed-channel notice', 'Posted and kept up to date after each live run. The notice is never deleted by this rule.')}
          ${notice.isEnabled ? row('Notice', `<textarea id="seNoticeText" class="field-input" rows="2">${escapeHTML(notice.template)}</textarea><div class="ub-help">Placeholders: {time} (e.g. “at 4 AM”) · {frequency} (e.g. “daily”)</div>`)
            + toggle('seNoticeVoice', notice.showVoiceAverages, 'Show 7-day voice leaderboard', '') : ''}
          ${toggle('seMVP', mvp.isEnabled, 'Announce the 7-day voice MVP', 'Keeps one pinned MVP card up to date each week and mentions the winner.')}
          ${mvp.isEnabled ? row('When', `<div class="sweep-inline"><select id="seMVPDay" class="field-select">${SWEEP_WEEKDAYS.map((d, i) => `<option value="${i + 1}" ${i + 1 === Number(mvp.weekday) ? 'selected' : ''}>${d}</option>`).join('')}</select><select id="seMVPHour" class="field-select">${hourOptions(Number(mvp.hour) || 0)}</select></div>`)
            + row('Message', `<textarea id="seMVPText" class="field-input" rows="2">${escapeHTML(mvp.template)}</textarea><div class="ub-help">Placeholders: {winner} · {duration}</div>`)
            + row('', `<div class="sweep-inline"><button id="seMVPTest" class="secondary-action" type="button"><i class="lucide" data-lucide="send"></i> Send test MVP</button><span id="seMVPTestHint" class="ub-help sweep-test-hint">Posts a real message now; it won’t affect the weekly schedule.</span></div>`) : ''}
        </details>
        <label class="ac-toggle sweep-enabled-toggle"><input id="seEnabled" type="checkbox" ${draft.isEnabled ? 'checked' : ''}><span class="ac-toggle-text"><span class="ac-toggle-title">Rule is on</span></span></label>
      `;

      const mutate = (change) => () => { readSweepEditorInto(draft); change(); renderSweepEditor(draft); };
      document.getElementById('seGuild')?.addEventListener('change', mutate(() => { draft.channelID = ''; }));
      document.getElementById('seAddTask')?.addEventListener('click', mutate(() => {
        draft.strategies.push({ id: autoNewID(), kind: 'compact', ageHours: 24, keepCount: 1, fromBotsOnly: false });
      }));
      root.querySelectorAll('[data-remove-task]').forEach(btn => btn.addEventListener('click', mutate(() => draft.strategies.splice(Number(btn.dataset.removeTask), 1))));
      root.querySelectorAll('.se-task-kind, input[name="seScheduleKind"], #seNotice, #seMVP').forEach(el => el.addEventListener('change', rerender));
      root.querySelector('.wiki-advanced')?.addEventListener('toggle', e => { draft.__extrasOpen = e.target.open; });
      root.addEventListener('input', () => updateSweepEditorValidity(draft));
      root.addEventListener('change', () => updateSweepEditorValidity(draft));
      updateSweepEditorValidity(draft);
      refreshIcons();
    }

    function readSweepEditorInto(draft) {
      const el = (id) => document.getElementById(id);
      const num = (id, fallback) => { const v = Number(el(id)?.value); return Number.isFinite(v) && el(id)?.value !== '' ? v : fallback; };
      if (el('seGuild')) draft.guildID = el('seGuild').value;
      if (el('seChannel')) draft.channelID = el('seChannel').value;
      if (el('seName')) draft.name = el('seName').value;
      document.querySelectorAll('.se-task-kind').forEach(select => {
        const i = Number(select.dataset.index);
        const strategy = draft.strategies[i];
        if (!strategy) return;
        strategy.kind = select.value;
        strategy.ageHours = Math.min(720, Math.max(1, num(`seAge${i}`, strategy.ageHours)));
        strategy.keepCount = Math.min(20, Math.max(1, num(`seKeep${i}`, strategy.keepCount)));
        if (el(`seBots${i}`)) strategy.fromBotsOnly = el(`seBots${i}`).checked;
      });
      const kind = document.querySelector('input[name="seScheduleKind"]:checked')?.value;
      if (kind === 'manual') draft.schedule = { manual: {} };
      if (kind === 'interval') draft.schedule = { interval: { minutes: num('seInterval', draft.schedule?.interval?.minutes || 60) } };
      if (kind === 'daily') draft.schedule = { daily: { hour: num('seDailyHour', draft.schedule?.daily?.hour ?? 4) } };
      if (el('sePinned')) draft.safety.protectPinned = el('sePinned').checked;
      if (el('seReacted')) draft.safety.protectReacted = el('seReacted').checked;
      if (el('seDryRun')) draft.safety.dryRunOnly = el('seDryRun').checked;
      draft.safety.maxMessagesPerRun = Math.min(1000, Math.max(1, num('seMax', draft.safety.maxMessagesPerRun)));
      draft.safety.minMessageAgeMinutes = Math.min(43200, Math.max(0, num('seMinAge', draft.safety.minMessageAgeMinutes)));
      if (el('seNotice')) draft.notice.isEnabled = el('seNotice').checked;
      if (el('seNoticeText')) draft.notice.template = el('seNoticeText').value;
      if (el('seNoticeVoice')) draft.notice.showVoiceAverages = el('seNoticeVoice').checked;
      if (el('seMVP')) draft.weeklyMVP.isEnabled = el('seMVP').checked;
      if (el('seMVPDay')) draft.weeklyMVP.weekday = Number(el('seMVPDay').value);
      if (el('seMVPHour')) draft.weeklyMVP.hour = Number(el('seMVPHour').value);
      if (el('seMVPText')) draft.weeklyMVP.template = el('seMVPText').value;
      if (el('seEnabled')) draft.isEnabled = el('seEnabled').checked;
    }

    async function runSweepPolicy(id) {
      await postJSON('/api/sweep/policy/run', { policyID: id });
      setMessage('Sweep started.', 'success');
      await loadSweep();
      renderSweepView();
    }

    async function previewSweepPolicy(id) {
      try {
        // The endpoint returns the SweepRunReport itself.
        showSweepReport(await postJSON('/api/sweep/policy/preview', { policyID: id }));
      } catch (error) {
        setMessage(error.message || 'Try run failed. The bot may be offline.', 'error');
      }
    }

    function showSweepReportById(id, isSuggestion = false) {
      if (isSuggestion) {
        const suggestion = (sweepData.suggestions || []).find(s => s.id === id);
        if (suggestion?.projection) showSweepReport(suggestion.projection, { channelName: suggestion.channelName, title: `Preview — ${suggestion.title}` });
      } else {
        const report = (sweepData.recentReports || []).find(r => r.id === id);
        if (report) showSweepReport(report);
      }
    }

    // Older reports only carry `actions`; group those the way the server does.
    function sweepReportGroups(report) {
      if (report.groups) return report.groups;
      const byKey = new Map();
      for (const a of report.actions || []) {
        const key = `${a.kind}|${a.reason}`;
        if (!byKey.has(key)) byKey.set(key, { kind: a.kind, reason: a.reason, count: 0, botCount: 0, authorCounts: {}, examples: [] });
        const g = byKey.get(key);
        g.count += 1;
        if (a.isBot) g.botCount += 1;
        if (a.authorName) g.authorCounts[a.authorName] = (g.authorCounts[a.authorName] || 0) + 1;
        if (a.preview && g.examples.length < 3) g.examples.push(`${a.authorName ? `${a.authorName}: ` : ''}${a.preview.slice(0, 140)}`);
      }
      return [...byKey.values()].map(g => ({
        ...g,
        authors: Object.entries(g.authorCounts).sort((x, y) => y[1] - x[1]).slice(0, 3).map(([name, count]) => ({ name, count }))
      })).sort((x, y) => y.count - x.count);
    }

    const SWEEP_ACTION_VERBS = {
      delete: ['Delete', 'Deleted'], archive: ['Archive', 'Archived'], summarise: ['Summarise', 'Summarised'],
      pin: ['Pin', 'Pinned'], quiet: ['Collapse', 'Collapsed'], keep: ['Keep', 'Kept'], skip: ['Protect', 'Protected']
    };

    // One row per kind + reason ("Delete 120 · Older than 48h"), with who
    // posted them and a few examples behind a disclosure — never a list of
    // every message.
    function showSweepReport(report, options = {}) {
      if (!report) return;
      const tidied = report.dryRun ? report.matched : report.executed;
      const groups = sweepReportGroups(report);
      const changes = groups.filter(g => !['skip', 'keep'].includes(g.kind));
      const protectedGroups = groups.filter(g => g.kind === 'skip');
      const kept = groups.filter(g => g.kind === 'keep').reduce((n, g) => n + g.count, 0);
      const plural = (n, word) => `${n.toLocaleString()} ${word}${n === 1 ? '' : 's'}`;
      const channelName = options.channelName || (sweepData?.policies || []).find(p => p.id === report.policyID)?.channelName;
      const channel = channelName ? ` in #${escapeHTML(channelName)}` : '';
      const headline = report.error
        ? 'The run stopped before taking any action.'
        : (tidied
          ? `${report.dryRun ? 'Would tidy' : 'Tidied'} ${plural(tidied, 'message')} of the ${report.scanned.toLocaleString()} checked${channel}.`
          : `Nothing ${report.dryRun ? 'would be' : 'was'} touched — the ${report.scanned.toLocaleString()} checked messages all stay.`);
      const groupRow = (g) => {
        const meta = SWEEP_ACTIONS[g.kind] || { icon: 'circle', state: 'neutral' };
        const verb = (SWEEP_ACTION_VERBS[g.kind] || [g.kind, g.kind])[report.dryRun ? 0 : 1];
        const soleAuthor = g.authors?.length === 1 && g.authors[0].count === g.count;
        const who = g.authors?.length
          ? `${g.botCount === g.count ? 'All from bots' : (g.botCount ? `${g.botCount} from bots` : 'From people')} · ${soleAuthor
            ? `all by ${escapeHTML(g.authors[0].name)}`
            : `mostly ${g.authors.map(a => `${escapeHTML(a.name)} (${a.count})`).join(', ')}`}`
          : '';
        const share = report.scanned ? Math.max(2, Math.round(g.count / report.scanned * 100)) : 0;
        return `
          <div class="sweep-group" style="--ops-color:var(--status-${({ warning: 'degraded', healthy: 'healthy', info: 'info' })[meta.state] || 'neutral'});">
            <div class="sweep-group-head">
              <span class="ops-chip" data-state="${meta.state}"><i class="lucide" data-lucide="${meta.icon}"></i></span>
              <div class="sweep-group-text">
                <div class="ub-item-title">${escapeHTML(verb)} ${plural(g.count, 'message')}</div>
                <div class="ub-item-sub">${escapeHTML(g.reason)}${who ? ` · ${who}` : ''}</div>
              </div>
            </div>
            <div class="sweep-group-bar"><span style="--share:${share}%;"></span></div>
            ${g.examples?.length ? `<details class="sweep-group-examples"><summary>Examples</summary>${g.examples.map(e => `<div class="sweep-wrap">${escapeHTML(e)}</div>`).join('')}</details>` : ''}
          </div>`;
      };
      const body = `
        <p class="sweep-report-headline">${headline}</p>
        ${report.error ? `<div class="ac-note patchy-dup-note sweep-report-error"><i class="lucide" data-lucide="triangle-alert"></i> ${escapeHTML(report.error)}</div>` : ''}
        ${report.summary ? `<div class="automation-editor-section sweep-report-section"><h3><i class="lucide" data-lucide="sparkles"></i> Digest</h3><div class="sweep-wrap sweep-report-digest">${escapeHTML(report.summary)}</div></div>` : ''}
        ${changes.length ? `<div class="ub-group-head sweep-report-section"><h2>${report.dryRun ? 'What would change' : 'What changed'}</h2></div><div class="ub-list glass sweep-groups">${changes.map(groupRow).join('')}</div>` : ''}
        ${protectedGroups.length ? `<div class="ub-group-head sweep-report-section"><h2>Protected</h2></div><div class="ub-list glass sweep-groups">${protectedGroups.map(groupRow).join('')}</div>` : ''}
        ${kept ? `<p class="ub-help sweep-report-kept">${plural(kept, 'other message')} ${report.dryRun ? 'would be' : 'were'} left alone.</p>` : ''}
      `;
      const title = options.title || `${report.dryRun ? 'Try run' : 'Run'} — ${report.policyName}`;
      showModal(title, body, `
        <span class="modal-hint sweep-report-time">${report.startedAt ? escapeHTML(formatTime(report.startedAt)) : ''}</span>
        ${options.onBack ? '<button id="sweepReportBack" class="secondary-action" type="button"><i class="lucide" data-lucide="chevron-left"></i> Back to rule</button>' : ''}
        <button class="primary-action" type="button" data-action="hideModal">Done</button>
      `, { wide: true });
      document.getElementById('sweepReportBack')?.addEventListener('click', options.onBack);
      refreshIcons();
    }

    async function deleteSweepPolicy(id) {
      if (!(await confirmDialog({ title: 'Delete this Sweep rule?', message: 'This can’t be undone.', confirmLabel: 'Delete', destructive: true }))) return;
      await postJSON('/api/sweep/policy/delete', { policyID: id });
      await loadSweep();
      renderSweepView();
    }

    // Opens the normal rule editor pre-filled from a suggestion, so the
    // channel, schedule and safety rails can be checked before anything is
    // created. Saving clears that channel's suggestions, like the app does.
    function reviewSweepSuggestion(id) {
      const suggestion = (sweepData.suggestions || []).find(s => s.id === id);
      if (!suggestion) return;
      const draft = newSweepPolicyDraft();
      Object.assign(draft, {
        name: `${SWEEP_KINDS[suggestion.strategyKind]?.label || 'Tidy'} · #${suggestion.channelName}`,
        guildID: suggestion.guildID, guildName: suggestion.guildName,
        channelID: suggestion.channelID, channelName: suggestion.channelName,
        strategies: [{ ...structuredClone(suggestion.proposedStrategy), id: autoNewID() }],
        schedule: structuredClone(suggestion.proposedSchedule)
      });
      draft.fromSuggestionChannelID = suggestion.channelID;
      openSweepPolicyEditor(null, draft);
    }

    async function clearSweepSuggestionsForChannel(channelID) {
      const ids = (sweepData.suggestions || []).filter(s => s.channelID === channelID).map(s => s.id);
      await Promise.all(ids.map(id => postJSON('/api/sweep/suggestions/dismiss', { suggestionID: id }).catch(() => {})));
    }

    async function dismissSweepSuggestion(id) {
      await postJSON('/api/sweep/suggestions/dismiss', { suggestionID: id });
      await loadSweep();
      renderSweepView();
    }
