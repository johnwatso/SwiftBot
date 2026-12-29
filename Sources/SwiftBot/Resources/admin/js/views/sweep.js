// Sweep: channel clean-up rules, suggestions, the rule editor and run reports.
    let sweepData = null;
    let selectedSuggestion = null;
    // Preserve local, unsaved edits across selection, navigation and resize.
    const sweepDrafts = new Map();
    const sweepDismissals = new Set();

    function clearSweepAccess() {
      sweepData = null;
      sweepDrafts.clear();
      sweepDismissals.clear();
      for (const id of ['sweepRulesList', 'sweepFindings', 'sweepScanTime', 'sweepMetrics', 'sweepAuditList']) {
        document.getElementById(id).replaceChildren();
      }
      if (currentView === 'sweep') dismissRouteDialogs();
    }

    async function loadSweep() {
      return readWithNotice('sweepRulesList', 'Sweep rules', async () => {
        const session = currentUser;
        const view = document.getElementById('sweepView');
        let next;
        try {
          next = await SwiftBotAPI.getJSON('/api/sweep', { channel: 'sweep', timeoutMs: 15000 });
        } catch (error) {
          if (session !== currentUser) return;
          if (error.status === 403) {
            clearSweepAccess();
            view.classList.add('access-denied');
          }
          throw error;
        }
        if (session !== currentUser) return;
        view.classList.remove('access-denied');
        sweepData = next;
        return sweepData;
      }, { hasData: () => !!sweepData, rerender: () => { if (currentView === 'sweep') renderSweepView(); } });
    }

    // ---- Sweep ----------------------------------------------------------
    // Rules list, suggestions, recent runs, and one editor for new and
    // existing rules (the server's update call inserts unknown IDs).
    const SWEEP_KINDS = {
      compact: { label: 'Trim old messages', icon: 'scissors', params: ['age'], blurb: 'Deletes messages older than the chosen age. Choose a source below.' },
      reduceNoise: { label: 'Expire and deduplicate bot posts', icon: 'activity', params: ['age'], blurb: 'Only bots and webhooks. Removes repeats and all matching posts older than the limit.' },
      keepLatest: { label: 'Keep only the newest', icon: 'list-ordered', params: ['keep'], blurb: 'Keeps the newest eligible matches across the selected scope. Older matches are permanently deleted.' },
      deduplicate: { label: 'Remove duplicates', icon: 'copy', params: [], blurb: 'Same source and identical text only. Keeps the newest copy and skips short conversation.' },
      archive: { label: 'Archive quiet threads', icon: 'archive', params: ['age'], blurb: 'Archives threads that have been quiet for the chosen time. They stay visible but collapsed.' },
      summarise: { label: 'AI digest', icon: 'sparkles', params: [], blurb: 'Writes an on-device digest of matching messages into the run report. Discord isn’t touched.' },
      quietChannel: { label: 'Mute bot chatter (in-app)', icon: 'bell-off', params: [], blurb: 'Marks routine bot chatter as muted in SwiftBot’s own views. Nothing changes in Discord.' },
      clearAll: { label: 'Clear temporary channel', icon: 'trash-2', params: [], blurb: 'Manual only. Deletes eligible messages in one bounded batch. Repeat after review if needed.' }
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

    let sweepSection = 'channels';
    let sweepBusy = false;
    let sweepRunPending = false;
    function enterSweep({ initial, changingPage }) {
      // Bootstrap has already read Sweep for Overview alerts.
      renderSweepView();
      if (!initial && changingPage) loadSweep().catch(() => {});
    }
    SwiftBotLifecycle.registerView('sweep', {
      activate() {
        SwiftBotLifecycle.setViewInterval('sweep', async () => {
          if (!sweepData?.isScanningSuggestions || sweepBusy || sweepRunPending) return;
          sweepBusy = true;
          try { await loadSweep(); } catch { /* The local notice offers Retry. */ } finally { sweepBusy = false; }
        }, 3000);
      }
    });

    function sweepCount(report, kind) {
      return sweepReportGroups(report).filter(g => g.kind === kind).reduce((n, g) => n + g.count, 0);
    }
    function sweepIsStale(item) {
      const time = Date.parse(item.createdAt || item.checkedAt);
      return !Number.isFinite(time) || Date.now() - time >= 86400000;
    }
    function sweepPlural(n, noun) {
      return `${n} ${noun}${n === 1 ? '' : 's'}`;
    }
    function sweepResult(report) {
      if (!report) return 'Never run';
      const action = report.dryRun ? sweepPlural(sweepCount(report,'delete'),'candidate') : `${report.executed} deleted`;
      const deferred = sweepCount(report, 'deferred');
      return [action, report.error ? 'Check run' : '', deferred ? `${deferred} deferred` : '', relativeTime(report.startedAt)].filter(Boolean).join(' · ');
    }
    function sweepScope(s) {
      const target = s.target;
      if (!target) return 'Review source';
      const source = ({everyone: 'Everyone', bots: 'Bots and webhooks', webhook: 'Webhook', author: s.fromBotsOnly ? 'Bot' : 'Author'})[target.source];
      const match = target.pattern === 'numbered' ? `“${target.value}” + digits` : target.pattern === 'prefix' ? `Starts with “${target.value}”` : target.pattern === 'exact' ? 'One exact text' : '';
      return [source + (target.sourceID ? ' ' + target.sourceID : ''), match].filter(Boolean).join(' · ');
    }
    function sweepMode(p) {
      if (p.needsReview) return 'Review required';
      if (!p.isEnabled) return 'Paused';
      if (sweepData.globalPaused || sweepData.pausedGuildIDs?.includes(p.guildID)) return 'Paused';
      return p.safety.dryRunOnly ? 'Simulation' : p.schedule.manual ? 'Manual only' : 'Scheduled';
    }
    function sweepRow(icon, title, detail, status, attr, extra = '', tone = 'info') {
      return `<button class="ub-item-main" type="button" ${attr}>
        <span class="ub-item-icon" style="--brand:var(${tone === 'suggestion' ? '--suggestion' : '--status-' + tone});"><i class="lucide" data-lucide="${icon}"></i></span>
        <span class="ub-item-text"><span class="ub-item-title">${escapeHTML(title)}</span>
          <span class="ub-item-sub sweep-wrap">${escapeHTML(detail)}</span></span>
        ${status ? `<span class="ub-item-status"><span class="ops-dot" data-state="${tone === 'degraded' ? 'warning' : tone === 'failed' ? 'error' : tone}"></span><span class="ub-item-status-text">${escapeHTML(status)}</span></span>` : ''}
        <i class="lucide ub-item-chevron" data-lucide="chevron-right"></i>
      </button>${extra}`;
    }
    function sweepGroup(title, rows, empty) {
      const list = rows.length ? `<div class="ub-list glass">${rows.join('')}</div>` : `<div class="ub-empty glass">${empty}</div>`;
      return title ? `<section class="ub-group"><div class="ub-group-head"><h2>${title} · ${rows.length}</h2></div>${list}</section>` : list;
    }
    function sweepFacts(o) {
      if (!o) return 'Not scanned';
      if (o.error) return o.error;
      if (!o.scanned) return 'No visible messages returned';
      const type = o.context || (!o.bots ? 'Conversation' : o.bots === o.scanned ? 'Automated' : 'Mixed activity');
      return `${type} · ${o.scanned - o.bots} human · ${o.bots - o.webhooks} bot · ${o.webhooks} webhook · ${o.engaged} engaged · ${o.rich} with media or embeds`;
    }
    async function sweepWrite(button, url, body, fallback) {
      if (button.disabled) return;
      button.disabled = true;
      try {
        await postJSON('/api/sweep/' + url, body);
        await loadSweep();
      } catch (error) { setMessage(error.message || fallback, 'error'); }
      finally { button.disabled = false; }
    }
    function renderSweepView() {
      if (!sweepData) return;
      const { policies = [], recentReports = [], observations = {}, suggestions = [], globalPaused, isScanningSuggestions: scanning } = sweepData;
      const fresh = suggestions.filter(s => s.proposedStrategy?.target && !sweepIsStale(s));
      const latest = p => recentReports.find(r => r.policyID === p.id && (!r.revision || r.revision === p.revision));
      const issues = policies.filter(p => p.needsReview || latest(p)?.error);
      const scheduled = policies.filter(p => !p.schedule.manual && p.isEnabled && !p.needsReview &&
        !globalPaused && !sweepData.pausedGuildIDs?.includes(p.guildID));
      const liveCount = scheduled.filter(p => !p.safety.dryRunOnly).length;
      const manualCount = policies.filter(p => p.schedule.manual && p.isEnabled && !p.needsReview).length;
      const scheduleDetail = scheduled.length ? sweepData.nextRunDescription
        : !globalPaused && manualCount ? sweepPlural(manualCount, 'manual rule') : '';
      const scheduleSummary = liveCount ? sweepPlural(liveCount, 'live schedule')
        : scheduled.length ? 'Scheduled simulations only' : 'No automatic runs';
      const failed = Object.values(observations).filter(o => o.error).length;
      const pause = document.getElementById('sweepPauseAll');
      pause.innerHTML = globalPaused ? '<i class="lucide" data-lucide="play"></i> Resume' : '<i class="lucide" data-lucide="pause"></i> Pause All';
      pause.onclick = () => sweepWrite(pause, 'pause', {paused: !globalPaused}, 'Could not change Sweep pause.');
      document.getElementById('sweepNewRule').onclick = openSweepNewRule;
      const scan = document.getElementById('sweepScan');
      scan.disabled = globalPaused && !scanning;
      scan.innerHTML = scanning ? `Cancel · ${Number(sweepData.scanProgressDone)}/${Number(sweepData.scanProgressTotal)}` : '<i class="lucide" data-lucide="sparkles"></i> Scan channels';
      document.getElementById('sweepScanTime').textContent = sweepData.lastSuggestionScanAt ? 'Last scan ' + relativeTime(sweepData.lastSuggestionScanAt) : 'Never scanned';
      document.getElementById('sweepSuggestionTitle').textContent = sweepSection === 'analysis' ? 'Channel scans' : 'Suggestions';
      scan.onclick = () => sweepWrite(scan, 'suggestions/scan', scanning ? {cancel:true} : {}, 'Scan failed.');
      const state = globalPaused ? 'Paused' : issues.length || failed ? 'Needs attention' : policies.length ? sweepData.state : 'Not configured';
      document.getElementById('sweepMetrics').innerHTML = [
        ubStatusCell(escapeHTML(state), [issues.length && sweepPlural(issues.length, 'rule issue'), failed && sweepPlural(failed,'failed scan')].filter(Boolean).join(' · ') || (scanning ? 'Checking channels' : sweepPlural(new Set(policies.map(p => p.channelID)).size, 'managed channel')), globalPaused || issues.length || failed ? 'warning' : policies.length && sweepData.stateTone === 'success' ? 'healthy' : 'neutral'),
        ubStatusCell(globalPaused ? 'Schedules paused' : scheduleSummary, escapeHTML(scheduleDetail)),
        ubStatusCell(`${sweepData.messagesTodayCount} deleted today`, sweepPlural(fresh.length, 'suggestion'))
      ].join('');
      document.querySelectorAll('[data-sweep-section]').forEach(btn => {
        const selected = btn.dataset.sweepSection === sweepSection;
        btn.setAttribute('aria-pressed', String(selected));
        btn.classList.toggle('active', selected);
        btn.onclick = () => { if (selectedSuggestion) detailInspector.close(false); sweepSection = btn.dataset.sweepSection; renderSweepView(); };
      });
      // A scan can finish between keyboard focus and activation. Re-resolve
      // the same control on its replacement row without scrolling the list.
      const focused = document.activeElement;
      const suggestionID = focused.closest('[data-suggestion-id]')?.dataset.suggestionId;
      const policyID = focused.closest('[data-policy-id]')?.dataset.policyId;
      const observationID = focused.dataset.observation;
      const rules = document.getElementById('sweepRulesList');
      const ideas = document.getElementById('sweepFindings');
      const history = document.getElementById('sweepAuditList');
      rules.classList.toggle('hidden', sweepSection !== 'channels');
      document.getElementById('sweepSuggestions').classList.toggle('hidden', sweepSection === 'history');
      history.classList.toggle('hidden', sweepSection === 'analysis');
      rules.innerHTML = sweepGroup('Rules', policies.map(p => {
        const mode = sweepMode(p);
        const canRun = ['Manual only','Scheduled','Simulation'].includes(mode);
        const manual = p.schedule.manual;
        const last = latest(p);
        const timing = manual ? (mode === 'Manual only' ? '' : 'Manual only') : sweepScheduleLabel(p.schedule);
        const detail = ['#' + p.channelName, p.guildName, timing, sweepResult(last)].filter(Boolean);
        const run = `<button type="button" class="mini-btn" data-sweep-run="${escapeHTML(p.id)}" ${canRun ? '' : 'disabled'}><i class="lucide" data-lucide="play"></i> Run</button>`;
        const toggle = `<label class="switch"><input type="checkbox" data-policy-enabled aria-label="Enable ${escapeHTML(p.name)} in #${escapeHTML(p.channelName)}" ${p.isEnabled ? 'checked' : ''} ${p.needsReview ? 'disabled' : ''}>
          <span class="switch-track"><span class="switch-knob"></span></span></label>`;
        const tone = last?.error || p.needsReview ? 'degraded' : !canRun ? 'neutral' : 'info';
        return `<div class="ub-item" data-policy-id="${escapeHTML(p.id)}">${sweepRow(SWEEP_KINDS[p.strategies[0]?.kind]?.icon || 'layers', p.name, detail.join(' · '), mode, 'data-policy-edit', run + toggle, tone)}</div>`;
      }), '<strong>No Sweep rules yet</strong><div class="ub-empty-sub">Scan for repeated messages or start with New Rule. Scans never delete messages.</div>');
      if (!globalPaused && policies.length && !liveCount) {
        const hint = document.createElement('p');
        hint.className = 'ub-help';
        const serverPaused = policies.some(p => p.isEnabled && !p.schedule.manual && sweepData.pausedGuildIDs?.includes(p.guildID));
        hint.textContent = serverPaused && !scheduled.length
          ? 'Scheduled cleanup is paused for this server. Use /sweep resume in Discord to resume its rules.'
          : scheduled.length
            ? 'Scheduled simulations record matches only. To delete automatically, review a rule and turn off Simulation only.'
            : 'For automatic cleanup, choose Daily or Repeat on an enabled rule and review it with Simulation only off. Clearing a channel always requires confirmation.';
        rules.append(hint);
      }
      rules.querySelectorAll('[data-policy-id]').forEach(row => {
        row.querySelector('[data-policy-edit]').onclick = () => openSweepPolicyEditor(row.dataset.policyId);
        const run = row.querySelector('[data-sweep-run]');
        run.onclick = () => runSweepPolicy(row.dataset.policyId, run);
        row.querySelector('[data-policy-enabled]').onchange = e => {
          const input = e.currentTarget;
          const policy = policies.find(p => p.id === row.dataset.policyId);
          // Resuming a live rule always requires a fresh simulation.
          if (input.checked && !policy.safety.dryRunOnly) {
            input.checked = false;
            openSweepPolicyEditor(policy.id, {...structuredClone(policy), isEnabled:true});
            return;
          }
          const enabled = input.checked;
          saveSwitch(input, async () => {
            await postJSON('/api/sweep/policy/toggle', {policyID:policy.id, enabled});
            policy.isEnabled = enabled;
            if (!row.isConnected || !sweepData) return;
            const mode = sweepMode(policy);
            row.querySelector('.ub-item-status-text').textContent = mode;
            run.disabled = mode === 'Paused';
          }, loadSweep);
        };
      });
      const records = Object.entries(observations);
      if (sweepSection === 'analysis') {
        const entries = records.sort(([,a],[,b]) => Number(!!b.error) - Number(!!a.error) || b.checkedAt.localeCompare(a.checkedAt));
        ideas.innerHTML = sweepGroup('', entries.map(([id,o]) => {
          const status = o.error ? 'Scan failed' : sweepIsStale(o) ? 'Stale' : o.overlap ? `${o.overlap} overlapping targets` : fresh.some(s => s.channelID === id) ? 'Recommendation' : 'No recommendation';
          return `<div class="ub-item">${sweepRow('hash', '#' + o.channelName, sweepFacts(o) + ' · ' + relativeTime(o.checkedAt), status, `data-observation="${escapeHTML(id)}"`, '', o.error ? 'failed' : 'info')}</div>`;
        }), scanning ? 'Scanning channels…' : 'No scans available. Choose Scan channels to check recent activity.');
        ideas.insertAdjacentHTML('afterbegin', `<div class="ub-list glass">${switchRow('sweepAutomatic','Daily analysis','Read up to 300 messages per channel on the Primary. Runs in small batches and never deletes messages.',sweepData.automaticAnalysis)}</div>`);
        document.getElementById('sweepAutomatic').onchange = e => {
          const input = e.currentTarget;
          saveSwitch(input, () => postJSON('/api/sweep/suggestions/scan', {automatic: input.checked}), loadSweep);
        };
        ideas.querySelectorAll('[data-observation]').forEach(row => row.onclick = () => showSweepChannel(row.dataset.observation));
      } else {
        const stale = suggestions.length - fresh.length || (records.length && records.every(([,o]) => sweepIsStale(o)));
        const message = scanning ? 'Scanning recent activity…' : stale ? 'Previous scans have expired. Scan again for current recommendations.' : !records.length ? 'Scan channels to look for exact repeats and recurring status updates.' : failed ? 'Some scans failed. See Analysis for details.' : 'No recurring clutter found in the latest scans.';
        ideas.innerHTML = sweepGroup('', fresh.map(s => {
          const count = s.projection?.matched;
          const impact = Number.isInteger(count) ? sweepPlural(count, 'candidate') + ' at scan' : 'Preview unavailable';
          const detail = ['#' + s.channelName, impact, sweepDrafts.has(s.id) ? 'Unsaved draft' : ''].filter(Boolean);
          return `<div class="ub-item" data-suggestion-id="${escapeHTML(s.id)}">${sweepRow(SWEEP_KINDS[s.proposedStrategy.kind]?.icon || 'sparkles', s.title,
            detail.join(' · '), '', 'data-suggestion-review aria-expanded="false"', '', 'suggestion')}</div>`;
        }), message);
        ideas.querySelectorAll('[data-suggestion-id]').forEach(row => row.querySelector('button').onclick = () => reviewSweepSuggestion(row.dataset.suggestionId));
      }
      if (!focused.isConnected) {
        let replacement;
        if (suggestionID) replacement = ideas.querySelector(`[data-suggestion-id="${CSS.escape(suggestionID)}"] button`);
        if (observationID) replacement = ideas.querySelector(`[data-observation="${CSS.escape(observationID)}"]`);
        if (policyID) {
          const action = focused.matches('[data-policy-enabled]') ? '[data-policy-enabled]' :
            focused.matches('[data-sweep-run]') ? '[data-sweep-run]' : '[data-policy-edit]';
          replacement = rules.querySelector(`[data-policy-id="${CSS.escape(policyID)}"] ${action}`);
        }
        if (focused.id === 'sweepAutomatic') replacement = ideas.querySelector('#sweepAutomatic');
        (replacement || document.querySelector('[data-sweep-section].active'))?.focus({preventScroll:true});
      }
      if (selectedSuggestion) {
        const next = fresh.find(s => s.id === selectedSuggestion.id);
        if (!next || suggestionVersion(next) !== suggestionVersion(selectedSuggestion)) {
          detailInspector.close();
          setMessage('This suggestion changed or expired. Review the latest scan.', 'info');
        } else detailInspector.mark();
      }
      for (const [id, saved] of sweepDrafts) {
        if (!fresh.some(s => s.id === id && saved.version === suggestionVersion(s))) {
          sweepDrafts.delete(id);
          setMessage('A draft expired with its scan. Review the latest suggestion before continuing.', 'info');
        }
      }
      if (sweepSection !== 'analysis') renderRunHistory(history, {
        title:'Run history', empty:'Scheduled and manual runs will appear here.',
        records:recentReports.map(sweepHistoryRecord)
      });
      refreshIcons();
    }

    function showSweepChannel(id) {
      const o = sweepData.observations[id];
      const suggestion = sweepData.suggestions.find(s => s.channelID === id && !sweepIsStale(s));
      const rules = sweepData.policies.filter(p => p.channelID === id);
      const reports = sweepData.recentReports.filter(r => r.channelID === id || rules.some(p => p.id === r.policyID));
      showModal('#' + o.channelName, `<p>${escapeHTML(sweepFacts(o))}</p>
        <p>Checked ${escapeHTML(formatTime(o.checkedAt))}${o.newest ? ' · Last post ' + escapeHTML(relativeTime(o.newest)) : ''}</p>
        ${o.overlap ? `<p>${o.overlap} messages matched multiple rules. Review their scopes together.</p>` : ''}
        ${rules.map(p => `<button class="secondary-action" type="button" data-edit-rule="${escapeHTML(p.id)}">${escapeHTML(p.name)} · ${escapeHTML(sweepMode(p))}</button>`).join('')}
        ${reports.slice(0,3).map(r => `<p>${escapeHTML(r.policyName)} · ${escapeHTML(sweepResult(r))}</p>`).join('')}
        ${suggestion ? `<p>${escapeHTML(suggestion.rationale)}</p>` : ''}`,
        `<button class="secondary-action" data-action="hideModal">Close</button><button class="secondary-action" id="sweepRescan">Rescan channel</button>
        ${suggestion ? '<button class="primary-action" id="sweepReview">Review</button>' : ''}`);
      document.querySelectorAll('[data-edit-rule]').forEach(b => b.onclick = () => openSweepPolicyEditor(b.dataset.editRule));
      document.getElementById('sweepRescan').onclick = e => commitEditor(e.currentTarget, () => postJSON('/api/sweep/suggestions/scan', {channelID:id}), loadSweep);
      if (suggestion) document.getElementById('sweepReview').onclick = () => reviewSweepSuggestion(suggestion.id);
    }

    async function toggleSweepPolicy(id, enabled) {
      await postJSON('/api/sweep/policy/toggle', { policyID: id, enabled });
      await loadSweep();
    }

    function newSweepPolicyDraft() {
      const guildID = (sweepData?.servers || [])[0]?.id || '';
      const now = isoDateNoMillis();
      return {
        id: autoNewID(), name: '', guildID, guildName: '', channelID: '', channelName: '',
        strategies: [{ id: autoNewID(), kind: 'deduplicate', ageHours: 48, keepCount: 1, fromBotsOnly: true }],
        schedule: { interval: { minutes: 60 } },
        safety: { maxMessagesPerRun: 200, dryRunOnly: true, minMessageAgeMinutes: 5, protectPinned: true, protectReacted: true },
        notice: { isEnabled: false, template: ':swiftbird: Swiftbot is managing this channel — it is cleared {time} {frequency}.', showVoiceAverages: false, pinnedMessageID: null },
        weeklyMVP: { isEnabled: false, weekday: 2, hour: 20, template: "🏆 This week's MVP is {winner} with {duration} this week!", lastPostedWeekKey: null, pinnedMessageID: null },
        isEnabled: true, createdAt: now, updatedAt: now, lastRunAt: null, nextRunAt: null
      };
    }

    // Starting points for New Rule. Each fills in tasks and a schedule; the
    // channel is always picked in the editor. `bots` covers webhooks too.
    const SWEEP_TEMPLATE_GROUPS = [
      { title:'Routine housekeeping', items:[
        {id:'repeats', title:'Repeated notifications', sub:'Keep one copy per bot or webhook and exact text.', icon:'copy', tasks:[{kind:'deduplicate',fromBotsOnly:true}], schedule:{daily:{hour:4}}},
        {id:'status', title:'Rolling status', sub:'Keep the latest updates from one chosen source.', icon:'list-ordered', tasks:[{kind:'keepLatest',fromBotsOnly:true,target:{source:'author',pattern:'any'}}], schedule:{interval:{minutes:180}}},
        {id:'daily', title:'Daily bot cleanup', sub:'At 4 am, trim bot and webhook posts at least 24 hours old.', icon:'calendar-clock', tasks:[{kind:'compact',ageHours:24,fromBotsOnly:true}],schedule:{daily:{hour:4}}},
        {id:'trim', title:'Expire old bot posts', sub:'Keep one week of bot and webhook activity.', icon:'clock', tasks:[{kind:'compact',ageHours:168,fromBotsOnly:true}],schedule:{daily:{hour:4}}},
        {id:'digest', title:'Daily digest', sub:'Summarise on this Mac with Apple Intelligence.',icon:'sparkles', tasks:[{kind:'summarise'}], schedule:{daily:{hour:9}}}
      ]},
      {title:'Temporary channels only', items:[
        {id:'clear',title:'Clear a batch',sub:'Manual confirmation every time. Protections and limits still apply.',icon:'trash-2',tasks:[{kind:'clearAll'}],schedule:{manual:{}}}
      ]}
    ];

    function openSweepNewRule() {
      if (selectedSuggestion) detailInspector.close();
      const tile = (t) => `
        <button class="ub-tile" type="button" data-sweep-template="${escapeHTML(t.id)}">
          <span class="ub-item-icon" style="--brand:var(--status-${t.id === 'clear' ? 'failed' : 'info'});"><i class="lucide" data-lucide="${t.icon}"></i></span>
          <span class="ub-tile-text"><span class="ub-tile-title">${escapeHTML(t.title)}</span><span class="ub-tile-sub">${escapeHTML(t.sub)}</span></span>
        </button>`;
      showModal('New Sweep rule', `
        <div class="automation-editor-section">
          <h3><i class="lucide" data-lucide="layout-grid"></i> Start from</h3>
          <div class="ub-tile-grid">
            <button class="ub-tile" type="button" data-sweep-template="">
              <span class="ub-item-icon" style="--brand:var(--status-neutral);"><i class="lucide" data-lucide="plus"></i></span>
              <span class="ub-tile-text"><span class="ub-tile-title">Blank rule</span><span class="ub-tile-sub">Choose tasks and a schedule yourself</span></span>
            </button>
          </div>
          ${SWEEP_TEMPLATE_GROUPS.map(g => `<div class="ub-tile-group-title">${escapeHTML(g.title)}</div><div class="ub-tile-grid">${g.items.map(tile).join('')}</div>`).join('')}
          <div class="ub-help">New rules start in simulation mode. Review a fresh sample before saving.</div>
        </div>
      `, '<button class="secondary-action" type="button" data-action="hideModal">Cancel</button>', { wide: true });
      document.querySelectorAll('#modalBody [data-sweep-template]').forEach(btn => btn.addEventListener('click', () => {
        openSweepTemplate(btn.dataset.sweepTemplate);
      }));
      refreshIcons();
    }

    function openSweepTemplate(id, channel = null) {
      const template = SWEEP_TEMPLATE_GROUPS.flatMap(g => g.items).find(t => t.id === id);
      if (!template) return openSweepPolicyEditor(null);
      const draft = newSweepPolicyDraft();
      draft.name = template.title;
      if (channel) {
        draft.guildID = channel.guildID;
        draft.channelID = channel.channelID;
        draft.name += ' · #' + channel.channelName;
      }
      draft.strategies = template.tasks.map(task => ({ id: autoNewID(), ageHours: 24, keepCount: 1, fromBotsOnly: false, ...task }));
      draft.schedule = structuredClone(template.schedule);
      openSweepPolicyEditor(null, draft);
    }

    // `resumeDraft` reopens the editor with unsaved edits (after a Simulate).
    function openSweepPolicyEditor(policyID, resumeDraft = null) {
      if (selectedSuggestion) detailInspector.close();
      const existing = policyID ? sweepData?.policies?.find(item => item.id === policyID) : null;
      if (policyID && !existing) {
        setMessage('Sweep rule could not be found.', 'error');
        return;
      }
      const isNew = !existing;
      const draft = resumeDraft || (existing ? structuredClone(existing) : newSweepPolicyDraft());
      draft.notice = draft.notice || newSweepPolicyDraft().notice;
      draft.weeklyMVP = draft.weeklyMVP || newSweepPolicyDraft().weeklyMVP;
      const proposal = sweepData.suggestions?.find(s => s.id === draft.suggestionID);
      if (draft.suggestionID && !proposal) return setMessage('This recommendation has changed. Check Analysis.', 'error');
      if (draft.needsReview && !resumeDraft) {
        draft.safety.dryRunOnly = true;
        if (draft.strategies.some(s => s.kind === 'clearAll')) draft.schedule = {manual:{}};
      }
      draft.safety.protectPinned = draft.safety.protectReacted = true;
      draft.safety.minMessageAgeMinutes = Math.max(5, draft.safety.minMessageAgeMinutes);
      draft.safety.maxMessagesPerRun = Math.min(300, draft.safety.maxMessagesPerRun);
      for (const task of draft.strategies) {
        if (!task.target) task.target = {source: task.fromBotsOnly || task.kind === 'reduceNoise' ? 'bots' : 'everyone',pattern:'any'};
        if (task.kind === 'clearAll') task.target = {source:'everyone',pattern:'any'};
        if (draft.needsReview && !resumeDraft && task.kind === 'keepLatest') task.target = {source:'',pattern:'any'};
      }
      const footer = `
        <div class="modal-footer-start">
          <button id="sweepEditorTry" class="secondary-action" type="button" title="Check current messages without saving"><i class="lucide" data-lucide="eye"></i> Simulate</button>
          ${proposal ? '<button id="sweepDismiss" class="tertiary-action" type="button">Dismiss for 30 days</button>' : ''}
          ${isNew ? '' : `
            <button id="sweepEditorRun" class="secondary-action" type="button" title="Run the saved configuration"><i class="lucide" data-lucide="play"></i> Run saved</button>
            <button id="sweepEditorDelete" class="secondary-action is-destructive" type="button"><i class="lucide" data-lucide="trash-2"></i> Delete</button>`}
        </div>
        <span id="sweepEditorHint" class="modal-hint"></span>
        <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
        <button id="sweepEditorSave" class="primary-action" type="button">Review &amp; save</button>`;
      if (isNew) {
        showModal('New Sweep Rule', '<div id="sweepEditorBody"></div>', footer, { wide: true });
      } else {
        showModal('Edit Sweep Rule', '<div id="sweepEditorBody"></div>', footer, { wide: true });
      }
      renderSweepEditor(draft);
      // A saved clear stays manual. Start a separate simulation without
      // carrying over its audience, notices or live approval.
      if (existing && !resumeDraft && existing.strategies.some(task => task.kind === 'clearAll')) {
        const setup = document.getElementById('seDailySetup');
        setup.classList.remove('hidden');
        setup.onclick = () => openSweepTemplate('daily', existing);
        document.getElementById('sweepEditorBody').addEventListener('input', () => setup.classList.add('hidden'), { once:true });
      }

      const finalize = () => {
        readSweepEditorInto(draft);
        const server = (sweepData.servers || []).find(s => s.id === draft.guildID);
        const channel = [...(sweepData.textChannelsByServer?.[draft.guildID] || []), ...(sweepData.voiceChannelsByServer?.[draft.guildID] || [])]
          .find(c => c.id === draft.channelID);
        return {
          ...draft, __extrasOpen: undefined, needsReview: undefined,
          name: draft.name.trim() || `Tidy #${channel?.name || 'channel'}`,
          guildName: server?.name || draft.guildName,
          channelName: channel?.name || draft.channelName,
          updatedAt: draft.updatedAt
        };
      };
      const simulate = async button => {
        const payload = finalize();
        if (sweepEditorIssue(draft)) return;
        let report;
        const saving = button.id === 'sweepEditorSave';
        const show = await commitEditor(button, async () => {
          const response = await postJSON('/api/sweep/draft/preview', payload);
          report = response.report || response;
          if (report.error) throw new Error(report.error);
          if (!report.dryRun || !Number.isInteger(report.scanned)) throw new Error('No simulation returned.');
        });
        if (!show) return;
        showSweepReport(report, {
          channelName:payload.channelName,
          draft: payload,
          onBack: () => openSweepPolicyEditor(policyID, draft),
          onSave: saving ? async event => {
            const control = event.currentTarget;
            const live = payload.isEnabled && !payload.safety.dryRunOnly;
            if (live && !(await confirmDialog({
              title: 'Activate live rule?',
              message: `${payload.guildName} · #${payload.channelName} · ${sweepScheduleLabel(payload.schedule)}. ${payload.schedule.manual ? 'Manual runs require confirmation.' : 'Scheduled runs permanently delete matching messages without another prompt.'} Up to ${payload.safety.maxMessagesPerRun} per run. This simulation found ${report.matched} candidates. Future counts may differ.${payload.weeklyMVP?.isEnabled ? ' Weekly MVP will post automatically.' : ''}`,
              confirmLabel:'Activate', destructive:true
            }))) return;
            await commitEditor(control, () => postJSON('/api/sweep/policy/update', {...payload, simulationID:report.id}), () => {
              sweepDrafts.delete(payload.suggestionID);
              return loadSweep();
            });
          } : null
        });
      };
      for (const id of ['sweepEditorTry','sweepEditorSave']) {
        document.getElementById(id).onclick = e => simulate(e.currentTarget);
      }
      document.getElementById('sweepDismiss')?.addEventListener('click', e =>
        commitEditor(e.currentTarget, () => postJSON('/api/sweep/suggestions/dismiss', {suggestionID:draft.suggestionID}), loadSweep));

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
      const run = document.getElementById('sweepEditorRun');
      if (run) {
        run.disabled = !['Manual only','Scheduled','Simulation'].includes(sweepMode(existing));
        run.onclick = () => runSweepPolicy(existing.id, run);
      }
      if (existing) bindEditorDelete('sweepEditorDelete', { title: `Delete “${existing.name}”?`, message: 'This can’t be undone.' },
        () => postJSON('/api/sweep/policy/delete', { policyID: existing.id }), () => {
          sweepData.policies = sweepData.policies.filter(item => item.id !== existing.id);
          if (currentView === 'sweep') renderSweepView();
          return loadSweep();
        });
    }

    function sweepEditorIssue(draft) {
      if (!draft.guildID) return 'Choose a server.';
      if (!draft.channelID) return 'Choose a channel to tidy.';
      if (!(draft.strategies || []).length) return 'Add at least one task.';
      if (document.querySelector('#sweepEditorBody input[type="number"]:invalid')) return 'Check the numeric limits.';
      for (const task of draft.strategies) {
        if (!task.target.source) return 'Choose which messages this task should manage.';
        if (['author','webhook'].includes(task.target.source) && !/^\d{1,20}$/.test(task.target.sourceID || '')) return 'Enter the Discord source ID.';
        if (task.target.pattern !== 'any' && !task.target.value?.trim()) return 'Enter the required pattern.';
        if (task.kind === 'archive') return 'Thread archiving is unavailable. Choose another task.';
      }
      if (draft.strategies.some(s => s.kind === 'clearAll') && (!draft.schedule.manual || draft.strategies.length > 1)) return 'Use a separate manual rule to clear a channel.';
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
      if (tryRun) tryRun.disabled = !!issue;
      const hint = document.getElementById('sweepEditorHint');
      editorValidity(save, hint, issue);
    }

    function renderSweepEditor(draft) {
      const root = document.getElementById('sweepEditorBody');
      if (!root) return;
      const rerender = event => {
        const control = event.currentTarget;
        const selector = control.id ? '#' + control.id : control.name ? 'input[name="seScheduleKind"]:checked' : `.se-task-kind[data-index="${control.dataset.index}"]`;
        readSweepEditorInto(draft);
        renderSweepEditor(draft);
        root.querySelector(selector)?.focus({preventScroll:true});
      };
      const number = (id, value, min, max, unit) => `<div class="patchy-interval"><input id="${id}" aria-label="${({ seInterval: 'Every', seMax: 'Max per run', seMinAge: 'Skip newer than' })[id] || (id.startsWith('seKeep') ? 'Keep' : 'Older than')} (${unit})" class="field-input" type="number" min="${min}" max="${max}" value="${escapeHTML(String(value))}" required><span>${unit}</span></div>`;

      const servers = sweepData.servers || [];
      const channels = sweepData.textChannelsByServer?.[draft.guildID] || [];
      const voiceChannels = sweepData.voiceChannelsByServer?.[draft.guildID] || [];
      const scheduleKind = draft.schedule?.interval ? 'interval' : (draft.schedule?.daily ? 'daily' : 'manual');

      const proposal = sweepData.suggestions?.find(s => s.id === draft.suggestionID);
      const clear = draft.strategies.some(s => s.kind === 'clearAll');
      const tasks = (draft.strategies || []).map((strategy, i) => {
        const kind = SWEEP_KINDS[strategy.kind] || SWEEP_KINDS.compact;
        const t = strategy.target;
        const locked = !!draft.suggestionID || ['exact','numbered'].includes(t.pattern);
        if (draft.suggestionID) {
          return editorRow('Matches', `<span class="sweep-wrap">${escapeHTML(sweepScope(strategy))}</span>`)
            + (strategy.kind === 'keepLatest' ? editorRow('Keep', number('seKeep0',strategy.keepCount,1,300,'newest'),'seKeep0') : '');
        }
        const scope = locked ? `<p class="sweep-wrap">${escapeHTML(sweepScope(strategy))}</p>` : strategy.kind === 'clearAll' ? '' :
          editorRow('Source', `<select id="seSource${i}" class="field-select se-source">${!t.source ? '<option value="" selected>Choose a source</option>' : ''}${Object.entries({bots:'Bots and webhooks',author:'One author',webhook:'One webhook',everyone:'Everyone, including people'}).filter(([v]) => strategy.kind !== 'reduceNoise' || v !== 'everyone').map(([v,label]) => `<option value="${v}" ${v === t.source ? 'selected' : ''}>${label}</option>`).join('')}</select>`, 'seSource'+i)
          + (['author','webhook'].includes(t.source) ? editorRow('Discord ID', `<input id="seID${i}" inputmode="numeric" class="field-input" value="${escapeHTML(t.sourceID || '')}">`,'seID'+i) : '')
          + editorRow('Message', `<select id="seMatch${i}" class="field-select se-match"><option value="any">Any eligible text</option><option value="prefix" ${t.pattern === 'prefix' ? 'selected' : ''}>Starts with</option></select>`,'seMatch'+i)
          + (t.pattern === 'prefix' ? editorRow('Exact prefix', `<input id="sePrefix${i}" maxlength="160" class="field-input" value="${escapeHTML(t.value || '')}">`,'sePrefix'+i) : '');
        return `
          <div class="sweep-task" data-task-index="${i}">
            <div class="sweep-task-head">
              <span class="ub-item-icon" style="--brand:${strategy.kind === 'clearAll' ? 'var(--status-failed)' : 'var(--status-info)'};"><i class="lucide" data-lucide="${kind.icon}"></i></span>
              <select ${locked ? 'disabled' : ''} aria-label="Task ${i + 1} type" class="field-select se-task-kind" data-index="${i}">${Object.entries(SWEEP_KINDS).filter(([v]) => !['clearAll','archive','quietChannel'].includes(v) || v === strategy.kind).map(([value, k]) => `<option value="${value}" ${value === strategy.kind ? 'selected' : ''}>${k.label}</option>`).join('')}</select>
              ${(draft.strategies || []).length > 1 ? `<button class="icon-btn we-remove" type="button" data-remove-task="${i}" aria-label="Remove task"><i class="lucide" data-lucide="x"></i></button>` : ''}
            </div>
            <div class="ub-help">${kind.blurb}</div>${scope}
            <div class="sweep-task-params">
              ${kind.params.includes('age') ? `<label class="sweep-param">Older than ${number(`seAge${i}`, strategy.ageHours, 1, 8760, 'hours')}</label>` : ''}
              ${kind.params.includes('keep') ? `<label class="sweep-param">Keep ${number(`seKeep${i}`, strategy.keepCount, 1, 1000, 'newest')}</label>` : ''}
            </div>
          </div>`;
      }).join('');

      const hourOptions = (selected) => Array.from({ length: 24 }, (_, h) => `<option value="${h}" ${h === selected ? 'selected' : ''}>${gameTrackerHourLabel(h)}</option>`).join('');
      const notice = draft.notice;
      const mvp = draft.weeklyMVP;

      const nameRow = editorRow('Rule name', `<input id="seName" class="field-input" value="${escapeHTML(draft.name)}" placeholder="Defaults to “Tidy #channel”">`, 'seName');
      const previous = sweepData.recentReports.filter(r => r.policyID === draft.id && (!r.revision || r.revision === draft.revision)).slice(0,3);
      const observation = sweepData.observations?.[draft.channelID];
      root.innerHTML = `
        ${proposal ? `<p class="sweep-wrap"><strong>${escapeHTML(proposal.title)}</strong> · ${escapeHTML(relativeTime(proposal.createdAt))}<br>${escapeHTML(proposal.rationale)}</p>` : ''}
        ${draft.needsReview ? '<p class="inline-result">Legacy rule on hold. Verify the source and retention. Simulation mode is selected for review.</p>' : ''}
        ${observation ? `<p class="ub-help">${escapeHTML(sweepFacts(observation))} · ${sweepIsStale(observation) ? 'Stale scan' : escapeHTML(relativeTime(observation.checkedAt))}</p>` : ''}
        ${previous.length ? `<p class="ub-help">${previous.length === 3 && previous.every(r => !r.matched && !r.error) ? 'No candidates in three runs. ' : ''}Last run · ${escapeHTML(sweepResult(previous[0]))} ${escapeHTML(previous[0].error || '')} ${draft.nextRunAt && !draft.schedule.manual ? ' · Next ' + escapeHTML(formatTime(draft.nextRunAt)) : ''}</p>` : ''}
        ${proposal ? editorSection('hash', escapeHTML(draft.guildName + ' · #' + draft.channelName), nameRow + tasks) : editorSection('hash', 'Channel',
          editorRow('Server', `<select id="seGuild" aria-label="Server" class="field-select">${servers.map(s => `<option value="${escapeHTML(s.id)}" ${s.id === draft.guildID ? 'selected' : ''}>${escapeHTML(s.name)}</option>`).join('')}</select>`)
          + editorRow('Channel', `<select id="seChannel" class="field-select" data-channel-picker><option value="">Select a channel</option>${
              voiceChannels.length ? `<optgroup label="Text channels">` : ''}${channels.map(c => `<option value="${escapeHTML(c.id)}" ${c.id === draft.channelID ? 'selected' : ''}>#${escapeHTML(c.name)}</option>`).join('')}${
              voiceChannels.length ? `</optgroup><optgroup label="Voice channel chats">${voiceChannels.map(c => `<option value="${escapeHTML(c.id)}" ${c.id === draft.channelID ? 'selected' : ''}>🔊 ${escapeHTML(c.name)}</option>`).join('')}</optgroup>` : ''}</select>`)
          + nameRow)
          + editorSection('list-checks', 'Tasks', tasks + (clear ? '' : `<div class="wiki-actions"><button id="seAddTask" ${draft.strategies.length >= 8 ? 'disabled' : ''} class="secondary-action" type="button"><i class="lucide" data-lucide="plus"></i> Add task</button></div>`))}
        ${editorSection('calendar-clock', 'Schedule',
          `<div class="segmented sweep-segment" role="radiogroup">${['manual', 'interval', 'daily'].map(k => `
            <label class="sweep-segment-option"><input type="radio" name="seScheduleKind" ${clear ? 'disabled' : ''} value="${k}" ${k === scheduleKind ? 'checked' : ''}><span>${({ manual: 'Manual', interval: 'Repeat', daily: 'Daily' })[k]}</span></label>`).join('')}</div>`
          + (scheduleKind === 'interval' ? editorRow('Every', number('seInterval', draft.schedule.interval.minutes, 5, 43200, 'minutes')) : '')
          + (scheduleKind === 'daily' ? editorRow('At', `<select id="seDailyHour" class="field-select prefs-control">${hourOptions(Number(draft.schedule.daily.hour) || 0)}</select>`) : '')
          + (clear ? `<div class="ub-help">Clearing a channel requires confirmation each time. A separate daily rule can trim old bot and webhook posts.</div>
            <button id="seDailySetup" class="secondary-action hidden" type="button">Set up daily bot cleanup</button>`
            : scheduleKind === 'manual' ? '<div class="ub-help">Run starts this rule once. Choose Daily or Repeat for automatic runs.</div>'
            : '<div class="ub-help">Times use the bot’s local clock. Turn off Simulation only to allow scheduled changes.</div>'))}
        ${editorSection('shield-check', 'Safety',
          editorToggle('seDryRun', draft.safety.dryRunOnly, 'Simulation only', 'Record counts without deleting messages or posting notices and MVPs.')
          + '<p class="ub-help">Checks the latest 300 messages. Always protects pins, reactions, replies, visible parent messages, files, embeds and managed announcements.</p>'
          + editorRow('Max per run', number('seMax', draft.safety.maxMessagesPerRun, 1, 300, 'messages'))
          + editorRow('Skip newer than', number('seMinAge', draft.safety.minMessageAgeMinutes, 5, 43200, 'minutes')))}
        <details class="automation-editor-section wiki-advanced" ${notice.isEnabled || mvp.isEnabled || draft.__extrasOpen ? 'open' : ''}>
          <summary><i class="lucide" data-lucide="pin"></i> Channel notice &amp; weekly MVP</summary>
          ${editorToggle('seNotice', notice.isEnabled, 'Pin a managed-channel notice', 'Posted and kept up to date after each live run. The notice is never deleted by this rule.')}
          ${notice.isEnabled ? editorRow('Notice', `<textarea id="seNoticeText" class="field-input" rows="2">${escapeHTML(notice.template)}</textarea><div class="ub-help">Placeholders: {time} (e.g. “at 4 AM”) · {frequency} (e.g. “daily”)</div>`)
            + editorToggle('seNoticeVoice', notice.showVoiceAverages, 'Show 7-day voice leaderboard', '') : ''}
          ${editorToggle('seMVP', mvp.isEnabled, 'Announce the 7-day voice MVP', 'Keeps one pinned MVP card up to date each week and mentions the winner.')}
          ${mvp.isEnabled ? editorRow('When', `<div class="sweep-inline"><select id="seMVPDay" class="field-select">${SWEEP_WEEKDAYS.map((d, i) => `<option value="${i + 1}" ${i + 1 === Number(mvp.weekday) ? 'selected' : ''}>${d}</option>`).join('')}</select><select id="seMVPHour" class="field-select">${hourOptions(Number(mvp.hour) || 0)}</select></div>`)
            + editorRow('Message', `<textarea id="seMVPText" class="field-input" rows="2">${escapeHTML(mvp.template)}</textarea><div class="ub-help">Placeholders: {winner} · {duration}</div>`)
            + editorRow('', `<div class="sweep-inline"><button id="seMVPTest" class="secondary-action" type="button"><i class="lucide" data-lucide="send"></i> Send test MVP</button><span id="seMVPTestHint" class="ub-help sweep-test-hint">Posts a real message now; it won’t affect the weekly schedule.</span></div>`) : ''}
        </details>
        ${editorToggle('seEnabled', draft.isEnabled, 'Rule is on', '', { layoutClass: 'sweep-enabled-toggle' })}
      `;

      const mutate = (change) => () => { readSweepEditorInto(draft); change(); renderSweepEditor(draft); };
      document.getElementById('seGuild')?.addEventListener('change', mutate(() => { draft.channelID = ''; }));
      document.getElementById('seAddTask')?.addEventListener('click', mutate(() => {
        draft.strategies.push({ id: autoNewID(), kind: 'compact', ageHours: 24, keepCount: 1, fromBotsOnly: true, target:{source:'bots',pattern:'any'} });
      }));
      root.querySelectorAll('[data-remove-task]').forEach(btn => btn.addEventListener('click', mutate(() => draft.strategies.splice(Number(btn.dataset.removeTask), 1))));
      root.querySelectorAll('.se-task-kind, .se-source, .se-match, input[name="seScheduleKind"], #seNotice, #seMVP').forEach(el => el.addEventListener('change', rerender));
      root.querySelector('.wiki-advanced')?.addEventListener('toggle', e => { draft.__extrasOpen = e.target.open; });
      root.oninput = root.onchange = () => {
        const run = document.getElementById('sweepEditorRun');
        if (run) run.disabled = true;
        updateSweepEditorValidity(draft);
      };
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
        strategy.ageHours = Math.min(8760, Math.max(1, num(`seAge${i}`, strategy.ageHours)));
        strategy.keepCount = Math.min(1000, Math.max(1, num(`seKeep${i}`, strategy.keepCount)));
        if (el(`seSource${i}`)) {
          const source = el(`seSource${i}`).value;
          const pattern = el(`seMatch${i}`).value;
          const prior = strategy.target;
          strategy.target = {source, pattern};
          if (['author','webhook'].includes(source)) strategy.target.sourceID = source === prior.source ? el(`seID${i}`)?.value.trim() || '' : '';
          if (pattern === 'prefix') strategy.target.value = el(`sePrefix${i}`)?.value || '';
          strategy.fromBotsOnly = source === 'bots' || strategy.kind === 'reduceNoise' || (source === 'author' && prior.source === source && strategy.fromBotsOnly);
        }
      });
      if (draft.suggestionID && el('seKeep0')) draft.strategies[0].keepCount = num('seKeep0',1);
      const kind = document.querySelector('input[name="seScheduleKind"]:checked')?.value;
      if (kind === 'manual') draft.schedule = { manual: {} };
      if (kind === 'interval') draft.schedule = { interval: { minutes: num('seInterval', draft.schedule?.interval?.minutes || 60) } };
      if (kind === 'daily') draft.schedule = { daily: { hour: num('seDailyHour', draft.schedule?.daily?.hour ?? 4) } };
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

    async function runSweepPolicy(id, button) {
      const policy = sweepData.policies.find(p => p.id === id);
      if (!policy || !button || button.disabled) return;
      if (sweepRunPending) return setMessage('A Sweep run is already in progress.', 'info');
      // Keep scan polling from replacing the initiating row during the read or confirmation.
      sweepRunPending = true;
      button.disabled = true;
      const simulation = policy.safety.dryRunOnly;
      let recorded = false;
      try {
        const body = { policyID: id };
        const response = await postJSON(simulation ? '/api/sweep/policy/run' : '/api/sweep/policy/preview', body);
        recorded = simulation;
        let report = response.report || response;
        if (!button.isConnected || currentView !== 'sweep') return;
        if (report.error) throw new Error(report.error);
        if (!report.dryRun || !Number.isInteger(report.matched) || report.matched < 0) throw new Error('Simulation unavailable.');
        const fresh = report.id && report.policyID === id && report.revision === policy.revision &&
          (!report.channelID || report.channelID === policy.channelID);
        if (!fresh && (!simulation || report.policyID)) throw new Error('The rule changed. Refresh Sweep and try again.');
        if (fresh) {
          const clear = policy.strategies.some(s => s.kind === 'clearAll');
          const counts = [`${report.scanned} scanned`, `${report.suppressed} protected`];
          for (const [kind, label] of [['keep','retained'], ['outside','outside scope'], ['deferred','deferred']]) {
            const count = sweepCount(report, kind);
            if (count) counts.push(`${count} ${label}`);
          }
          const message = [
            `${policy.guildName} · #${policy.channelName} · ${policy.name}`,
            policy.strategies.map(sweepScope).join(' / '),
            counts.join(' · '),
            report.matched ? `Permanently delete ${sweepPlural(report.matched, 'message')} now? This cannot be undone.` : 'No messages will be deleted.',
            policy.notice?.isEnabled && 'The managed notice will be updated.',
            simulation && 'The rule will stay in Simulation only mode.',
            policy.schedule.manual && 'This rule has no automatic cleanup schedule.'
          ].filter(Boolean).join('\n');
          const confirmed = await confirmDialog({
            title: simulation ? 'Run live once?' : clear ? 'Clear this temporary channel?' : 'Run saved rule?',
            message, confirmLabel: report.matched ? `Delete ${report.matched}` : 'Run live', destructive:true
          });
          if (!button.isConnected || currentView !== 'sweep') return;
          if (confirmed) {
            body.simulationID = report.id;
            if (simulation) body.liveOnce = true;
            if (clear) body.confirmChannelID = policy.channelID;
            const result = await postJSON('/api/sweep/policy/run', body);
            recorded = true;
            report = result.report || result;
          } else if (!simulation) return;
        }
        if (button.closest('#modalOverlay.active')) hideModal();
        setMessage(report.error || (report.dryRun ? `Simulation complete · ${sweepPlural(report.matched,'candidate')}. Nothing deleted.` : `${sweepPlural(report.executed,'message')} deleted.`), report.error ? 'error' : 'success');
      } catch (error) { setMessage(error.message || 'Could not run this rule. Check the Primary and permissions.', 'error'); }
      finally {
        sweepRunPending = false;
        button.disabled = false;
        if (recorded && currentView === 'sweep') await loadSweep();
      }
    }
    async function previewSweepPolicy(id) {
      try {
        const response = await postJSON('/api/sweep/policy/preview', { policyID:id });
        showSweepReport(response.report || response);
      } catch (error) { setMessage(error.message || 'Simulation unavailable.', 'error'); }
    }
    function showSweepReportById(id) {
      const report = sweepData.recentReports.find(r => r.id === id);
      if (report) showSweepReport(report);
    }

    function sweepHistoryRecord(report) {
      const policy = sweepData.policies.find(p => p.id === report.policyID);
      const server = report.channelID && [
        ...Object.entries(sweepData.textChannelsByServer || {}),
        ...Object.entries(sweepData.voiceChannelsByServer || {})
      ].find(([,channels]) => channels.some(c => c.id === report.channelID));
      const channel = server && server[1].find(c => c.id === report.channelID);
      const guild = server && sweepData.servers?.find(g => g.id === server[0]);
      const error = runDiagnosticText(report.error);
      const status = error || report.failed > 0 ? 'Failed' : 'Success';
      const mode = report.dryRun ? 'Simulation' : 'Live';
      const outcome = error || (report.failed > 0 ? sweepPlural(report.failed,'deletion') + ' unconfirmed'
        : report.matched === 0 && report.executed === 0 ? 'No deletion candidates'
        : report.dryRun ? (Number.isInteger(report.matched) ? sweepPlural(report.matched,'deletion candidate') : 'Simulation complete')
        : Number.isInteger(report.executed) ? sweepPlural(report.executed,'message') + ' deleted' : 'Counts unavailable');
      const facts = [['Server',guild?.name], ['Channel',channel && '#' + channel.name],
        ['Current rule',policy ? (policy.name === report.policyName ? '' : policy.name) : 'No longer available'],
        ['Scanned',report.scanned],
        ['Protected',report.suppressed], ['Candidates',report.matched],
        ['Deleted',report.dryRun ? null : report.executed], ['Unconfirmed',report.failed || null],
        ['Deferred',report.groups ? sweepCount(report,'deferred') : null]];
      const {id,policyID,revision,startedAt,durationMS,scanned,matched,suppressed,executed,failed,dryRun} = report;
      return {
        key:id, bindRow:button => { button.dataset.reportId = id; }, title:report.policyName || 'Sweep rule', subtitle:mode,
        status, outcome, timestamp:startedAt, timeLabel:'Started', durationMS, facts,
        diagnostic:{id,policyID,revision,startedAt,durationMS,scanned,matched,suppressed,executed,failed,dryRun,error},
        actions:[{label:'View report', perform:() => showSweepReport(report)},
          ...(policy ? [{label:'Edit rule', perform:() => {
            if (sweepData.policies.some(p => p.id === policyID)) openSweepPolicyEditor(policyID);
            else setMessage('This rule is no longer available.', 'error');
          }}] : [])]
      };
    }

    function sweepReportGroups(report) {
      if (report.groups) return report.groups;
      const byKey = new Map();
      for (const a of report.actions || []) {
        const key = `${a.kind}|${a.reason}`;
        if (!byKey.has(key)) byKey.set(key, { kind: a.kind, reason: a.reason, count: 0, botCount: 0, authorCounts: Object.create(null), examples: [] });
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

    function showSweepReport(report, options = {}) {
      if (!report) return;
      const order = ['delete','keep','skip','deferred','outside'];
      const groups = [...sweepReportGroups(report)].sort((a,b) => order.indexOf(a.kind) - order.indexOf(b.kind));
      const draft = options.draft;
      const channel = options.channelName || sweepData.policies.find(p =>
        p.id === report.policyID && (!report.channelID || report.channelID === p.channelID))?.channelName;
      const headline = report.dryRun ? `${sweepPlural(draft ? report.matched : sweepCount(report,'delete'), 'deletion candidate')} · No messages deleted` : `${report.executed} deleted · ${report.failed || 0} unconfirmed`;
      const plural = (n, word) => `${n.toLocaleString()} ${word}${n === 1 ? '' : 's'}`;
      const groupRow = (g) => {
        const meta = SWEEP_ACTIONS[g.kind] || { icon: 'circle', state: 'neutral' };
        const verb = ({delete:'Eligible for deletion',skip:'Protected',keep:'Retained',outside:'Outside scope',deferred:'Deferred'})[g.kind] || g.kind;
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
                <div class="ub-item-title">${escapeHTML(verb)} · ${plural(g.count, 'message')}</div>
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
        <p class="ub-help">${channel ? '#' + escapeHTML(channel) + ' · ' : ''}${report.scanned} scanned · ${report.suppressed} protected · ${sweepCount(report,'deferred')} deferred</p>
        ${draft ? `<p class="sweep-wrap">${escapeHTML(draft.guildName)} · ${escapeHTML(sweepScheduleLabel(draft.schedule))} · ${draft.safety.dryRunOnly ? 'Simulation only' : 'Live'}<br>${draft.strategies.map(s => escapeHTML(s.kind === 'compact' ? sweepScope(s) + ' · At least ' + sweepPlural(s.ageHours, 'hour') + ' old' : sweepScope(s))).join('<br>')}</p>` : ''}
        <div class="ub-list glass sweep-groups">${groups.map(groupRow).join('')}</div>
        ${draft ? '<p class="ub-help">This sample expires in five minutes. Future runs check the channel again.</p>' : ''}
      `;
      const title = `${report.dryRun ? 'Simulation' : 'Live run'} · ${report.policyName}`;
      showModal(title, body, `
        <span class="modal-hint sweep-report-time">${report.startedAt ? escapeHTML(formatTime(report.startedAt)) : ''}</span>
        ${options.onBack ? '<button id="sweepReportBack" class="secondary-action" type="button">Back to rule</button>' : ''}
        ${options.onSave ? `<button class="primary-action" type="button" id="sweepConfirmSave">${!draft.isEnabled ? 'Save inactive' : draft.safety.dryRunOnly ? 'Save simulation' : 'Activate live rule'}</button>` : options.onBack ? '' : '<button class="primary-action" type="button" data-action="hideModal">Done</button>'}
      `, { wide: true });
      document.getElementById('sweepReportBack')?.addEventListener('click', options.onBack);
      document.getElementById('sweepConfirmSave')?.addEventListener('click', options.onSave);
      refreshIcons();
    }

    async function deleteSweepPolicy(id) {
      if (!(await confirmDialog({ title: 'Delete this Sweep rule?', message: 'This can’t be undone.', confirmLabel: 'Delete', destructive: true }))) return;
      await postJSON('/api/sweep/policy/delete', { policyID: id });
      await loadSweep();
    }

    // Opens the normal rule editor pre-filled from a suggestion, so the
    // channel, schedule and safety rails can be checked before anything is
    // created. Saving clears that channel's suggestions, like the app does.
    function suggestionVersion(s) {
      return JSON.stringify([s.guildID, s.channelID, s.createdAt, s.proposedStrategy, s.proposedSchedule]);
    }

    function reviewSweepSuggestion(id) {
      const suggestion = sweepData.suggestions?.find(s => s.id === id);
      if (!suggestion?.proposedStrategy?.target || sweepIsStale(suggestion)) {
        setMessage('Rescan this channel first.', 'error');
        return;
      }
      // A cancelled editor can still own the review fields in the hidden modal.
      if (document.querySelector('#modalOverlay.active, #modalBody #sweepEditorBody')) dismissRouteDialogs();
      if (sweepDismissals.has(id)) {
        setMessage('Dismissing this suggestion…', 'info');
        return;
      }
      const version = suggestionVersion(suggestion);
      const saved = sweepDrafts.get(id);
      const draft = saved?.version === version ? saved.draft : {
        ...newSweepPolicyDraft(), suggestionID: id, name: suggestion.title,
        guildID: suggestion.guildID, guildName: suggestion.guildName,
        channelID: suggestion.channelID, channelName: suggestion.channelName,
        strategies: [{ ...structuredClone(suggestion.proposedStrategy), id: autoNewID() }],
        schedule: structuredClone(suggestion.proposedSchedule)
      };
      const task = draft.strategies[0];
      const schedules = [suggestion.proposedSchedule, {manual:{}}, {interval:{minutes:60}}, {interval:{minutes:180}}, {daily:{hour:4}}]
        .filter((item, i, items) => items.findIndex(other => sweepScheduleLabel(other) === sweepScheduleLabel(item)) === i);
      const impact = suggestion.projection;
      const fact = (label, count, tone = '') => `<div><dt>${label}</dt><dd class="${tone}">${Number.isInteger(count) ? count.toLocaleString() : 'Unavailable'}</dd></div>`;
      const opener = () => sweepSection === 'analysis'
        ? document.querySelector(`[data-observation="${CSS.escape(suggestion.channelID)}"]`)
        : document.querySelector(`[data-suggestion-id="${CSS.escape(id)}"] [data-suggestion-review]`);
      const panel = detailInspector.open({
        title: 'Review suggestion', icon: 'sparkles', opener,
        onClose: () => { selectedSuggestion = null; },
        body: `<h3>${escapeHTML(suggestion.title)}</h3>
          <p class="detail-note">#${escapeHTML(draft.channelName)} · ${escapeHTML(draft.guildName)}</p>
          <p>${escapeHTML(suggestion.rationale)}</p>
          <section><h4>Preview at scan · ${escapeHTML(relativeTime(suggestion.createdAt))}</h4>
            ${impact ? `<dl>${fact('Messages scanned', impact.scanned)}${fact('Observed examples', suggestion.evidenceCount)}${fact('Deletion candidates', impact.matched, 'run-degraded')}${fact('Protected', impact.suppressed, 'run-healthy')}</dl>` : '<p>Preview unavailable. Simulate for current counts.</p>'}
          </section>
          <section>
            <label>Schedule<select class="field-select" id="suggestionSchedule">${schedules.map((item, i) =>
              `<option value="${i}" ${sweepScheduleLabel(item) === sweepScheduleLabel(draft.schedule) ? 'selected' : ''}>${escapeHTML(sweepScheduleLabel(item))}</option>`).join('')}</select></label>
            <label>Rule name<input id="seName" class="field-input" value="${escapeHTML(draft.name)}"></label>
            ${task.kind === 'keepLatest' ? `<label>Newest matches to keep<input type="number" min="1" max="300" required id="seKeep0" class="field-input" value="${escapeHTML(String(task.keepCount))}"></label>` : ''}
            <p class="detail-note">${escapeHTML(sweepScope(task))}</p>
          </section>
          <section class="detail-note"><i class="lucide" data-lucide="shield-check"></i> Pins and reactions are protected. No messages have been deleted. Simulate to check current matches.</section>
          <p class="detail-note" data-draft-note role="status">${saved ? 'Unsaved draft kept for this session.' : ''}</p>`,
        footer: `<div role="alert"></div>
          <button type="button" class="primary-action" data-continue>Continue to editor</button>
          <button type="button" class="secondary-action" id="sweepEditorTry">Simulate</button>
          <button type="button" class="tertiary-action" id="sweepDismiss">Dismiss suggestion for 30 days</button>`
      });
      selectedSuggestion = suggestion;
      const schedule = panel.querySelector('select');
      const name = panel.querySelector('#seName');
      const keep = panel.querySelector('#seKeep0');
      const feedback = panel.querySelector('[role=alert]');
      const persist = () => {
        draft.schedule = structuredClone(schedules[schedule.selectedIndex]);
        draft.name = name.value;
        if (keep) task.keepCount = keep.value;
        const subtitle = opener()?.querySelector('.ub-item-sub');
        if (sweepSection === 'channels' && subtitle && !sweepDrafts.has(id)) subtitle.append(' · Unsaved draft');
        sweepDrafts.set(id, {draft, version});
        panel.querySelector('[data-draft-note]').textContent = 'Unsaved draft kept for this session.';
      };
      panel.querySelector('.detail-content').oninput = persist;
      const proceed = simulate => {
        if (keep && !keep.reportValidity()) return;
        if (sweepIsStale(suggestion)) { feedback.textContent = 'This scan expired. Rescan the channel first.'; return; }
        const next = structuredClone(draft);
        next.name = name.value;
        if (keep) next.strategies[0].keepCount = keep.valueAsNumber;
        next.schedule = structuredClone(schedules[schedule.selectedIndex]);
        openSweepPolicyEditor(null, next);
        if (simulate) document.getElementById('sweepEditorTry').click();
      };
      panel.querySelector('[data-continue]').onclick = () => proceed(false);
      panel.querySelector('#sweepEditorTry').onclick = () => proceed(true);
      panel.querySelector('#sweepDismiss').onclick = async e => {
        const button = e.currentTarget;
        if (button.disabled) return;
        const controls = panel.querySelectorAll('footer button, input, select');
        controls.forEach(control => control.disabled = true);
        const session = currentUser;
        sweepDismissals.add(id);
        button.textContent = 'Dismissing…';
        try {
          await postJSON('/api/sweep/suggestions/dismiss', {suggestionID:id});
        } catch (error) {
          if (button.isConnected) {
            feedback.textContent = requestErrorText(error, 'Could not dismiss this suggestion.');
            controls.forEach(control => control.disabled = false);
            button.textContent = 'Dismiss suggestion for 30 days';
          }
          return;
        } finally {
          if (session === currentUser) sweepDismissals.delete(id);
        }
        if (session !== currentUser || !sweepData) return;
        sweepDrafts.delete(id);
        if (button.isConnected) detailInspector.close();
        sweepData.suggestions = sweepData.suggestions.filter(item => item.id !== id);
        if (currentView === 'sweep') renderSweepView();
        try { await loadSweep(); } catch { /* readWithNotice owns Retry. */ }
      };
    }

    async function dismissSweepSuggestion(id) {
      await postJSON('/api/sweep/suggestions/dismiss', { suggestionID: id });
      await loadSweep();
    }
