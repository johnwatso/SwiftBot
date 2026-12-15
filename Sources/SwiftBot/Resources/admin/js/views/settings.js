// Host, access, operator and Apple Intelligence settings.
    let aiBotsData = null;
    let operatorsData = null;

    async function loadOperators() {
      operatorsData = await SwiftBotAPI.getJSON('/api/operators', { fallbackError: 'Operators unavailable' });
      return operatorsData;
    }

    function operatorName(id) {
      if (!id) return '';
      const member = (operatorsData?.members || []).find(m => m.id === id);
      return member ? member.name : `Member ${id.slice(-4)}`;
    }

    const OPERATOR_ALERT_HELP = {
      discordDisconnected: 'SwiftBot has been reconnecting to Discord for over 5 minutes.',
      nodeOffline: 'Another Mac in SwiftMesh stops responding for 3 minutes (DMs that Mac’s operator).',
      recordingsUnreachable: 'A recordings folder or NAS can’t be reached for 2 minutes.',
      errorBurst: '8 or more errors in 10 minutes, with the latest few included.',
      roleChanges: 'A Mac takes over as Primary, hands back, or switches role.'
    };

    // Errors from host actions come back as JSON with a readable `message`.
    function hostErrorMessage(error, fallback) {
      return requestErrorBody(error)?.message || fallback;
    }

    // ---- Settings › Bot: run the bot and check its permissions ----
    let botActionPending = false;

    function botGroupHTML(group) {
      const status = dashboardStatus || {};
      const state = status.botStatus || 'stopped';
      const stopped = state === 'stopped';
      const summary = ({
        running: `Online · ${status.connectedServerCount} ${status.connectedServerCount === 1 ? 'server' : 'servers'}${status.uptimeText ? ` · up ${status.uptimeText}` : ''}`,
        connecting: 'Connecting…',
        reconnecting: 'Reconnecting…'
      })[state] || 'Stopped';
      const busy = botActionPending ? 'disabled' : '';
      return group('Bot', `
        <div class="ub-row">
          <div class="ub-row-text">
            <div class="ub-row-title">${escapeHTML(status.botUsername || 'SwiftBot')}</div>
            <div class="ub-row-desc">${escapeHTML(summary)}</div>
          </div>
          <div class="section-actions">
            ${stopped
              ? `<button id="botStart" class="primary-action" type="button" ${busy}><i class="lucide" data-lucide="play"></i> Start</button>`
              : `<button id="botRestart" class="secondary-action" type="button" ${busy}><i class="lucide" data-lucide="rotate-cw"></i> Restart</button>
                 <button id="botStop" class="secondary-action is-destructive" type="button" ${busy}><i class="lucide" data-lucide="square"></i> Stop</button>`}
          </div>
        </div>
        <button id="botPermissions" class="ub-row ub-row-link" type="button">
          <div class="ub-row-text">
            <div class="ub-row-title">Permissions</div>
            <div class="ub-row-desc">Check what SwiftBot is allowed to do in each server.</div>
          </div>
          <i class="lucide ub-row-chevron" data-lucide="chevron-right"></i>
        </button>`);
    }

    // Start and restart return before Discord finishes connecting, so follow
    // the status for a little while.
    async function followBotStatus() {
      for (let i = 0; i < 12; i++) {
        await new Promise(resolve => setTimeout(resolve, 1500));
        try { await loadStatus(); } catch { /* keep trying */ }
        if (currentView === 'settings') renderSettingsView();
        if (['running', 'stopped'].includes(dashboardStatus?.botStatus)) break;
      }
    }

    async function runBotAction(action) {
      if (action !== 'start') {
        const leader = dashboardStatus?.clusterMode === 'Leader';
        const message = action === 'stop'
          ? 'Stop the bot? It disconnects from Discord and leaves any voice channels. Commands, automations, and monitors stay paused until you start it again from here.'
          : 'Restart the bot? It disconnects from Discord and connects again, which takes a few seconds.';
        if (!(await confirmDialog({
          title: action === 'stop' ? 'Stop the bot?' : 'Restart the bot?',
          message: message.replace(/^(Stop|Restart) the bot\? /, '') + (leader ? ' SwiftMesh stops too, so a Fail Over node may take over.' : ''),
          confirmLabel: action === 'stop' ? 'Stop' : 'Restart',
          destructive: action === 'stop'
        }))) return;
      }
      botActionPending = true;
      if (currentView === 'settings') renderSettingsView();
      try {
        await postJSON(`/api/bot/${action}`, {});
        setMessage(({ start: 'Starting the bot…', stop: 'Bot stopped.', restart: 'Restarting the bot…' })[action], 'success');
      } catch (error) {
        setMessage(hostErrorMessage(error, 'Couldn’t do that. Check Activity for details.'), 'error');
      }
      botActionPending = false;
      await followBotStatus();
    }

    function bindBotGroup(panels) {
      panels.querySelector('#botStart')?.addEventListener('click', () => runBotAction('start'));
      panels.querySelector('#botStop')?.addEventListener('click', () => runBotAction('stop'));
      panels.querySelector('#botRestart')?.addEventListener('click', () => runBotAction('restart'));
      panels.querySelector('#botPermissions')?.addEventListener('click', openBotPermissions);
    }

    async function openBotPermissions() {
      showModal('Bot permissions', '<div id="permBody"><div class="placeholder">Checking with Discord…</div></div>', `
        <button class="secondary-action" type="button" data-action="hideModal">Done</button>
        <button id="permRecheck" class="primary-action" type="button"><i class="lucide" data-lucide="refresh-cw"></i> Check again</button>
      `, { wide: true });
      const body = document.getElementById('permBody');
      const recheck = document.getElementById('permRecheck');
      const run = async () => {
        recheck.disabled = true;
        body.innerHTML = '<div class="placeholder">Checking with Discord…</div>';
        let data;
        try {
          const response = await SwiftBotAPI.request('/api/bot/permissions');
          data = await response.json();
        } catch {
          data = { error: 'Couldn’t reach SwiftBot.', guilds: [] };
        }
        recheck.disabled = false;
        if (!document.body.contains(body)) return;
        body.innerHTML = botPermissionsHTML(data);
        refreshIcons();
        body.querySelectorAll('[data-force-rejoin]').forEach(button => button.addEventListener('click', () => {
          const guild = data.guilds.find(g => g.id === button.dataset.forceRejoin);
          if (guild) confirmForceRejoin(button.parentElement, guild, run);
        }));
      };
      recheck.addEventListener('click', run);
      run();
    }

    // Inline, because the permissions list is already a dialog. Mirrors the
    // native Kick & re-invite: leave the server, then open Discord to add
    // SwiftBot back with a fresh role.
    function confirmForceRejoin(actions, guild, recheck) {
      const original = actions.innerHTML;
      actions.innerHTML = `
        <p class="ub-help rejoin-copy">SwiftBot will leave ${escapeHTML(guild.name)} and lose its role there. Discord then opens so you can add it back with the right permissions.</p>
        <div class="rejoin-actions">
          <button class="secondary-action" type="button" data-rejoin-cancel>Cancel</button>
          <button class="primary-action is-destructive" type="button" data-rejoin-confirm>Kick &amp; re-invite</button>
        </div>`;
      actions.querySelector('[data-rejoin-cancel]').addEventListener('click', () => {
        actions.innerHTML = original;
        refreshIcons();
        actions.querySelector('[data-force-rejoin]')?.addEventListener('click', () => confirmForceRejoin(actions, guild, recheck));
      });
      actions.querySelector('[data-rejoin-confirm]').addEventListener('click', async (e) => {
        const button = e.currentTarget;
        button.disabled = true;
        // Open the tab during the click so pop-up blockers allow it, then
        // point it at Discord once SwiftBot has left.
        const tab = window.open('', '_blank');
        try {
          await postJSON('/api/bot/permissions/force-rejoin', { guildID: guild.id });
          if (tab) tab.location.href = guild.reinviteURL;
          else window.location.assign(guild.reinviteURL);
          setMessage(`SwiftBot left ${guild.name}. Add it back in Discord, then check again.`, 'success');
          recheck();
        } catch (error) {
          tab?.close();
          button.disabled = false;
          setMessage(requestErrorText(error, `Couldn’t remove SwiftBot from ${guild.name}.`), 'error');
        }
      });
    }

    function botPermissionsHTML(data) {
      if (data.error) return `<div class="ac-note"><i class="lucide" data-lucide="triangle-alert"></i> ${escapeHTML(data.error)}</div>`;
      if (!data.guilds?.length) return '<div class="placeholder">SwiftBot isn’t in any servers yet. Use Invite under General.</div>';
      const flagList = (title, flags) => flags.length ? `
        <div class="ub-help permission-heading"><strong>${title}</strong></div>
        ${flags.map(f => `<div class="ub-help permission-detail">${escapeHTML(f.name)} — ${escapeHTML(f.detail)}</div>`).join('')}` : '';
      return `
        <p class="ub-help is-leading">Checked as ${escapeHTML(data.botUsername || 'SwiftBot')} ${timeAgoHTML(data.checkedAt)}. Re-invite opens Discord to grant what’s missing; check again afterwards.</p>
        ${data.guilds.map(g => {
          const problems = g.missingEssential.length + g.missingRecommended.length;
          const tone = g.missingEssential.length ? 'critical' : (g.missingRecommended.length ? 'warning' : 'healthy');
          const state = g.hasAdministrator ? 'Administrator' : (g.missingEssential.length
            ? `${g.missingEssential.length} essential missing`
            : (g.missingRecommended.length ? `${g.missingRecommended.length} recommended missing` : 'All set'));
          const channels = g.visibleTextChannels == null ? '' : ` · can see ${g.visibleTextChannels} text ${g.visibleTextChannels === 1 ? 'channel' : 'channels'}`;
          return `
            <section class="ub-group">
              <div class="ub-group-head"><h2>${escapeHTML(g.name)}</h2></div>
              <div class="ub-group-card glass permission-card">
                ${ubStatusCell(escapeHTML(state), `${g.isOwner ? 'Owner' : 'Member'}${channels}`, tone)}
                ${flagList('Essential', g.missingEssential)}
                ${flagList('Recommended', g.missingRecommended)}
                ${flagList('Optional', g.missingOptional)}
                ${g.hasAdministrator ? '' : `<div class="section-actions">
                  ${problems && g.reinviteURL ? `<a class="primary-action" href="${escapeHTML(g.reinviteURL)}" target="_blank" rel="noopener noreferrer"><i class="lucide" data-lucide="external-link"></i> Re-invite</a>` : ''}
                  ${problems && g.reinviteURL ? `<button class="secondary-action is-destructive" type="button" data-force-rejoin="${escapeHTML(g.id)}" title="Discord can keep the old role’s permissions on a plain re-invite. This removes SwiftBot first."><i class="lucide" data-lucide="refresh-ccw"></i> Kick &amp; re-invite</button>` : ''}
                  ${g.adminReinviteURL ? `<a class="secondary-action" href="${escapeHTML(g.adminReinviteURL)}" target="_blank" rel="noopener noreferrer" title="Lets SwiftBot read every channel without adding its role to private ones"><i class="lucide" data-lucide="crown"></i> Re-invite as Admin</a>` : ''}
                </div>`}
              </div>
            </section>`;
        }).join('')}`;
    }

    // ---- Settings › Software updates ----
    let updatesData = null;

    async function loadUpdates() {
      const response = await SwiftBotAPI.request('/api/updates');
      updatesData = response.ok ? await response.json() : { unavailable: true };
    }

    function updatesGroupHTML(group, switchRow) {
      if (!updatesData) return group('Software updates', '<div class="ub-row"><div class="ub-row-text"><div class="ub-row-desc">Loading…</div></div></div>');
      const u = updatesData;
      if (u.unavailable || !u.configured) {
        return group('Software updates', '<div class="ub-row"><div class="ub-row-text"><div class="ub-row-desc">Updates aren’t available from the Web UI on this Mac yet. Open SwiftBot on the Mac once.</div></div></div>');
      }
      let title, desc, action;
      if (u.readyToInstall) {
        title = `Version ${u.availableVersion || ''} is ready to install`;
        desc = 'SwiftBot restarts to install it. The bot is offline for about a minute.';
        action = '<button id="updInstall" class="primary-action" type="button"><i class="lucide" data-lucide="download"></i> Install and restart</button>';
      } else if (u.availableVersion) {
        title = `Version ${u.availableVersion} is available`;
        desc = u.unattended ? 'Downloading in the background. Install appears here when it’s ready.' : 'Turn on unattended updates to install it from here, or install it on the Mac.';
        action = '';
      } else {
        title = u.isChecking ? 'Checking for updates…' : 'SwiftBot is up to date';
        desc = u.lastCheckedAt ? `Checked ${relativeTime(u.lastCheckedAt)}` : 'Not checked since SwiftBot started.';
        action = `<button id="updCheck" class="secondary-action" type="button" ${u.isChecking ? 'disabled' : ''}><i class="lucide" data-lucide="refresh-cw"></i> Check now</button>`;
      }
      const notes = u.releaseNotesURL && u.availableVersion ? ` <a href="${escapeHTML(u.releaseNotesURL)}" target="_blank" rel="noopener noreferrer">What’s new</a>` : '';
      return group('Software updates', `
        <div class="ub-row">
          <div class="ub-row-text">
            <div class="ub-row-title">${escapeHTML(title)}</div>
            <div class="ub-row-desc">${escapeHTML(desc)}${notes}${u.lastError ? `<br>Last problem: ${escapeHTML(u.lastError)}` : ''}</div>
          </div>
          ${action}
        </div>
        ${switchRow('updAuto', 'Check automatically', 'Look for new versions in the background.', u.automaticChecks)}
        ${switchRow('updUnattended', 'Unattended updates', 'Download new versions in the background so they can be installed from here.', u.unattended, u.automaticChecks ? '' : 'disabled')}
        <div class="ub-row">
          <div class="ub-row-text"><div class="ub-row-title">Installed</div></div>
          <span class="ub-row-value">${escapeHTML(`${u.version}${u.build ? ` (${u.build})` : ''}${u.channel === 'beta' ? ' · Beta' : ''}`)}</span>
        </div>`);
    }

    // A check runs in the background on the Mac; follow it until it's done.
    async function followUpdateCheck() {
      for (let i = 0; i < 20; i++) {
        await new Promise(resolve => setTimeout(resolve, 1500));
        await loadUpdates().catch(() => {});
        if (currentView === 'settings') renderSettingsView();
        if (!updatesData?.isChecking) break;
      }
    }

    // After an install SwiftBot relaunches; reload once it answers again.
    async function waitForRelaunch() {
      await new Promise(resolve => setTimeout(resolve, 8000));
      for (let i = 0; i < 60; i++) {
        try {
          const response = await SwiftBotAPI.request('/api/server/info', { cache: 'no-store' });
          if (response.ok) { window.location.reload(); return; }
        } catch { /* still restarting */ }
        await new Promise(resolve => setTimeout(resolve, 3000));
      }
      setMessage('SwiftBot hasn’t come back yet. Check the Mac.', 'error');
    }

    function bindUpdatesGroup(panels) {
      if (!updatesData) {
        loadUpdates().then(() => { if (currentView === 'settings') renderSettingsView(); }).catch(() => {});
        return;
      }
      const post = async (path, body, fallback) => {
        try {
          await postJSON(path, body);
          return true;
        } catch (error) {
          setMessage(hostErrorMessage(error, fallback), 'error');
          return false;
        }
      };
      panels.querySelector('#updCheck')?.addEventListener('click', async () => {
        if (await post('/api/updates/check', {}, 'Couldn’t check for updates.')) {
          updatesData.isChecking = true;
          renderSettingsView();
          followUpdateCheck();
        }
      });
      panels.querySelector('#updInstall')?.addEventListener('click', async () => {
        if (!(await confirmDialog({
          title: `Install version ${updatesData.availableVersion || ''} now?`,
          message: 'SwiftBot quits, updates and reopens. The bot is offline for about a minute, and this page reloads when it’s back.',
          confirmLabel: 'Install'
        }))) return;
        if (await post('/api/updates/install', {}, 'Couldn’t start the install.')) {
          setMessage('Installing the update. This page reloads when SwiftBot is back.', 'success');
          waitForRelaunch();
        }
      });
      const toggle = (id, key) => panels.querySelector(id)?.addEventListener('change', async (e) => {
        await post('/api/updates/settings', { [key]: e.target.checked }, 'Couldn’t change that setting.');
        await loadUpdates().catch(() => {});
        renderSettingsView();
      });
      toggle('#updAuto', 'automaticChecks');
      toggle('#updUnattended', 'unattended');
    }

    function operatorGroupHTML(group, switchRow) {
      if (!operatorsData) return group('Operator', '<div class="ub-row"><div class="ub-row-text"><div class="ub-row-desc">Loading…</div></div></div>');
      const d = operatorsData;
      const mine = d.nodes.find(n => n.isThisNode);
      const others = d.nodes.filter(n => !n.isThisNode);
      const options = (selected) => `<option value="">Nobody</option>` + d.members
        .slice().sort((a, b) => a.name.localeCompare(b.name))
        .map(m => `<option value="${escapeHTML(m.id)}" ${m.id === selected ? 'selected' : ''}>${escapeHTML(m.name)}</option>`).join('');
      return group('Operator', `
        <div class="ub-row">
          <div class="ub-row-text">
            <div class="ub-row-title">Who runs ${escapeHTML(d.thisNode)}</div>
            <div class="ub-row-desc">They get a Discord DM when something needs a look on this Mac.</div>
          </div>
          <select id="opThisNode" class="field-select prefs-control" aria-label="Operator for ${escapeHTML(d.thisNode)}">${options(mine?.operatorID || '')}</select>
        </div>
        ${d.alerts.map(a => switchRow(`opAlert-${a.id}`, escapeHTML(a.title), OPERATOR_ALERT_HELP[a.id] || '', a.enabled)).join('')}
        ${others.length ? `
        <button class="ub-row ub-row-link" type="button" data-settings-link="swiftmesh">
          <div class="ub-row-text"><div class="ub-row-title">Other Macs</div><div class="ub-row-desc">${others.map(n => `${escapeHTML(n.name)}: ${n.operatorID ? escapeHTML(operatorName(n.operatorID)) : 'no operator'}`).join(' · ')}</div></div>
          <span class="ub-row-value">Set in SwiftMesh</span>
          <i class="lucide ub-row-chevron" data-lucide="chevron-right"></i>
        </button>` : ''}
        <div class="ub-row">
          <div class="ub-row-text"><div class="ub-row-title">Send a test alert</div><div class="ub-row-desc" id="opTestHint">Check the DM arrives before you need it.</div></div>
          <button id="opTest" class="secondary-action" type="button" ${mine?.operatorID ? '' : 'disabled'}><i class="lucide" data-lucide="send"></i> Send</button>
        </div>`);
    }

    function bindOperatorGroup(panels) {
      if (!operatorsData) {
        loadOperators().then(() => { if (currentView === 'settings') renderSettingsView(); }).catch(() => {});
        return;
      }
      const save = async (body) => {
        try { await postJSON('/api/operators', body); } catch { setMessage('Couldn’t save that operator setting.', 'error'); }
        await loadOperators().catch(() => {});
        if (currentView === 'settings') renderSettingsView();
      };
      panels.querySelector('#opThisNode')?.addEventListener('change', e => save({ node: operatorsData.thisNode, userID: e.target.value }));
      operatorsData.alerts.forEach(a => panels.querySelector(`#opAlert-${a.id}`)?.addEventListener('change', e => save({ alert: a.id, enabled: e.target.checked })));
      panels.querySelector('#opTest')?.addEventListener('click', async (e) => {
        const button = e.currentTarget;
        const hint = panels.querySelector('#opTestHint');
        button.disabled = true;
        try {
          await postJSON('/api/operators/test', {});
          hint.textContent = `Sent to ${operatorName(operatorsData.nodes.find(n => n.isThisNode)?.operatorID)}. Check Discord.`;
        } catch (error) {
          const code = requestErrorBody(error)?.error || '';
          hint.textContent = ({
            no_operator: 'Choose an operator first.',
            not_primary: 'Only the Primary sends alerts. Send the test from the Primary’s Web UI.',
            dm_failed: 'Discord didn’t accept the DM. They may have DMs from server members turned off.'
          })[code] || 'The test alert didn’t go out.';
        }
        button.disabled = false;
      });
    }

    async function loadAIBots() {
      const data = await SwiftBotAPI.getJSON('/api/aibots', { fallbackError: 'AI Bots unavailable' });
      aiBotsData = data;
      return data;
    }

    // Settings: one column of grouped rows. Features that have their own page
    // appear as link rows with live status instead of duplicated controls.
    // Who can sign in to the WebUI. Loaded with the Settings page.
    let accessData = null;
    function saveConfigSwitch(input, patch) {
      return saveSwitch(input, () => postJSON('/api/config', patch), () => {
        // Refresh only the surfaces that consume these settings.
        const reads = [refreshSettingsData('settings', loadConfig)];
        if ('commandsEnabled' in patch) reads.push(loadCommandsCatalog());
        Promise.allSettled([loadOverview(), loadStatus()]);
        return Promise.all(reads);
      });
    }

    function refreshSettingsData(name, read) {
      return readWithNotice('settingsPanels', name, read, {
        hasData: () => true,
        rerender: () => { if (currentView === 'settings' && !isUserEditingModalOrInput()) renderSettingsView(); }
      });
    }

    async function loadAccess() {
      accessData = await SwiftBotAPI.getJSON('/api/access', { fallbackError: 'Access settings unavailable' });
      return accessData;
    }

    function accessMemberLabel(id) {
      return discordMemberLabel(accessData?.members || [], id);
    }

    function accessGroupHTML(group) {
      if (!accessData) return group('Who can sign in', '<div class="ub-row"><div class="ub-row-text"><div class="ub-row-desc">Loading…</div></div></div>');
      const ids = accessData.allowedUserIDs || [];
      const listed = accessData.restrictToListedUsers;
      const names = ids.slice(0, 6).map(id => `<span class="access-chip">${escapeHTML(accessMemberLabel(id))}${id === currentUser?.id ? ' <em>you</em>' : ''}</span>`).join('');
      return group('Who can sign in', `
        <div class="ub-row">
          <div class="ub-row-text">
            <div class="ub-row-title">${listed ? 'Only people you choose' : 'Server owners and managers'}</div>
            <div class="ub-row-desc">${listed
              ? `${ids.length} ${ids.length === 1 ? 'person' : 'people'} can sign in with Discord. Nobody else can, including server managers.`
              : 'Anyone who owns a connected server, or has Administrator or Manage Server in one, can sign in with Discord.'}</div>
            ${listed && ids.length ? `<div class="access-chips">${names}${ids.length > 6 ? `<span class="access-chip">+${ids.length - 6} more</span>` : ''}</div>` : ''}
          </div>
        </div>
        <div class="ub-row">
          <div class="ub-row-text">
            <div class="ub-row-title">Server members</div>
            <div class="ub-row-desc">Anyone in a connected server can sign in with Discord to see their own Replay. They can’t see or change anything else.</div>
          </div>
          <label class="switch"><input id="setMemberAccess" aria-label="Member access" type="checkbox" ${accessData.memberAccessEnabled ? 'checked' : ''}><span class="switch-track"><span class="switch-knob"></span></span></label>
        </div>
        ${accessData.localFallbackEnabled ? `
        <div class="ub-row">
          <div class="ub-row-text">
            <div class="ub-row-title">Password sign-in</div>
            <div class="ub-row-desc">On. It always works, whatever the list says, and is set up in the Mac app.</div>
          </div>
        </div>` : ''}`,
        '<button id="setEditAccess" class="secondary-action" type="button"><i class="lucide" data-lucide="users"></i> Edit</button>');
    }

    function openAccessEditor() {
      if (!accessData) return;
      const me = currentUser?.id || '';
      const meIsLocal = me.startsWith('local:');
      const draft = { listed: !!accessData.restrictToListedUsers, ids: [...(accessData.allowedUserIDs || [])] };
      const original = new Set(draft.ids);

      showModal('Who can sign in', '<div id="accessEditorBody"></div>', `
        <span id="accessHint" class="modal-hint"></span>
        <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
        <button id="accessSave" class="primary-action" type="button">Save</button>
      `, { wide: true });

      const issue = () => {
        if (!draft.listed) return '';
        if (!draft.ids.length) return 'Add at least one person, or nobody could sign in with Discord.';
        if (!meIsLocal && !draft.ids.includes(me)) return 'You need to stay on the list, or you’d sign yourself out.';
        return '';
      };

      const render = () => {
        const members = accessData.members || [];
        const addable = members.filter(m => !draft.ids.includes(m.id));
        const option = (value, title, desc) => `
          <label class="access-mode${draft.listed === value ? ' is-selected' : ''}">
            <input type="radio" name="accessMode" value="${value ? 'listed' : 'managers'}" ${draft.listed === value ? 'checked' : ''}>
            <span><span class="access-mode-title">${title}</span><span class="access-mode-desc">${desc}</span></span>
          </label>`;
        document.getElementById('accessEditorBody').innerHTML = `
          <div class="automation-editor-section">
            <h3><i class="lucide" data-lucide="shield-check"></i> Discord sign-in</h3>
            <div class="access-modes">
              ${option(false, 'Server owners and managers', 'Anyone who owns a connected server, or has Administrator or Manage Server in one.')}
              ${option(true, 'Only people you choose', 'Only the people listed below. Server managers can’t sign in unless they’re listed.')}
            </div>
          </div>
          ${draft.listed ? `
          <div class="automation-editor-section">
            <h3><i class="lucide" data-lucide="users"></i> People · ${draft.ids.length}</h3>
            ${draft.ids.length ? `<div class="ub-list access-list">${draft.ids.map(id => {
              const isMe = id === me;
              return `
                <div class="ub-item">
                  <span class="gt-avatar" aria-hidden="true">${escapeHTML((accessMemberLabel(id) || '?').charAt(0).toUpperCase())}</span>
                  <span class="ub-item-text"><span class="ub-item-title">${escapeHTML(accessMemberLabel(id))}${isMe ? ' <span class="badge">You</span>' : ''}</span></span>
                  ${isMe && !meIsLocal
                    ? '<span class="access-self-note">Can’t remove yourself</span>'
                    : `<button class="icon-btn we-remove" type="button" data-access-remove="${escapeHTML(id)}" aria-label="Remove"><i class="lucide" data-lucide="x"></i></button>`}
                </div>`;
            }).join('')}</div>` : '<div class="placeholder">Nobody yet.</div>'}
            <div class="access-add">
              <select id="accessAddSelect" class="field-select" ${addable.length ? '' : 'disabled'}>
                <option value="">${addable.length ? 'Choose a member…' : 'Everyone SwiftBot can see is listed'}</option>
                ${addable.map(m => `<option value="${escapeHTML(m.id)}">${escapeHTML(discordMemberLabel(members, m.id))}</option>`).join('')}
              </select>
              <button id="accessAdd" class="secondary-action" type="button" disabled><i class="lucide" data-lucide="plus"></i> Add</button>
            </div>
            ${[...original].some(id => !draft.ids.includes(id)) ? '<div class="ub-help">People you remove are signed out straight away.</div>' : ''}
          </div>` : ''}
          ${accessData.localFallbackEnabled ? '<p class="ub-help"><i class="lucide" data-lucide="key-round"></i> Password sign-in is also on. It isn’t affected by this list, so it’s your way back in if something goes wrong.</p>' : ''}
        `;
        const message = issue();
        document.getElementById('accessHint').textContent = message;
        document.getElementById('accessSave').disabled = !!message;

        document.querySelectorAll('input[name="accessMode"]').forEach(radio => radio.addEventListener('change', () => {
          draft.listed = radio.value === 'listed';
          // Switching to a list starts with you on it, so it can't lock you out.
          if (draft.listed && !meIsLocal && me && !draft.ids.includes(me)) draft.ids.unshift(me);
          render();
        }));
        document.querySelectorAll('[data-access-remove]').forEach(btn => btn.addEventListener('click', () => {
          draft.ids = draft.ids.filter(id => id !== btn.dataset.accessRemove);
          render();
        }));
        const select = document.getElementById('accessAddSelect');
        const add = document.getElementById('accessAdd');
        select?.addEventListener('change', () => { add.disabled = !select.value; });
        add?.addEventListener('click', () => {
          if (!select.value) return;
          draft.ids.push(select.value);
          render();
        });
        refreshIcons();
      };
      render();

      const errors = {
        empty_list: 'Add at least one person, or nobody could sign in with Discord.',
        self_lockout: 'You need to stay on the list, or you’d sign yourself out.',
        invalid_id: 'One of the entries isn’t a Discord user ID.',
        update_failed: 'This node is managed by the SwiftMesh primary, so access is changed there.'
      };
      document.getElementById('accessSave').addEventListener('click', event => {
        if (issue()) return;
        const patch = { restrictToListedUsers: draft.listed, allowedUserIDs: [...draft.ids] };
        const removed = draft.listed ? [...original].filter(id => !draft.ids.includes(id)).length : 0;
        commitEditor(event.currentTarget, async () => {
          try {
            await postJSON('/api/access/update', patch);
          } catch (error) {
            const message = errors[requestErrorBody(error)?.error];
            if (message) throw new Error(message);
            throw error;
          }
        }, () => {
          setMessage(removed ? `Saved. ${removed} ${removed === 1 ? 'person was' : 'people were'} signed out.` : 'Sign-in access saved.', 'success');
          return refreshSettingsData('sign-in access', loadAccess);
        });
      });
    }

    function renderSettingsView() {
      if (!dashboardConfig || !dashboardStatus) return;
      const panels = document.getElementById('settingsPanels');
      if (!panels) return;
      const cfg = dashboardConfig;

      const linkRow = (view, icon, title, value) => `
        <button class="ub-row ub-row-link" type="button" data-settings-link="${view}">
          <span class="ub-row-icon" style="${homeGradientStyle(view)}"><i class="lucide" data-lucide="${icon}"></i></span>
          <div class="ub-row-text"><div class="ub-row-title">${title}</div></div>
          <span class="ub-row-value">${escapeHTML(value)}</span>
          <i class="lucide ub-row-chevron" data-lucide="chevron-right"></i>
        </button>`;
      const group = (title, rows, action = '') => `
        <section class="ub-group">
          <div class="ub-group-head"><h2>${title}</h2>${action}</div>
          <div class="ub-group-card glass">${rows}</div>
        </section>`;

      const mesh = cfg.swiftMesh;
      const meshMode = mesh.mode ? mesh.mode.charAt(0).toUpperCase() + mesh.mode.slice(1) : '';
      const meshSummary = [meshMode, mesh.nodeName].filter(Boolean).join(' · ');
      const tzMembers = cfg.userTimezones?.members || [];
      const timezones = Object.entries(cfg.userTimezones?.mappings || {})
        .sort(([a], [b]) => discordMemberLabel(tzMembers, a).localeCompare(discordMemberLabel(tzMembers, b)));
      const webURL = dashboardStatus.webUIBaseURL || cfg.general.webUIBaseURL || '';
      const general = cfg.general || {};
      const inviteURL = general.inviteURL || '';
      const infoRow = (title, value) => value ? `
        <div class="ub-row">
          <div class="ub-row-text"><div class="ub-row-title">${title}</div></div>
          <span class="ub-row-value">${escapeHTML(value)}</span>
        </div>` : '';

      panels.innerHTML = `
        <div class="ub-settings">
          ${botGroupHTML(group)}
          ${group('General', `
            ${switchRow('setAutoStart', 'Start automatically', 'Connect to Discord when SwiftBot launches.', cfg.general.autoStart)}
            ${switchRow('setCmdEnabled', 'Commands', 'Turn off to remove every command from Discord’s / menu.', cfg.commands.enabled && cfg.commands.slashEnabled)}
            ${switchRow('setAllowDMs', 'Accept direct messages', 'When off, SwiftBot answers any DM by pointing people to /help in a server.', cfg.appleIntelligence?.allowDMs)}
            <button id="setEditTimezones" class="ub-row ub-row-link" type="button">
              <div class="ub-row-text">
                <div class="ub-row-title">User timezones</div>
                <div class="ub-row-desc">How /timestamp reads the times each person types.</div>
              </div>
              <span class="ub-row-value">${timezones.length ? `${timezones.length} ${timezones.length === 1 ? 'person' : 'people'}` : 'Server time for everyone'}</span>
              <i class="lucide ub-row-chevron" data-lucide="chevron-right"></i>
            </button>
            <div class="ub-row">
              <div class="ub-row-text">
                <div class="ub-row-title">Web UI address</div>
                <div class="ub-row-desc ub-mono">${escapeHTML(webURL || 'Not set')}</div>
              </div>
              ${webURL ? '<button id="setCopyWebURL" class="secondary-action" type="button"><i class="lucide" data-lucide="copy"></i> Copy</button>' : ''}
            </div>
            <div class="ub-row">
              <div class="ub-row-text">
                <div class="ub-row-title">Add SwiftBot to a server</div>
                <div class="ub-row-desc">${inviteURL ? 'Opens Discord’s install page with the permissions SwiftBot needs.' : 'Available once SwiftBot has connected to Discord.'}</div>
              </div>
              ${inviteURL ? `<div class="section-actions">
                <button id="setCopyInvite" class="secondary-action" type="button"><i class="lucide" data-lucide="copy"></i> Copy</button>
                <a class="primary-action" href="${escapeHTML(inviteURL)}" target="_blank" rel="noopener noreferrer"><i class="lucide" data-lucide="external-link"></i> Invite</a>
              </div>` : ''}
            </div>
          `)}
          ${aiSettingsGroupHTML(group, switchRow, cfg)}
          ${group('Features', `
            ${linkRow('swiftmesh', 'network', 'SwiftMesh · High Availability', (meshSummary || 'Standalone').replace(/\bLeader\b/g, 'Primary').replace(/\bFail Over\b/g, 'Standby'))}
            ${linkRow('wikibridge', 'scan-search', 'Lookup', cfg.wikiBridge.enabled ? `On · ${cfg.wikiBridge.enabledSources} of ${cfg.wikiBridge.totalSources} sources` : 'Off')}
            ${linkRow('patchy', 'wrench', 'Patchy', cfg.patchy.monitoringEnabled ? `On · ${cfg.patchy.enabledTargets} of ${cfg.patchy.totalTargets} targets` : 'Off')}
          `)}
          ${group('Integrations', `
            ${switchRow('setSwiftMinerEnabled', 'SwiftMiner', cfg.swiftMiner.paired ? 'Paired with this Mac.' : 'Pair SwiftMiner in the macOS app first.', cfg.swiftMiner.enabled, cfg.swiftMiner.paired ? '' : 'disabled')}
          `)}
          ${accessGroupHTML(group)}
          ${operatorGroupHTML(group, switchRow)}
          ${updatesGroupHTML(group, switchRow)}
          ${group('Maintenance', `
            <div class="ub-row">
              <div class="ub-row-text">
                <div class="ub-row-title">Cached server data</div>
                <div class="ub-row-desc">Forget saved channels, roles, members and invites, for example after moving SwiftBot to another server. They come back from Discord the next time the bot connects.</div>
              </div>
              <button id="setClearCache" class="secondary-action is-destructive" type="button"><i class="lucide" data-lucide="trash-2"></i> Clear…</button>
            </div>
          `)}
          ${group('About this server', `
            ${infoRow('Version', general.appVersion ? `${general.appVersion}${general.appBuild ? ` (${general.appBuild})` : ''}` : '')}
            ${infoRow('Running on', [general.hostName, general.osVersion ? `macOS ${general.osVersion.replace(/^Version\s*/, '')}` : ''].filter(Boolean).join(' · '))}
            ${infoRow('Mac', general.macModel || '')}
            ${infoRow('Operator', operatorsData ? (operatorName(operatorsData.nodes.find(n => n.isThisNode)?.operatorID) || 'Nobody yet') : '')}
            ${infoRow('Uptime', dashboardStatus.uptimeText || '')}
            ${infoRow('Connected to', `${dashboardStatus.connectedServerCount} ${dashboardStatus.connectedServerCount === 1 ? 'server' : 'servers'}${dashboardStatus.botUsername ? ` as ${dashboardStatus.botUsername}` : ''}`)}
          `)}
          <p class="ub-help settings-host-note"><i class="lucide" data-lucide="laptop"></i> The bot token, Web UI sign-in and recording folders are managed in the SwiftBot app on ${escapeHTML(general.hostName || 'the Mac running SwiftBot')}.</p>
        </div>
      `;

      panels.querySelector('#setAutoStart')?.addEventListener('change', e => saveConfigSwitch(e.currentTarget, { autoStart: e.target.checked }));
      panels.querySelector('#setCmdEnabled')?.addEventListener('change', e => saveConfigSwitch(e.currentTarget, { commandsEnabled: e.target.checked, slashCommandsEnabled: e.target.checked }));
      panels.querySelector('#setSwiftMinerEnabled')?.addEventListener('change', e => saveConfigSwitch(e.currentTarget, { swiftMinerEnabled: e.target.checked }));
      panels.querySelectorAll('[data-settings-link]').forEach(row => row.addEventListener('click', () => selectView(row.dataset.settingsLink)));
      const copyLink = async (button, url) => {
        try { await navigator.clipboard.writeText(url); button.textContent = 'Copied'; }
        catch { button.textContent = 'Copy failed'; }
        SwiftBotLifecycle.setViewTimeout('settings', () => {
          if (!button.isConnected) return;
          button.innerHTML = '<i class="lucide" data-lucide="copy"></i> Copy';
          refreshIcons();
        }, 1500);
      };
      panels.querySelector('#setCopyWebURL')?.addEventListener('click', e => copyLink(e.currentTarget, webURL));
      panels.querySelector('#setCopyInvite')?.addEventListener('click', e => copyLink(e.currentTarget, inviteURL));
      panels.querySelector('#setEditTimezones')?.addEventListener('click', () => openTimezoneEditor(timezones, tzMembers));
      panels.querySelector('#setClearCache')?.addEventListener('click', () => confirmDestructive('Clear cached server data?',
        'Saved channels, roles, members and invites are removed. Live data comes back from Discord the next time the bot connects.',
        'Clear Cache', async () => {
          await postJSON('/api/cache/clear');
          setMessage('Cached server data cleared.', 'success');
        }));
      panels.querySelector('#setEditAccess')?.addEventListener('click', openAccessEditor);
      panels.querySelector('#setMemberAccess')?.addEventListener('change', event => {
        const toggle = event.currentTarget;
        const enabled = toggle.checked;
        saveSwitch(toggle, () => postJSON('/api/access/members', { enabled }), () => {
          setMessage(enabled ? 'Server members can now sign in to see their Replay.' : 'Member sign-in is off. Members who were signed in have been signed out.', 'success');
          return refreshSettingsData('member access', loadAccess);
        });
      });
      bindAISettings(panels);
      bindOperatorGroup(panels);
      bindBotGroup(panels);
      bindUpdatesGroup(panels);
      if (!accessData) loadAccess().then(() => { if (currentView === 'settings') renderSettingsView(); }).catch(() => {});
      refreshIcons();
    }

    // Timezone mappings as rows (user ID → IANA zone) instead of a text box.
    // "Nickname (@username)" for a member ID; IDs the bot can't see any more
    // stay visible so a saved entry is never silently lost.
    function discordMemberLabel(members, id) {
      const m = members.find(x => x.id === id);
      if (!m) return id ? `Unknown member (${id})` : '';
      return m.username ? `${m.name} (@${m.username})` : m.name;
    }

    function openTimezoneEditor(entries, members = []) {
      const rows = entries.map(([userID, zone]) => ({ userID, zone }));
      const zones = typeof Intl.supportedValuesOf === 'function' ? Intl.supportedValuesOf('timeZone') : [];
      // Accept already-saved zones (older aliases like Asia/Calcutta) and UTC
      // even when this browser's list doesn't include them.
      const zoneSet = new Set([...zones, 'UTC', ...entries.map(([, zone]) => zone)]);

      const read = () => {
        document.querySelectorAll('.tz-row').forEach((node, i) => {
          rows[i].userID = node.querySelector('.tz-user').value.trim();
          rows[i].zone = node.querySelector('.tz-zone').value.trim();
        });
      };
      const issue = () => {
        const filled = rows.filter(r => r.userID || r.zone);
        if (filled.some(r => !r.userID)) return 'Choose a member for every row.';
        if (zoneSet.size && filled.some(r => !zoneSet.has(r.zone))) return 'Pick a timezone from the list, e.g. Pacific/Auckland.';
        if (filled.some(r => !r.zone)) return 'Every user needs a timezone.';
        if (new Set(filled.map(r => r.userID)).size !== filled.length) return 'A user is listed twice.';
        return '';
      };
      const validate = () => {
        read();
        const message = issue();
        editorValidity(document.getElementById('tzSave'), document.getElementById('tzHint'), message);
      };
      const render = () => {
        document.getElementById('tzBody').innerHTML = `
          <p class="ub-help">Used by <code>/timestamp</code> to read times a member types in their own timezone.</p>
          ${rows.length ? `<div class="wiki-grid tz-grid">
            <span class="wiki-grid-head">Member</span><span class="wiki-grid-head">Timezone</span><span class="wiki-grid-head"></span>
            ${rows.map((r, i) => `
              <div class="tz-row">
                <select class="field-select tz-user">
                  <option value="">Choose a member…</option>
                  ${r.userID && !members.some(m => m.id === r.userID) ? `<option value="${escapeHTML(r.userID)}" selected>${escapeHTML(discordMemberLabel(members, r.userID))}</option>` : ''}
                  ${members
                    .filter(m => m.id === r.userID || !rows.some((other, j) => j !== i && other.userID === m.id))
                    .map(m => `<option value="${escapeHTML(m.id)}" ${m.id === r.userID ? 'selected' : ''}>${escapeHTML(discordMemberLabel(members, m.id))}</option>`).join('')}
                </select>
                <input class="field-input tz-zone" value="${escapeHTML(r.zone)}" placeholder="Pacific/Auckland" list="tzZones" spellcheck="false">
                <button class="icon-btn we-remove" type="button" data-tz-remove="${i}" aria-label="Remove"><i class="lucide" data-lucide="x"></i></button>
              </div>`).join('')}
          </div>` : '<div class="ub-help">No timezones yet.</div>'}
          <datalist id="tzZones">${zones.map(z => `<option value="${z}"></option>`).join('')}</datalist>
          <div class="wiki-actions"><button id="tzAdd" class="secondary-action" type="button"><i class="lucide" data-lucide="plus"></i> Add user</button></div>
        `;
        document.getElementById('tzAdd').addEventListener('click', () => { read(); rows.push({ userID: '', zone: '' }); render(); });
        document.querySelectorAll('[data-tz-remove]').forEach(btn => btn.addEventListener('click', () => {
          read();
          rows.splice(Number(btn.dataset.tzRemove), 1);
          render();
        }));
        validate();
        refreshIcons();
      };

      showModal('User timezones', '<div id="tzBody"></div>', `
        <span id="tzHint" class="modal-hint"></span>
        <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
        <button id="tzSave" class="primary-action" type="button">Save</button>
      `, { wide: true });
      document.getElementById('tzBody').addEventListener('input', validate);
      // A member picked in one row drops out of the others' lists.
      document.getElementById('tzBody').addEventListener('change', (e) => { if (e.target.classList.contains('tz-user')) { read(); render(); } });
      render();

      document.getElementById('tzSave').addEventListener('click', e => {
        read();
        if (issue()) return;
        const userTimezones = Object.fromEntries(rows.filter(r => r.userID && r.zone).map(r => [r.userID, r.zone]));
        commitEditor(e.currentTarget, () => postJSON('/api/config', { userTimezones }), () =>
          refreshSettingsData('timezones', loadConfig));
      });
    }

    // Apple Intelligence lives in Settings: a status row, the two reply
    // switches, and Personality / Memory rows that open dialogs. The features
    // that use it (Patchy summaries, Announcer, automation AI steps, Sweep
    // digests) keep their own switches on their own pages.
    function aiSettingsGroupHTML(group, switchRow, cfg) {
      const ai = cfg.appleIntelligence || {};
      const data = aiBotsData;
      const online = !!data?.online;
      const memory = data?.memory || { totalMessages: 0, conversations: [] };
      const conversations = memory.conversations || [];
      const linkRow = (id, title, desc, value) => `
        <button id="${id}" class="ub-row ub-row-link" type="button" ${data ? '' : 'disabled'}>
          <div class="ub-row-text"><div class="ub-row-title">${title}</div><div class="ub-row-desc">${desc}</div></div>
          <span class="ub-row-value">${escapeHTML(value)}</span>
          <i class="lucide ub-row-chevron" data-lucide="chevron-right"></i>
        </button>`;
      return group('Apple Intelligence', `
        <div class="ub-row">
          <span class="ub-row-icon" style="${homeGradientStyle('aibots')}"><i class="lucide" data-lucide="sparkles"></i></span>
          <div class="ub-row-text">
            <div class="ub-row-title">${data ? (online ? 'Online' : 'Offline') : 'Checking…'}</div>
            <div class="ub-row-desc">${data ? (online ? escapeHTML(data.modelName || 'System model ready') : 'Not available on this Mac. Replies and summaries are skipped until Apple Intelligence is turned on in System Settings.') : ''}</div>
          </div>
          ${data ? `<span class="op-status-badge" data-op-status="${online ? 'healthy' : 'disabled'}">${online ? 'Ready' : 'Off'}</span>` : ''}
        </div>
        ${switchRow('setAIMentions', 'Reply when mentioned', 'Answer when someone @mentions SwiftBot in a server channel.', ai.useAIInGuildChannels)}
        ${switchRow('setAIDMs', 'Reply to DMs', ai.allowDMs ? 'Chat with people who message SwiftBot directly.' : 'SwiftBot isn’t accepting DMs. Turn on Accept direct messages above first.', ai.localAIDMReplyEnabled, ai.allowDMs || ai.localAIDMReplyEnabled ? '' : 'disabled')}
        ${switchRow('setAIActivity', 'Answer questions about members', 'Lets SwiftBot answer things like “when is Sam usually on?” or “what does Max play?” from voice and Rewind’s in-voice game history.', data ? data.activityAnswersEnabled : true, data ? '' : 'disabled')}
        ${linkRow('setAIPersonality', 'Personality', 'How SwiftBot talks when it replies.', (data?.personalities || []).find(p => p.isSelected)?.title || 'Custom')}
        ${linkRow('setAIMemory', 'Memory', 'Recent messages kept so replies follow the conversation.', memory.totalMessages ? `${memory.totalMessages.toLocaleString()} messages · ${conversations.length} ${conversations.length === 1 ? 'conversation' : 'conversations'}` : 'Empty')}
      `);
    }

    function bindAISettings(panels) {
      panels.querySelector('#setAllowDMs')?.addEventListener('change', e => saveConfigSwitch(e.currentTarget, { allowDMs: e.target.checked }));
      panels.querySelector('#setAIMentions')?.addEventListener('change', e => saveConfigSwitch(e.currentTarget, { useAIInGuildChannels: e.target.checked }));
      panels.querySelector('#setAIDMs')?.addEventListener('change', e => saveConfigSwitch(e.currentTarget, { localAIDMReplyEnabled: e.target.checked }));
      panels.querySelector('#setAIActivity')?.addEventListener('change', e => saveConfigSwitch(e.currentTarget, { aiActivityAnswersEnabled: e.target.checked }));
      panels.querySelector('#setAIPersonality')?.addEventListener('click', openPersonalityEditor);
      panels.querySelector('#setAIMemory')?.addEventListener('click', openAIMemory);
      if (!aiBotsData) loadAIBots().then(() => { if (currentView === 'settings') renderSettingsView(); }).catch(() => {});
    }

    function openPersonalityEditor() {
      const data = aiBotsData;
      if (!data) return;
      const saved = (data.systemPrompt || '').trim();
      const presets = data.personalities || [];
      let prompt = data.systemPrompt || '';
      const matching = () => presets.find(p => p.prompt.trim() === prompt.trim());
      // Custom brings back your own instructions (saved or typed this time).
      let lastCustom = matching() ? '' : prompt;
      const someone = (dashboardConfig?.userTimezones?.members || []).find(m => m.name)?.name?.split(' ')[0] || 'Sam';
      const suggestions = [`When is ${someone} usually on?`, 'When is the server busiest?', 'How much have I been in voice?'];

      showModal('Personality', `
        <div class="automation-editor-section">
          ${presets.length ? `<div class="ai-presets" role="group" aria-label="Start from">
            ${presets.map(p => `
              <button class="ai-preset" type="button" data-preset="${escapeHTML(p.id)}" style="--tint:${getTintHex(p.tint)};" aria-pressed="false">
                <span class="ai-preset-icon"><i class="lucide" data-lucide="${escapeHTML(p.icon)}"></i></span>
                <span class="ai-preset-text"><span class="ai-preset-title">${escapeHTML(p.title)}</span><span class="ai-preset-sub">${escapeHTML(p.summary)}</span></span>
              </button>`).join('')}
            <button class="ai-preset" type="button" data-preset="custom" style="--tint:${getTintHex('purple')};" aria-pressed="false">
              <span class="ai-preset-icon"><i class="lucide" data-lucide="pencil"></i></span>
              <span class="ai-preset-text"><span class="ai-preset-title">Custom</span><span class="ai-preset-sub">Your own words</span></span>
            </button>
          </div>` : ''}
          <h3><i class="lucide" data-lucide="align-left"></i> Instructions <span id="aiPromptKind" class="ai-prompt-kind"></span></h3>
          <textarea id="aiPromptInput" class="field-input" rows="6" maxlength="4000" spellcheck="true" placeholder="Describe how SwiftBot should talk. For example: You're the friendly bot for our THE FINALS squad. Keep it short, hype people up after wins, and never use more than one emoji.">${escapeHTML(prompt)}</textarea>
          <div class="ub-help">Pick a starting point, then change anything: tone, length, what to avoid. Edited instructions count as Custom.</div>
        </div>
        <div class="automation-editor-section">
          <h3><i class="lucide" data-lucide="message-circle"></i> Test conversation</h3>
          ${data.online ? `
            <form id="aiTryForm" class="ai-try">
              <input id="aiTryInput" class="field-input" type="text" maxlength="1000" placeholder="Send a message as a member…" autocomplete="off">
              <button id="aiTrySend" class="secondary-action" type="submit"><i class="lucide" data-lucide="send"></i> Send</button>
            </form>
            <div class="ai-try-suggestions">${suggestions.map(q => `<button class="ai-try-chip" type="button" data-try="${escapeHTML(q)}">${escapeHTML(q)}</button>`).join('')}</div>
            <div class="ai-try-toolbar"><div class="ub-help">A private, temporary conversation.</div><button id="aiTryClear" class="ai-try-clear" type="button" disabled>Clear</button></div>
            <div id="aiTryOutput" class="ai-try-output hidden"></div>
            <div class="ub-help">Uses the instructions above, even before you save${data.activityAnswersEnabled ? ', plus the same activity facts a real reply gets' : ''}. Nothing is posted to Discord or remembered.</div>
          ` : '<div class="placeholder">Apple Intelligence is offline on this Mac, so replies can’t be tried here.</div>'}
        </div>
      `, `
        <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
        <button id="aiPromptSave" class="primary-action" type="button">Save</button>
      `, { wide: true });

      const input = document.getElementById('aiPromptInput');
      const update = () => {
        const trimmed = prompt.trim();
        const match = matching();
        document.getElementById('aiPromptKind').textContent = `· ${match ? match.title : 'Custom'}`;
        document.querySelectorAll('[data-preset]').forEach(btn => {
          const on = btn.dataset.preset === (match ? match.id : 'custom');
          btn.classList.toggle('is-selected', on);
          btn.setAttribute('aria-pressed', on ? 'true' : 'false');
        });
        document.getElementById('aiPromptSave').disabled = !trimmed || trimmed === saved;
      };
      input.addEventListener('input', () => {
        prompt = input.value;
        if (!matching()) lastCustom = prompt;
        update();
      });
      document.querySelectorAll('[data-preset]').forEach(btn => btn.addEventListener('click', () => {
        if (btn.dataset.preset === 'custom') {
          prompt = lastCustom;
          input.value = prompt;
          update();
          input.focus();
          return;
        }
        const preset = presets.find(p => p.id === btn.dataset.preset);
        if (!preset) return;
        prompt = preset.prompt;
        input.value = prompt;
        update();
      }));
      document.querySelectorAll('[data-try]').forEach(chip => chip.addEventListener('click', () => {
        document.getElementById('aiTryInput').value = chip.dataset.try;
        document.getElementById('aiTryForm').requestSubmit();
      }));
      update();
      refreshIcons();

      const dialogue = [];
      const renderDialogue = (thinking = false) => {
        const output = document.getElementById('aiTryOutput');
        const clear = document.getElementById('aiTryClear');
        if (!output || !clear) return;
        clear.disabled = dialogue.length === 0;
        output.classList.toggle('hidden', dialogue.length === 0 && !thinking);
        output.innerHTML = dialogue.map(turn => `
          <div class="ai-try-bubble ${turn.role === 'user' ? 'is-you' : 'is-bot'}">${escapeHTML(turn.content)}</div>${turn.activityContext ? `
          <details class="ai-try-context"><summary>Verified activity context</summary><pre>${escapeHTML(turn.activityContext)}</pre></details>` : ''}`).join('')
          + (thinking ? '<div class="ai-try-bubble is-bot is-thinking">Thinking…</div>' : '');
        output.scrollTop = output.scrollHeight;
      };

      document.getElementById('aiTryForm')?.addEventListener('submit', async (e) => {
        e.preventDefault();
        const tryInput = document.getElementById('aiTryInput');
        const send = document.getElementById('aiTrySend');
        const output = document.getElementById('aiTryOutput');
        const message = tryInput.value.trim();
        if (!message) return;
        send.disabled = true;
        const history = dialogue
          .filter(turn => turn.role === 'user' || turn.role === 'assistant')
          .slice(-8)
          .map(({ role, content }) => ({ role, content }));
        dialogue.push({ role: 'user', content: message });
        tryInput.value = '';
        renderDialogue(true);
        try {
          const result = await postJSON('/api/aibots/try', { message, prompt, history });
          dialogue.push({ role: 'assistant', content: result.reply, activityContext: result.activityContext });
        } catch {
          dialogue.push({ role: 'error', content: 'No reply came back. Try a shorter message.' });
        } finally {
          send.disabled = false;
          renderDialogue();
        }
      });
      document.getElementById('aiTryClear')?.addEventListener('click', () => {
        dialogue.length = 0;
        renderDialogue();
        document.getElementById('aiTryInput')?.focus();
      });

      document.getElementById('aiPromptSave').addEventListener('click', event => {
        const patch = { localAISystemPrompt: prompt.trim() };
        commitEditor(event.currentTarget, () => postJSON('/api/config', patch),
          () => refreshSettingsData('personality', loadAIBots));
      });
      SwiftBotLifecycle.setViewTimeout('settings', () => { if (input.isConnected) input.focus(); }, 50);
    }

    function openAIMemory() {
      showModal('Memory', '<div id="aiMemoryBody"></div>', `
        <button id="aiMemoryClearAll" class="secondary-action is-destructive" type="button"><i class="lucide" data-lucide="trash-2"></i> Clear All</button>
        <button class="primary-action" type="button" data-action="hideModal">Done</button>
      `);
      let clearing = false;
      const clear = async (body, title) => {
        if (clearing || !await confirmDialog({
          title, message: 'Remembered messages will be permanently cleared. Discord messages stay in place.',
          confirmLabel: 'Clear memory', destructive: true
        })) return;
        clearing = true;
        try {
          await postJSON('/api/aibots/memory/clear', body);
          await loadAIBots();
        } catch {
          setMessage('Couldn’t clear memory.', 'error');
        }
        clearing = false;
        if (document.getElementById('aiMemoryBody')) render();
        if (currentView === 'settings') renderSettingsView();
      };
      const render = () => {
        const memory = aiBotsData?.memory || { totalMessages: 0, conversations: [] };
        const conversations = memory.conversations || [];
        document.getElementById('aiMemoryBody').innerHTML = conversations.length ? `
          <p class="ub-help">SwiftBot keeps the latest messages from each conversation it has replied in, so its next reply follows on. Clearing one makes SwiftBot start that conversation fresh.</p>
          <div class="ub-list">
            ${conversations.map(item => {
              const key = `${item.scopeType}:${item.scopeID}`;
              const isDM = /dm|direct/i.test(item.scopeType);
              return `
                <div class="ub-item">
                  <span class="ub-item-icon" style="--brand:${getTintHex(isDM ? 'teal' : 'indigo')};"><i class="lucide" data-lucide="${isDM ? 'mail' : 'hash'}"></i></span>
                  <span class="ub-item-text">
                    <span class="ub-item-title">${escapeHTML(item.title)}</span>
                    <span class="ub-item-sub">${item.messageCount.toLocaleString()} ${item.messageCount === 1 ? 'message' : 'messages'}</span>
                  </span>
                  <button class="mini-btn is-destructive" type="button" data-memory-clear="${escapeHTML(key)}" aria-label="Clear memory for ${escapeHTML(item.title)}">Clear</button>
                </div>`;
            }).join('')}
          </div>` : '<div class="placeholder">Nothing remembered yet. Conversations appear here after SwiftBot replies in them.</div>';
        const all = document.getElementById('aiMemoryClearAll');
        all.disabled = !conversations.length;
        document.querySelectorAll('[data-memory-clear]').forEach(btn => btn.addEventListener('click', () => {
          const key = btn.dataset.memoryClear;
          const item = conversations.find(c => `${c.scopeType}:${c.scopeID}` === key);
          if (item) clear({ scopeID: item.scopeID, scopeType: item.scopeType }, `Clear memory for ${item.title}?`);
        }));
        refreshIcons();
      };
      document.getElementById('aiMemoryClearAll').addEventListener('click', () => {
        clear({}, 'Clear memory for all conversations?');
      });
      render();
    }
