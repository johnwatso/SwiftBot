    let gameTrackerData = null;

    async function loadGameTracker() {
      return readWithNotice('gametrackerPlayers', 'Game Tracker', async () => {
        gameTrackerData = await SwiftBotAPI.getJSON('/api/gametracker', { channel: 'gametracker' });
        return gameTrackerData;
      }, { hasData: () => !!gameTrackerData, rerender: () => { if (currentView === 'gametracker') renderGameTrackerView(); } });
    }

    // Linked players go by their Discord name; unlinked ones by their game name.
    function gameTrackerPlayerName(player) {
      return (player.discordUserID && player.discordName) || player.displayName || '';
    }

    const GAME_TRACKER_HISTORY_ICONS = {
      check: 'search',
      announcement: 'megaphone',
      seasonReset: 'rotate-ccw',
      sessionStarted: 'play',
      sessionEnded: 'square',
      error: 'alert-triangle'
    };

    const GAME_TRACKER_HISTORY_TONES = {
      check: 'healthy', announcement: 'info', seasonReset: 'info',
      sessionStarted: 'healthy', sessionEnded: 'neutral', error: 'critical'
    };

    function gameTrackerHourLabel(hour) {
      const date = new Date();
      date.setHours(hour, 0, 0, 0);
      return date.toLocaleTimeString(undefined, { hour: 'numeric', minute: '2-digit' });
    }

    // Over plain http a pasted key crosses the network readable; the server
    // refuses it too, this just says so before anyone pastes.
    const gtSecureContext = () => location.protocol === 'https:' || ['localhost', '127.0.0.1', '[::1]'].includes(location.hostname);

    // One row per provider. Keys are write-only: the page only ever learns
    // whether one is set, its last four characters and when it changed.
    function gtConnectionRows(p, readOnly) {
      const secure = gtSecureContext();
      const label = p.credentialLabel || 'API Key';
      if (!gtNeedsKey(p) && !p.hasCredential) {
        return `<div class="ub-row"><div class="ub-row-text"><div class="ub-row-title">${escapeHTML(p.displayName)}</div><div class="ub-row-desc">Discord presence · No key required</div></div></div>`;
      }
      const state = p.isConfigured ? 'healthy' : p.hasCredential ? 'warning' : 'neutral';
      const desc = p.hasCredential
        ? `${p.isConfigured ? 'Connected' : 'Needs setup'} · ${escapeHTML(label)}${p.credentialHint ? ` ending in <code>…${escapeHTML(p.credentialHint)}</code>` : ' set'}${p.credentialUpdatedAt ? ` · changed ${escapeHTML(relativeTime(p.credentialUpdatedAt))}` : ''}${p.issue ? ` · ${escapeHTML(p.issue)}` : ''}`
        : p.isConfigured ? 'Connected via team key' : `Not connected. Add your ${escapeHTML(label)} to read player stats.`;
      const shared = p.supportedGames.length > 1 ? ' Keys are shared across games using this provider.' : '';
      return `
        <div class="ub-row" data-provider="${escapeHTML(p.id)}">
          <div class="ub-row-text">
            <div class="ub-row-title gt-conn-title"><span class="ops-dot" data-state="${state}"></span>${escapeHTML(p.displayName)}</div>
            <div class="ub-row-desc">${desc}${shared}</div>
          </div>
          <div class="gt-conn-actions">
            ${p.hasCredential && !readOnly ? `<button class="secondary-action" type="button" data-conn-remove ${secure ? '' : 'disabled'}>Remove</button>` : ''}
            ${readOnly ? '' : `<button class="${p.hasCredential ? 'secondary-action' : 'primary-action'}" type="button" data-conn-set ${secure ? '' : 'disabled'}>${p.hasCredential ? 'Replace' : 'Connect'}</button>`}
          </div>
        </div>
        ${p.supportsTeamCredential ? `
        <div class="ub-row" data-provider="${escapeHTML(p.id)}" data-team="true">
          <div class="ub-row-text">
            <div class="ub-row-title gt-conn-title"><span class="ops-dot" data-state="${p.hasTeamCredential ? 'healthy' : 'neutral'}"></span>${escapeHTML(p.displayName)} Team Key</div>
            <div class="ub-row-desc">${p.hasTeamCredential
              ? `Team Key${p.teamCredentialHint ? ` ending in <code>…${escapeHTML(p.teamCredentialHint)}</code>` : ' set'}${p.teamCredentialUpdatedAt ? ` · changed ${escapeHTML(relativeTime(p.teamCredentialUpdatedAt))}` : ''}`
              : 'Optional. Reads full stats and sessions for teammates who agreed to share them.'}</div>
          </div>
          <div class="gt-conn-actions">
            ${p.hasTeamCredential && !readOnly ? `<button class="secondary-action" type="button" data-conn-remove ${secure ? '' : 'disabled'}>Remove</button>` : ''}
            ${readOnly ? '' : `<button class="secondary-action" type="button" data-conn-set ${secure ? '' : 'disabled'}>${p.hasTeamCredential ? 'Replace' : 'Add'}</button>`}
          </div>
        </div>` : ''}`;
    }

    function bindGameTrackerConnections(host, providers) {
      host.querySelectorAll('[data-provider]').forEach(row => {
        const base = providers.find(p => p.id === row.dataset.provider);
        // The team row edits the same provider's second key, so present it
        // to the shared editors as its own "provider" with team fields.
        const provider = row.dataset.team === 'true'
          ? { ...base, team: true, displayName: `${base.displayName} Team`, credentialLabel: 'Team Key', hasCredential: !!base.hasTeamCredential }
          : base;
        row.querySelector('[data-conn-set]')?.addEventListener('click', () => openProviderKeyEditor(provider));
        row.querySelector('[data-conn-remove]')?.addEventListener('click', () => confirmRemoveProviderKey(provider));
      });
    }

    // The server answers errors as JSON with a readable `message`.
    function gtCredentialError(error) {
      return requestErrorBody(error) || { message: 'Something went wrong. Nothing was changed.' };
    }

    async function postProviderCredential(body, hintEl) {
      try {
        await postJSON('/api/gametracker/credential', body);
        if (hintEl.closest('#modalOverlay.active')) hintEl.textContent = 'Saved. Refreshing…';
        await loadGameTracker().catch(() => {}); // The read notice offers a GET-only retry.
        if (hintEl.closest('#modalOverlay.active')) hideModal();
        return true;
      } catch (error) {
        const info = gtCredentialError(error);
        hintEl.innerHTML = escapeHTML(info.message || 'Something went wrong. Nothing was changed.')
          + (info.error === 'reauth_required' ? ' <button class="cmd-row-link" type="button" data-gt-signout>Sign out</button>' : '');
        hintEl.querySelector('[data-gt-signout]')?.addEventListener('click', () => logout());
        return false;
      }
    }

    function openProviderKeyEditor(p, resume = null) {
      setMessage('');
      const label = p.credentialLabel || 'API Key';
      showModal(`${p.hasCredential ? 'Replace' : 'Connect'} ${p.displayName}`, `
        <p class="ub-help">Paste the ${escapeHTML(label)} from ${escapeHTML(p.displayName)}. SwiftBot tries it with ${escapeHTML(p.displayName)} first and only saves it if it works${p.hasCredential ? ', replacing the current one' : ''}.</p>
        <div class="gt-key-field">
          <input id="gtKeyInput" class="field-input" type="password" autocomplete="off" autocapitalize="off" spellcheck="false" placeholder="${escapeHTML(label)}" aria-label="${escapeHTML(label)}">
          <button id="gtKeyReveal" class="secondary-action" type="button" title="Show"><i class="lucide" data-lucide="eye"></i></button>
        </div>
        <p class="ub-help"><i class="lucide" data-lucide="lock"></i> Kept in the Keychain on the Mac running SwiftBot, and copied to a SwiftMesh failover node so tracking survives a handover. This page can’t show it again once saved.</p>
      `, `
        <span id="gtKeyHint" class="modal-hint"></span>
        <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
        <button id="gtKeySave" class="primary-action" type="button">Check &amp; save</button>
      `);
      refreshIcons();
      if (resume) modalDismissHandler = () => {
        if (currentView === 'gametracker') resume();
      };
      const input = document.getElementById('gtKeyInput');
      const save = document.getElementById('gtKeySave');
      const hint = document.getElementById('gtKeyHint');
      input.focus();
      document.getElementById('gtKeyReveal').addEventListener('click', () => { input.type = input.type === 'password' ? 'text' : 'password'; });
      const submit = async () => {
        if (save.disabled) return;
        const token = input.value.trim();
        if (!token) { hint.textContent = `Paste a ${label} first.`; return; }
        save.disabled = true;
        hint.textContent = `Checking with ${p.displayName}…`;
        if (await postProviderCredential({ provider: p.id, token, ...(p.team ? { team: true } : {}) }, hint)) {
          if (!resume) setMessage(`${p.displayName} connected.`, 'success');
        } else {
          save.disabled = false;
        }
      };
      save.addEventListener('click', submit);
      input.addEventListener('keydown', e => { if (e.key === 'Enter') { e.preventDefault(); submit(); } });
    }

    function confirmRemoveProviderKey(p) {
      showModal(`Remove the ${p.displayName} key?`, `
        <p class="ub-help">${p.team
          ? 'Team members go back to rank only, read from the club roster with the personal key. Play-session stats for them stop. Tracked players and their history stay.'
          : p.hasTeamCredential ? 'The team key will still work for players who share their stats. Club features need a personal key.'
          : `Game Tracker stops checking ${escapeHTML(p.displayName)} stats until you reconnect. Tracked players and their history stay.`}</p>
      `, `
        <span id="gtKeyHint" class="modal-hint"></span>
        <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
        <button id="gtKeyRemove" class="primary-action is-destructive" type="button">Remove</button>
      `);
      document.getElementById('gtKeyRemove').addEventListener('click', async (e) => {
        const button = e.currentTarget;
        button.disabled = true;
        if (await postProviderCredential({ provider: p.id, remove: true, ...(p.team ? { team: true } : {}) }, document.getElementById('gtKeyHint'))) {
          setMessage(`${p.displayName} key removed.`, 'success');
        } else {
          button.disabled = false;
        }
      });
    }

    // The persistent read notice owns recovery after acceptance. A second
    // floating error would cover the next dialog's actions on a phone.
    function refreshGameTrackerAfterWrite() {
      return loadGameTracker().catch(() => false);
    }

    async function postGameTrackerUpdate(update) {
      await postJSON('/api/gametracker/update', update);
      await refreshGameTrackerAfterWrite();
    }

    function gtProviders(gameID) {
      return (gameTrackerData.catalog?.providers || []).filter(p => p.supportedGames.includes(gameID));
    }

    function gtRanked(provider) {
      return provider?.capabilities?.includes('rankedScore') ?? provider?.metrics?.some(m => m.id === 'rankedScore') ?? false;
    }

    function gtNeedsKey(provider) {
      return gtRanked(provider) || !!provider?.capabilities?.includes('latestSession');
    }

    function gtStyleKey(game, provider) {
      return `${game.id}/${provider.id}`;
    }

    function renderGameTrackerView() {
      if (!gameTrackerData) return;
      const metrics = document.getElementById('gametrackerMetrics');
      const notice = document.getElementById('gametrackerNotice');
      const playersList = document.getElementById('gametrackerPlayers');
      const modes = document.getElementById('gtModes');
      const historyList = document.getElementById('gametrackerHistory');
      const checkButton = document.getElementById('gametrackerCheckNow');
      const addButton = document.getElementById('gametrackerAddPlayer');
      if (!metrics || !notice || !playersList || !modes || !historyList || !checkButton || !addButton) return;

      const data = gameTrackerData;
      const readOnly = !!data.isFailoverManagedNode;

      const hasRanks = data.catalog?.providers?.some(gtRanked);
      const cannotCheck = () => readOnly || !!gameTrackerData?.checkInProgress || !gameTrackerData?.isPollingRuntime;
      checkButton.classList.toggle('hidden', !hasRanks);
      checkButton.disabled = cannotCheck();
      checkButton.onclick = async () => {
        checkButton.disabled = true;
        try {
          await postJSON('/api/gametracker/check', {});
          await refreshGameTrackerAfterWrite();
        } catch (e) {
          console.error(e);
          setMessage('Game Tracker check failed.', 'error');
        } finally {
          checkButton.disabled = cannotCheck();
        }
      };
      const games = data.catalog?.games || [];
      const players = data.players || [];
      const filter = document.getElementById('gtGameFilter');
      const search = document.getElementById('gtSearch');
      const selected = filter.value;
      const choices = new Map(games.map(g => [g.id, g.displayName]));
      for (const player of players) {
        if (!choices.has(player.game)) choices.set(player.game, player.gameDisplayName || player.game);
      }
      filter.innerHTML = '<option value="">All games</option>' + [...choices].map(([id, name]) =>
        `<option value="${escapeHTML(id)}">${escapeHTML(name)}</option>`).join('');
      if (choices.size > 1 && choices.has(selected)) filter.value = selected;
      filter.classList.toggle('hidden', choices.size < 2);
      const mode = modes.querySelector('.active').dataset.gtMode;
      addButton.disabled = readOnly || !games.some(game => gtProviders(game.id).length);
      addButton.onclick = () => openGameTrackerPlayerEditor(null, mode === 'players' ? filter.value : null);
      const renderRoster = () => {
        renderGameTrackerPlayers(playersList, data, readOnly, filter.value, search.value.trim().toLocaleLowerCase());
        refreshIcons();
      };
      search.oninput = filter.onchange = renderRoster;
      modes.onclick = event => {
        const button = event.target.closest('[data-gt-mode]');
        if (!button || button.classList.contains('active')) return;
        for (const choice of modes.children) {
          choice.classList.toggle('active', choice === button);
          choice.setAttribute('aria-pressed', String(choice === button));
        }
        renderGameTrackerView();
      };
      for (const button of modes.children) button.disabled = false;
      bindChoiceKeys(modes);
      document.getElementById('gtFilters').classList.toggle('hidden', mode !== 'players');
      historyList.classList.toggle('hidden', mode !== 'players');

      const features = [hasRanks && data.dailyCheckEnabled ? 'Daily check' : null, data.sessionTrackingEnabled ? 'Play sessions' : null].filter(Boolean).join(' + ') || 'Nothing turned on';
      metrics.innerHTML = [
        ubStatusCell(`${players.length} profile${players.length === 1 ? '' : 's'} · ${choices.size} game${choices.size === 1 ? '' : 's'}`, escapeHTML(features), data.enabled ? toneToState(data.statusTone) : 'neutral'),
        hasRanks ? ubStatusCell(data.nextCheckAt ? `Next check ${new Date(data.nextCheckAt).toLocaleTimeString(undefined, { hour: 'numeric', minute: '2-digit' })}` : 'No check scheduled',
          data.isPollingRuntime ? 'Runs on this node' : 'Runs on the primary node') : '',
        hasRanks ? ubStatusCell(data.lastCheckAt ? `Last check ${relativeTime(data.lastCheckAt)}` : 'Never checked', escapeHTML(data.statusText || 'Unknown'))
          : ubStatusCell(`${players.filter(p => p.isEnabled && p.discordUserID).length} linked`, 'Enabled profiles with a Discord member')
      ].join('');

      const notes = [];
      if (readOnly) notes.push({ icon: 'lock', tone: 'var(--status-info)', title: 'Managed by the SwiftMesh leader', body: 'Game Tracker settings sync from the primary node, so they are read-only here.' });
      if (data.configurationIssue) notes.push({ icon: 'triangle-alert', tone: 'var(--status-degraded)', title: 'Game Tracker needs attention', body: data.configurationIssue });
      if (data.sessionTrackingEnabled) {
        const links = new Set();
        for (const player of players) {
          if (!player.isEnabled || !player.discordUserID) continue;
          const key = player.game + '/' + player.discordUserID;
          if (links.has(key)) {
            notes.push({ icon: 'triangle-alert', tone: 'var(--status-degraded)', title: 'Duplicate session link',
              body: `Sessions for ${gameTrackerPlayerName(player)} in ${player.gameDisplayName || player.game} are skipped. Keep one enabled profile linked to this member for this game.` });
            break;
          }
          links.add(key);
        }
      }
      notice.classList.toggle('hidden', !notes.length);
      notice.innerHTML = notes.map(n => `
        <div class="ub-notice glass" style="--notice:${n.tone};">
          <i class="lucide" data-lucide="${n.icon}"></i>
          <span><strong>${escapeHTML(n.title)}</strong><br>${escapeHTML(n.body)}</span>
        </div>`).join('');

      const pendingDeliveries = data.pendingRankDeliveries || [];
      if (pendingDeliveries.length) {
        notice.classList.remove('hidden');
        notice.insertAdjacentHTML('beforeend', `<div class="ub-notice glass"><span><strong>Ranked delivery needs review</strong><br>Check Discord before retrying an unconfirmed post.
          ${pendingDeliveries.map(p => `<button class="secondary-action" type="button" data-rank-review="${escapeHTML(p.nonce)}" ${readOnly ? 'disabled' : ''}>Review ${escapeHTML(p.players.join(', '))}</button>`).join('')}
        </span></div>`);
        notice.querySelectorAll('[data-rank-review]').forEach(button => button.addEventListener('click', () => {
          const pending = pendingDeliveries.find(p => p.nonce === button.dataset.rankReview);
          let payload = {};
          try { payload = JSON.parse(pending.payload); } catch {}
          showModal('Review ranked delivery', `<p>Compare this prepared post with Discord in channel ${escapeHTML(pending.channelID)}. An unknown result is held to avoid duplicate posts.</p>
            ${discordMessageHTML(payload, data.members)}`, `
            <button class="secondary-action" type="button" data-resolution="discard">Discard</button>
            <button class="secondary-action" type="button" data-resolution="delivered">Already delivered</button>
            <button class="primary-action" type="button" data-resolution="missing">Confirmed missing: retry</button>`);
          document.querySelectorAll('#modalFooter [data-resolution]').forEach(b => b.addEventListener('click', async () => {
            const resolution = b.dataset.resolution;
            const question = resolution === 'missing' ? 'Retry this post? It may duplicate a post if Discord already received it.'
              : resolution === 'discard' ? 'Discard this prepared post? The next check will re-evaluate these players with current settings.'
              : 'Confirm this post is already in Discord? Its players will not be posted again for this change.';
            const label = { discard: 'Discard', delivered: 'Mark delivered', missing: 'Retry post' }[resolution];
            if (!await confirmDialog({
              title: label + '?', message: question, confirmLabel: label, destructive: true
            }) || !b.isConnected) return;
            await commitEditor(b, () => postJSON('/api/gametracker/update', {
              action: 'resolveRankDelivery', deliveryNonce: pending.nonce, deliveryResolution: resolution
            }), () => {
              gameTrackerData.pendingRankDeliveries = gameTrackerData.pendingRankDeliveries.filter(item => item.nonce !== pending.nonce);
              if (currentView === 'gametracker') renderGameTrackerView();
              return refreshGameTrackerAfterWrite();
            });
          }));
        }));
      }

      if (mode === 'games') {
        renderGameTrackerGames(playersList, data, readOnly);
      } else if (mode === 'defaults') {
        playersList.innerHTML = '<div id="gametrackerAutomation"></div><div id="gametrackerStyle"></div>';
        renderGameTrackerAutomation(playersList.firstElementChild, data, readOnly);
        renderGameTrackerStyle(data, readOnly);
      } else {
        renderRoster();
      }

      // Recent activity
      const history = (data.history || []).slice(0, 10);
      historyList.innerHTML = `
        <section class="ub-group">
          <div class="ub-group-head"><h2>Recent activity</h2></div>
          ${history.length ? `<div class="ub-list glass">${history.map(entry => `
            <div class="ub-item gt-history">
              <span class="ub-item-icon" style="--brand:var(--status-${({ healthy: 'healthy', info: 'info', critical: 'failed' })[GAME_TRACKER_HISTORY_TONES[entry.kind]] || 'neutral'});"><i class="lucide" data-lucide="${GAME_TRACKER_HISTORY_ICONS[entry.kind] || 'circle'}"></i></span>
              <span class="ub-item-text">
                <span class="ub-item-title">${escapeHTML(entry.title)}</span>
                <span class="ub-item-sub">${escapeHTML(entry.detail)}</span>
              </span>
              <span class="ub-item-time-only">${timeAgoHTML(entry.timestamp)}</span>
            </div>`).join('')}</div>`
          : '<div class="placeholder">Checks and Discord announcements will appear here.</div>'}
        </section>`;

      refreshIcons();
    }

    function renderGameTrackerPlayers(playersList, data, readOnly, selectedGame, query) {
      const players = (data.players || []).filter(p => (!selectedGame || p.game === selectedGame) &&
        [p.discordName, p.displayName, p.playerID, p.destinationChannelName, p.gameDisplayName]
          .some(value => String(value || '').toLocaleLowerCase().includes(query)));
      if (!players.length) {
        const filtered = query || selectedGame;
        playersList.innerHTML = `
          <div class="ub-empty glass">
            <div class="ub-empty-title">${filtered ? 'No matching players' : 'No players tracked yet'}</div>
            <div class="ub-empty-sub">${filtered ? 'Try another name or game.' : 'Choose a game in Games or add a player to start tracking.'}</div>
          </div>`;
      } else {
        // One section per game, in catalog order; games the catalog no longer
        // lists still get a section so their players stay editable.
        const catalogGames = data.catalog?.games || [];
        const gameIDs = [...new Set([...catalogGames.map(g => g.id), ...players.map(p => p.game)])]
          .filter(id => players.some(p => p.game === id));
        const playerRow = (player) => {
          const game = catalogGames.find(g => g.id === player.game);
          const provider = game && gtProviders(player.game).find(p => p.id === player.provider);
          const score = !provider ? 'Unavailable' : !gtRanked(provider) ? 'Sessions only' : player.rankUnavailable
            || (player.score === null || player.score === undefined
              ? (provider.isConfigured ? 'Awaiting first check' : 'Not connected')
              : `${player.score.toLocaleString()} ${game?.scoreUnit || ''}`.trim());
          const rank = gtRanked(provider) ? [player.rankName, player.season].filter(Boolean).join(' · ') : '';
          const name = gameTrackerPlayerName(player);
          const initial = escapeHTML((name || '?').trim().charAt(0).toUpperCase());
          return `
            <div class="ub-item${player.isEnabled ? '' : ' is-off'}" data-player-id="${escapeHTML(player.id)}">
              <button class="ub-item-main" type="button" data-player-edit>
                <span class="gt-avatar" aria-hidden="true">${player.avatarURL
                  ? `<img src="${escapeHTML(player.avatarURL)}" alt="" loading="lazy" data-fallback="next-sibling"><span class="gt-avatar-initial">${initial}</span>`
                  : initial}</span>
                <span class="ub-item-text">
                  <span class="ub-item-title">${escapeHTML(name)}</span>
                  <span class="ub-item-sub"><span class="gt-profile-id">${escapeHTML(player.playerID)} · </span>#${escapeHTML(player.destinationChannelName)}</span>
                </span>
                <span class="gt-score">
                  <strong>${escapeHTML(score)}</strong>
                  ${rank ? `<span>${escapeHTML(rank)}</span>` : ''}
                </span>
                <i class="lucide ub-item-chevron" data-lucide="chevron-right"></i>
              </button>
              <label class="switch" title="${player.isEnabled ? 'On' : 'Off'}">
                <input class="gt-player-enabled" type="checkbox" ${player.isEnabled ? 'checked' : ''} ${readOnly ? 'disabled' : ''} aria-label="Track ${escapeHTML(name)} in ${escapeHTML(game?.displayName || player.gameDisplayName || player.game)}">
                <span class="switch-track"><span class="switch-knob"></span></span>
              </label>
            </div>`;
        };
        playersList.innerHTML = gameIDs.map(gameID => {
          const game = catalogGames.find(g => g.id === gameID);
          const gamePlayers = players
            .filter(p => p.game === gameID)
            .sort((x, y) => (y.isEnabled - x.isEnabled) || ((y.score ?? -1) - (x.score ?? -1)) || gameTrackerPlayerName(x).localeCompare(gameTrackerPlayerName(y)));
          const name = game?.displayName || gamePlayers[0]?.gameDisplayName || gameID;
          const on = gamePlayers.filter(p => p.isEnabled).length;
          return `
            <section class="ub-group gt-game" data-game="${escapeHTML(gameID)}">
              <div class="ub-group-head">
                <h2>${escapeHTML(name)} · ${on === gamePlayers.length ? `${gamePlayers.length} ${gamePlayers.length === 1 ? 'player' : 'players'}` : `${on} of ${gamePlayers.length} on`}</h2>
                ${readOnly || !game || !gtProviders(gameID).length ? '' : `<button class="mini-btn" type="button" data-add-game="${escapeHTML(gameID)}" title="Add a ${escapeHTML(name)} player"><i class="lucide" data-lucide="plus"></i> Add</button>`}
              </div>
              <div class="ub-list glass">${gamePlayers.map(playerRow).join('')}</div>
            </section>`;
        }).join('');
        playersList.querySelectorAll('[data-add-game]').forEach(btn =>
          btn.addEventListener('click', () => openGameTrackerPlayerEditor(null, btn.dataset.addGame)));
        playersList.querySelectorAll('[data-player-id]').forEach(row => {
          const id = row.dataset.playerId;
          row.querySelector('[data-player-edit]')?.addEventListener('click', () => openGameTrackerPlayerEditor(id));
          row.querySelector('.gt-player-enabled')?.addEventListener('change', e => {
            const input = e.currentTarget;
            saveSwitch(input, () => postJSON('/api/gametracker/update', {
              action: 'setPlayerEnabled', playerID: id, enabled: input.checked
            }), refreshGameTrackerAfterWrite);
          });
        });
      }
    }

    function renderGameTrackerGames(host, data, readOnly) {
      const games = data.catalog?.games || [];
      const open = new Set([...host.querySelectorAll('details[open]')].map(el => el.id));
      host.innerHTML = games.map(game => {
        const providers = gtProviders(game.id);
        const count = (data.players || []).filter(p => p.game === game.id).length;
        return `<section class="ub-group gt-setup" data-game="${escapeHTML(game.id)}">
          <div class="ub-group-head">
            <h2>${escapeHTML(game.displayName)} · ${count} ${count === 1 ? 'player' : 'players'}</h2>
            ${readOnly || !providers.length ? '' : `<button class="mini-btn" type="button" data-add-game="${escapeHTML(game.id)}" aria-label="Add player to ${escapeHTML(game.displayName)}"><i class="lucide" data-lucide="plus"></i> Add player</button>`}
          </div>
          <div class="ub-group-card glass">
            ${providers.map(p => {
              const custom = data.postStyles?.[gtStyleKey(game, p)];
              const unit = gtRanked(p) ? (game.scoreUnit || 'Ranked') : 'Sessions only';
              return `${gtConnectionRows(p, readOnly)}
                <div class="ub-row">
                  <div class="ub-row-text"><div class="ub-row-title">Discord posts${providers.length > 1 ? ' · ' + escapeHTML(p.displayName) : ''}</div>
                    <div class="ub-row-desc">${escapeHTML(unit)} · ${custom ? 'Custom' : 'Using defaults'} · ${escapeHTML(GT_LAYOUTS[(custom || data.announcementStyle)?.layout] || 'Card')}</div>
                  </div>
                  <button type="button" class="secondary-action" aria-label="${readOnly ? 'View' : 'Edit'} ${escapeHTML(game.displayName)} posts with ${escapeHTML(p.displayName)}" data-gt-posts="${escapeHTML(p.id)}">${readOnly ? 'View' : 'Edit'}</button>
                </div>
                ${p.clubGame === game.id ? '<div class="ub-row"><details id="gtClubTools"><summary>Club sync and weekly recap</summary><div data-club-settings></div></details></div>' : ''}
                ${p.badgeGame === game.id ? '<div data-badge-settings></div>' : ''}`;
            }).join('') || '<div class="ub-row">No provider available</div>'}
          </div>
        </section>`;
      }).join('') || '<div class="ub-empty glass">No games available.</div>';
      if (!readOnly && !gtSecureContext()) host.insertAdjacentHTML('afterbegin', '<p class="ub-help">Open the WebUI over HTTPS to change API keys.</p>');
      bindGameTrackerConnections(host, data.catalog?.providers || []);
      host.querySelectorAll('[data-game]').forEach(section => {
        const game = games.find(g => g.id === section.dataset.game);
        section.querySelector('[data-add-game]')?.addEventListener('click', () => openGameTrackerPlayerEditor(null, game.id));
        section.querySelectorAll('[data-gt-posts]').forEach(button => {
          const provider = gtProviders(game.id).find(p => p.id === button.dataset.gtPosts);
          button.onclick = () => openGameTrackerStyleEditor(game, provider);
        });
        const club = section.querySelector('[data-club-settings]');
        if (club) renderGameTrackerAutomation(club, data, readOnly, true);
        const badges = section.querySelector('[data-badge-settings]');
        if (badges) renderGameTrackerBadges(badges, data, readOnly);
      });
      for (const details of host.querySelectorAll('details')) details.open = open.has(details.id);
    }

    function renderGameTrackerAutomation(automation, data, readOnly, clubTools = false) {
      const hourOptions = Array.from({ length: 24 }, (_, h) => `<option value="${h}" ${h === data.checkHour ? 'selected' : ''}>${gameTrackerHourLabel(h)}</option>`).join('');
      const linked = data.linkedPlayerCount || 0;
      const off = readOnly ? 'disabled' : '';
      const club = data.clubSync || {};
      const recap = data.clubRecap || {};
      const ranked = data.catalog?.providers?.some(gtRanked);
      const defaults = `
        <section class="ub-group">
          <div class="ub-group-head"><h2>Schedule and sessions</h2></div>
          <div class="ub-group-card glass">
            ${ranked ? `<div class="ub-row">
              <div class="ub-row-text">
                <div class="ub-row-title">Daily ranked check</div>
                <div class="ub-row-desc">A missed check catches up when SwiftBot next starts. First results and new seasons set a silent baseline.</div>
              </div>
              <label class="switch"><input id="gtDaily" aria-label="Daily ranked check" type="checkbox" ${data.dailyCheckEnabled ? 'checked' : ''} ${off}><span class="switch-track"><span class="switch-knob"></span></span></label>
            </div>
            <div class="ub-row${data.dailyCheckEnabled ? '' : ' is-dimmed'}">
              <div class="ub-row-text">
                <div class="ub-row-title">Runs at</div>
                <div class="ub-row-desc">${escapeHTML(data.timeZoneIdentifier || '')}</div>
              </div>
              <select id="gtHour" class="field-select prefs-control" aria-label="Daily check time" ${data.dailyCheckEnabled && !readOnly ? '' : 'disabled'}>${hourOptions}</select>
            </div>` : ''}
            <div class="ub-row">
              <div class="ub-row-text">
                <div class="ub-row-title">Play session announcements</div>
                <div class="ub-row-desc">Detected from Discord rich presence. Sessions must last ${data.sessionMinimumMinutes ?? 5} min and end ${data.sessionGraceMinutes ?? 3} min after the game closes.
                  ${data.sessionTrackingEnabled && !linked ? '<br><span class="gt-warn">No players are linked to a Discord account yet.</span>' : (linked ? `<br>${linked} linked player${linked === 1 ? '' : 's'}.` : '')}</div>
              </div>
              <label class="switch"><input id="gtSessions" aria-label="Play session announcements" type="checkbox" ${data.sessionTrackingEnabled ? 'checked' : ''} ${off}><span class="switch-track"><span class="switch-knob"></span></span></label>
            </div>
          </div>
        </section>`;
      automation.innerHTML = !clubTools ? defaults : `
            <div class="ub-row">
              <div class="ub-row-text">
                <div class="ub-row-title">Sync club members</div>
                <div class="ub-row-desc">Adds members of the connected account’s club, before every check. Synced players who leave are paused; deleting one stops it coming back.
                  ${!club.hasCredential ? '<br><span class="gt-warn">Add a personal key for this game first.</span>' : ''}
                  ${club.enabled && !club.destinationChannelID ? '<br><span class="gt-warn">Choose a channel for new members.</span>' : ''}
                  ${club.lastSyncedAt ? `<br>${escapeHTML(club.clubName || 'Club')} · synced ${escapeHTML(relativeTime(club.lastSyncedAt))}${club.lastSyncNote ? ` · ${escapeHTML(club.lastSyncNote)}` : ''}` : ''}
                  ${club.syncedPlayerCount ? `<br>${club.syncedPlayerCount} synced player${club.syncedPlayerCount === 1 ? '' : 's'}${club.pausedPlayerCount ? `, ${club.pausedPlayerCount} paused` : ''}.` : ''}</div>
              </div>
              <label class="switch"><input id="gtClubSync" aria-label="Sync club members" type="checkbox" ${club.enabled ? 'checked' : ''} ${off}><span class="switch-track"><span class="switch-knob"></span></span></label>
            </div>
            <div class="ub-row${club.enabled ? '' : ' is-dimmed'}">
              <div class="ub-row-text">
                <div class="ub-row-title">Post new members to</div>
              </div>
              <select id="gtClubChannel" class="field-select prefs-control" data-channel-picker aria-label="Channel for synced club members" ${off}><option value="">Select a channel</option>${(data.channels || []).map(c => `<option value="${escapeHTML(c.id)}" ${c.id === club.destinationChannelID ? 'selected' : ''}>${escapeHTML(c.name)}</option>`).join('')}</select>
            </div>
            <div class="ub-row${club.enabled ? '' : ' is-dimmed'}">
              <div class="ub-row-text">
                <div class="ub-row-title">Include leaderboard names</div>
                <div class="ub-row-desc">Include members known only from the top-10,000 leaderboard. Opted-out "Anonymous" members are never added.</div>
              </div>
              <label class="switch"><input id="gtClubLeaderboard" aria-label="Include leaderboard names" type="checkbox" ${club.includeLeaderboardMembers !== false ? 'checked' : ''} ${off}><span class="switch-track"><span class="switch-knob"></span></span></label>
            </div>
            <div class="ub-row">
              <div class="ub-row-text">
                <div class="ub-row-title">Weekly club recap</div>
                <div class="ub-row-desc">Summarises the last seven days of club rankings, matches and player stats. Sent with the daily check on the chosen day.
                  ${recap.enabled && !data.dailyCheckEnabled ? '<br><span class="gt-warn">Turn on the daily ranked check, which sends the recap.</span>' : ''}
                  ${recap.enabled && !recap.destinationChannelID ? '<br><span class="gt-warn">Choose a channel for the recap.</span>' : ''}
                  ${recap.lastPostedAt ? `<br>Last posted ${escapeHTML(relativeTime(recap.lastPostedAt))}.` : ''}</div>
              </div>
              <label class="switch"><input id="gtRecap" aria-label="Weekly club recap" type="checkbox" ${recap.enabled ? 'checked' : ''} ${off}><span class="switch-track"><span class="switch-knob"></span></span></label>
            </div>
            <div class="ub-row${recap.enabled ? '' : ' is-dimmed'}">
              <div class="ub-row-text">
                <div class="ub-row-title">Post recap to</div>
              </div>
              <select id="gtRecapChannel" class="field-select prefs-control" data-channel-picker aria-label="Channel for the weekly club recap" ${off}><option value="">Select a channel</option>${(data.channels || []).map(c => `<option value="${escapeHTML(c.id)}" ${c.id === recap.destinationChannelID ? 'selected' : ''}>${escapeHTML(c.name)}</option>`).join('')}</select>
            </div>
            <div class="ub-row${recap.enabled ? '' : ' is-dimmed'}">
              <div class="ub-row-text">
                <div class="ub-row-title">Recap day</div>
              </div>
              <div class="gt-conn-actions">
                <select id="gtRecapDay" class="field-select prefs-control" aria-label="Recap day" ${off}>${['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'].map((day, i) => `<option value="${i + 1}" ${i + 1 === (recap.weekday || 2) ? 'selected' : ''}>${day}</option>`).join('')}</select>
                ${readOnly ? '' : `<button id="gtRecapNow" class="secondary-action" type="button" ${recap.destinationChannelID ? '' : 'disabled'}>Post now</button>`}
              </div>
            </div>
        `;
      const saveSettings = (patch) => postGameTrackerUpdate({ action: 'updateSettings', ...patch })
        .catch(error => setMessage(error.message || 'Could not save Game Tracker settings.', 'error'));
      const saveToggle = (input, patch) => saveSwitch(input,
        () => postJSON('/api/gametracker/update', { action: 'updateSettings', ...patch }), refreshGameTrackerAfterWrite);
      for (const [id, key] of [['gtDaily', 'dailyCheckEnabled'], ['gtSessions', 'sessionTrackingEnabled'], ['gtClubLeaderboard', 'clubSyncIncludeLeaderboard']]) {
        automation.querySelector('#' + id)?.addEventListener('change', e => saveToggle(e.target, { [key]: e.target.checked }));
      }
      automation.querySelector('#gtHour')?.addEventListener('change', e => saveSettings({ checkHour: Number(e.target.value) }));
      automation.querySelector('#gtRecapChannel')?.addEventListener('change', e => saveSettings({ clubRecapChannelID: e.target.value }));
      automation.querySelector('#gtRecapDay')?.addEventListener('change', e => saveSettings({ clubRecapWeekday: Number(e.target.value) }));
      automation.querySelector('#gtRecap')?.addEventListener('change', e => {
        const channel = automation.querySelector('#gtRecapChannel')?.value || '';
        if (e.target.checked && !channel) {
          e.target.checked = false;
          setMessage('Choose a channel for the recap first.', 'error');
          return;
        }
        saveToggle(e.target, { clubRecapEnabled: e.target.checked, clubRecapChannelID: channel });
      });
      automation.querySelector('#gtRecapNow')?.addEventListener('click', (e) => {
        const button = e.currentTarget;
        button.disabled = true;
        postGameTrackerUpdate({ action: 'postClubRecap' })
          .then(() => setMessage('Posting the club recap…', 'success'))
          .catch(error => setMessage(error.message || 'Could not post the club recap.', 'error'))
          .finally(() => { if (button.isConnected) button.disabled = false; });
      });
      automation.querySelector('#gtClubChannel')?.addEventListener('change', e => saveSettings({ clubSyncChannelID: e.target.value }));
      automation.querySelector('#gtClubSync')?.addEventListener('change', e => {
        const channel = automation.querySelector('#gtClubChannel')?.value || '';
        if (e.target.checked && !channel) {
          e.target.checked = false;
          setMessage('Choose a channel for new club members first.', 'error');
          return;
        }
        saveToggle(e.target, { clubSyncEnabled: e.target.checked, clubSyncChannelID: channel });
      });
    }

    const GT_LAYOUTS = { card: 'Card', compact: 'Compact', minimal: 'Minimal' };
    const GT_ACCENTS = { rank: 'Automatic colour', direction: 'Green up, red down', custom: 'Custom colour' };

    function gameTrackerStyleSummary(style) {
      const parts = [GT_LAYOUTS[style.layout || 'card']];
      if (style.layout !== 'minimal') parts.push(GT_ACCENTS[style.accent || 'rank']);
      if (style.mentionPlayer) parts.push('mentions on');
      if (style.rankTitleTemplate || style.sessionTitleTemplate || style.footerText) parts.push('custom text');
      return parts.join(' · ');
    }

    // On the page: one row summarising the style. Editing happens in a dialog.
    function renderGameTrackerStyle(data, readOnly) {
      const host = document.getElementById('gametrackerStyle');
      if (!host) return;
      const style = data.announcementStyle || {};
      const swatch = style.layout === 'minimal' ? '#8e8e93'
        : style.accent === 'custom' ? (style.customColor || '#D21F3C')
        : style.accent === 'direction' ? '#3ba55d' : '#f1c40f';
      host.innerHTML = `
        <section class="ub-group">
          <div class="ub-group-head"><h2>Announcements</h2></div>
          <div class="ub-list glass">
            <div class="ub-item">
              <button class="ub-item-main" type="button" id="gtStyleOpen">
                <span class="gt-style-swatch" style="--gt-swatch:${escapeHTML(swatch)};" aria-hidden="true"><i class="lucide" data-lucide="${style.layout === 'minimal' ? 'align-left' : 'panels-top-left'}"></i></span>
                <span class="ub-item-text">
                  <span class="ub-item-title">Default Discord posts</span>
                  <span class="ub-item-sub">Applies to every game without a custom style. Choose stats for each game in Games.</span>
                  <span class="ub-item-sub">${escapeHTML(gameTrackerStyleSummary(style))}</span>
                </span>
                <i class="lucide ub-item-chevron" data-lucide="chevron-right"></i>
              </button>
            </div>
          </div>
        </section>`;
      host.querySelector('#gtStyleOpen').addEventListener('click', () => openGameTrackerStyleEditor());
    }

    function renderGameTrackerBadges(host, data, readOnly) {
      host.innerHTML = `<div class="ub-row rank-install">
              <div class="ub-item-text">
                <div class="ub-item-title">Rank badges</div>
                <div class="ub-item-sub">Adds league icons to Discord posts. Requires Create Expressions and free emoji slots.</div>
                <div class="ub-item-sub" role="status">${escapeHTML(data.rankEmojiStatus || '')}</div>
              </div>
              <select id="gtEmojiServer" class="field-select prefs-control" aria-label="Server for rank badges" ${readOnly ? 'disabled' : ''}>
                ${(data.emojiServers || []).map(server => `<option value="${escapeHTML(server.id)}">${escapeHTML(server.name)}</option>`).join('')}
              </select>
              <span id="gtEmojiAction"></span>
            </div>`;
      const emojiServerSelect = host.querySelector('#gtEmojiServer');
      const emojiActionHost = host.querySelector('#gtEmojiAction');
      const renderEmojiAction = () => {
        const serverID = emojiServerSelect?.value;
        const server = (data.emojiServers || []).find(item => item.id === serverID);
        const expected = Number(server?.expectedCount || 0);
        const installed = typeof server?.installedCount === 'number' ? server.installedCount : null;
        if (server && installed != null && expected > 0 && installed >= expected) {
          emojiActionHost.innerHTML = operationalStatusBadge('healthy', 'Installed');
        } else {
          const partialBadge = (server && installed != null && installed > 0 && installed < expected)
            ? operationalStatusBadge('degraded', `${installed}/${expected} installed`)
            : '';
          const label = (installed != null && installed > 0 && installed < expected) ? 'Finish install' : 'Install rank emojis';
          emojiActionHost.innerHTML = `${partialBadge}<button id="gtEmojiInstall" class="secondary-action" type="button" ${readOnly || !(data.emojiServers || []).length ? 'disabled' : ''}>${label}</button>`;
          emojiActionHost.querySelector('#gtEmojiInstall')?.addEventListener('click', async (event) => {
            const button = event.currentTarget;
            if (!server || !await confirmDialog({ title: `Install rank badges in ${server.name}?`, message: `SwiftBot will add ${expected ? 'up to ' + expected + ' ' : ''}static emojis. Existing badges are reused and no emojis are deleted.`, confirmLabel: 'Install' })) return;
            button.disabled = true;
            try {
              await postGameTrackerUpdate({ action: 'installRankEmojis', emojiGuildID: serverID });
            } catch (error) {
              await refreshGameTrackerAfterWrite();
              if (button.isConnected) button.disabled = false;
              const status = document.querySelector('[data-badge-settings] [role="status"]');
              if (status) status.textContent = gameTrackerData.rankEmojiStatus || requestErrorText(error, 'Could not install rank badges.');
            }
          });
        }
        refreshIcons();
      };
      emojiServerSelect?.addEventListener('change', renderEmojiAction);
      renderEmojiAction();
    }

    function openGameTrackerStyleEditor(game = null, provider = null) {
      setMessage('');
      const data = gameTrackerData;
      const readOnly = !!data.isFailoverManagedNode;
      const off = readOnly ? 'disabled' : '';
      const scope = provider ? { styleGame: game.id, styleProvider: provider.id } : {};
      const custom = provider && data.postStyles?.[gtStyleKey(game, provider)];
      const draft = { layout: 'card', accent: 'rank', customColor: '#D21F3C', announceOn: ['rankedScore', 'rankTier'], sharedStats: [], showProgress: true, showSeason: true, mentionPlayer: false, rankTitleTemplate: '', sessionTitleTemplate: '', footerText: '', ...(custom || data.announcementStyle || {}) };
      draft.announceOn = [...(draft.announceOn || [])];
      draft.sharedStats = [...(draft.sharedStats || [])];
      const allStats = provider?.metrics || [];
      const supports = id => provider ? allStats.some(m => m.id === id)
        : data.catalog?.providers?.every(p => p.metrics?.some(m => m.id === id));
      const triggers = allStats.filter(m => m.canTrigger);
      if (provider) {
        draft.sharedStats = draft.sharedStats.filter(supports);
        draft.announceOn = draft.announceOn.filter(id => triggers.some(m => m.id === id));
        if (!custom && gtRanked(provider) && !draft.announceOn.length && triggers.length) draft.announceOn = [triggers[0].id];
      }
      const testable = (data.players || []).filter(p => p.destinationChannelID &&
        gtProviders(p.game).some(item => item.id === p.provider) &&
        (!game || (p.game === game.id && p.provider === provider.id)));
      const profileName = p => [p.gameDisplayName || p.game, gameTrackerPlayerName(p), p.playerID].join(' · ');
      const destination = p => (data.channels || []).find(c => c.id === p.destinationChannelID)?.name
        || '#' + (p.destinationChannelName || p.destinationChannelID);
      const targetName = p => profileName(p) + ' · ' + destination(p);
      const targetProvider = () => {
        const player = testable.find(p => p.id === selectedTestPlayer);
        return provider || (player && gtProviders(player.game).find(p => p.id === player.provider));
      };
      let tab = 'rank';
      let sample = 'combined';
      let selectedTestPlayer = testable[0]?.id || '';
      if (!gtRanked(targetProvider())) tab = 'session';
      let preview = {};
      let previewSeq = 0;

      showModal(game ? `${game.displayName} · ${provider.displayName} posts` : 'Default Discord posts', '<div id="gtStyleBody" class="gt-style-editor"></div>', `
        <div class="modal-footer-start">
          ${custom && !readOnly ? '<button id="gtResetStyle" type="button" class="secondary-action">Use defaults</button>' : ''}
          <button id="gtSendTest" class="secondary-action" type="button" ${testable.length && !readOnly ? '' : 'disabled'}
            title="${testable.length ? 'Review test destination' : 'Add a player with a channel first'}"><i class="lucide" data-lucide="send"></i> Send test</button>
        </div>
        <span id="gtStyleHint" class="modal-hint"></span>
        <button class="secondary-action" type="button" data-action="hideModal">${readOnly ? 'Close' : 'Cancel'}</button>
        ${readOnly ? '' : '<button id="gtStyleSave" class="primary-action" type="button">Save</button>'}
      `, { wide: true, extraClass: 'gt-style-modal' });

      const body = document.getElementById('gtStyleBody');
      const ownsEditor = () => !!body.closest('#modalOverlay.active');
      const groupNames = { layout: 'Layout', accent: 'Accent', tab: 'Post type', sample: 'Preview players' };
      const seg = (name, value, options, locked = off) => `
        <div class="segmented prefs-seg" data-seg="${name}" role="radiogroup" aria-label="${groupNames[name]}">
          ${Object.entries(options).map(([v, label]) => `<button type="button" role="radio" data-value="${v}" class="${v === value ? 'active' : ''}" aria-checked="${v === value}" ${locked}>${label}</button>`).join('')}
        </div>`;
      const chip = (key, label, show = true) => show ? `<label class="patchy-role-chip"><input type="checkbox" data-flag="${key}" ${draft[key] ? 'checked' : ''} ${off}><span>${label}</span></label>` : '';
      const statChips = (list, key) => `<div class="patchy-role-list">${list.map(m => `
        <label class="patchy-role-chip"><input type="checkbox" data-stat-list="${key}" value="${escapeHTML(m.id)}" ${draft[key].includes(m.id) ? 'checked' : ''} ${off}><span>${escapeHTML(m.displayName)}</span></label>`).join('')}</div>`;
      const textRow = (key, label, placeholder, vars) => editorRow(label, `
        <input class="field-input" aria-label="${escapeHTML(label)}" data-text="${key}" maxlength="200" value="${escapeHTML(draft[key] || '')}" placeholder="${escapeHTML(placeholder)}" ${off}>
        <div class="gt-vars" data-vars-for="${key}">${vars.map(v => `<button type="button" data-insert="{${v}}">{${v}}</button>`).join('')}</div>`);

      const previewHTML = () => {
        if (!selectedTestPlayer) return '<div class="placeholder">Add a player with a channel to preview and test posts.</div>';
        let payload = {};
        try { payload = JSON.parse((tab === 'session' ? preview.session : sample === 'combined' ? preview.combinedRankUpdate : preview.rankUpdate) || '{}'); } catch {}
        if (!payload.content && !payload.embeds?.length) return Object.keys(preview).length
          ? '<div class="placeholder">Sample unavailable. Change a setting to retry.</div>'
          : '<div class="placeholder">Loading rendered sample…</div>';
        return discordMessageHTML(payload, data.members);
      };
      const paintPreview = () => {
        const host = document.getElementById('gtStylePreview');
        if (host) { host.innerHTML = previewHTML(); refreshIcons(); }
      };
      // Ask the bot to render the draft; the newest request wins.
      const refreshPreview = async () => {
        if (!selectedTestPlayer) return;
        const seq = ++previewSeq;
        try {
          const next = await postJSON('/api/gametracker/preview', { ...draft, previewPlayerID: selectedTestPlayer });
          if (ownsEditor() && seq === previewSeq && next && typeof next === 'object') {
            preview = next;
            paintPreview();
          }
        } catch (e) {
          if (ownsEditor() && seq === previewSeq) {
            preview = { unavailable: true };
            paintPreview();
          }
        }
      };

      // Nothing to post on means nothing is ever posted; say so rather than
      // silently saving a dead setup.
      const validateDraft = () => {
        const save = document.getElementById('gtStyleSave');
        const message = gtRanked(provider) && !draft.announceOn.length ? 'Pick at least one change to post on.' : '';
        if (save) save.disabled = !!message;
        document.getElementById('gtStyleHint').textContent = message;
      };
      const render = () => {
        const minimal = draft.layout === 'minimal';
        const card = draft.layout === 'card';
        const ranked = gtRanked(targetProvider());
        const showRankOptions = provider ? gtRanked(provider) : data.catalog?.providers?.some(gtRanked);
        const tier = showRankOptions && supports('rankTier');
        const rankVars = ['player', 'game', ...(tier ? ['rank', 'previousRank'] : []), 'delta', 'score', 'unit',
          ...(supports('leaderboardPosition') ? ['leaderboard'] : [])];
        const sessionVars = ['player', 'game', 'duration', ...(tier ? ['rank'] : [])];
        if (provider ? provider.capabilities?.includes('latestSession') : data.catalog?.providers?.every(p => p.capabilities?.includes('latestSession'))) {
          for (const [metric, token] of [['matchesPlayed', 'matches'], ['wins', 'wins'], ['killDeathRatio', 'kd'], ['rankedScore', 'sr']]) {
            if (supports(metric)) sessionVars.push(token);
          }
        }
        body.innerHTML = `
          <div>
            ${editorSection('palette', 'Look',
              editorRow('Layout', seg('layout', draft.layout, GT_LAYOUTS)
                + `<div class="ub-help">${game ? 'Saving creates a custom style for this game and provider.' : 'Applies to games without a custom style. Edit game-specific stats in Games.'}</div>`)
              + (minimal ? '' : editorRow('Accent', `<div class="gt-color">${seg('accent', draft.accent, { rank: tier ? 'League' : 'Automatic', ...(showRankOptions ? { direction: 'Up / Down' } : {}), custom: 'Custom' })}
                  ${draft.accent === 'custom' ? `<input type="color" data-color value="${escapeHTML(draft.customColor)}" aria-label="Custom colour" ${off}>` : ''}</div>`)))}
            ${provider && showRankOptions ? editorSection('bell-ring', 'Post when these change',
              statChips(triggers, 'announceOn')
              + '<div class="ub-help">Applies to ranked checks. Play sessions are announced separately.</div>') : ''}
            ${editorSection('share-2', 'Share on posts',
              (allStats.length ? statChips(allStats, 'sharedStats') : '')
              + `<div class="patchy-role-list is-separated">
                ${chip('showProgress', 'Progress bar', card && tier)}
                ${chip('showSeason', 'Season', !minimal && showRankOptions)}
                ${chip('mentionPlayer', 'Mention player')}
              </div>
              <div class="ub-help">${draft.layout === 'compact' && showRankOptions ? 'Compact groups rank changes from the same check, game, provider and channel into one card.' : 'These choices control what appears in Discord.'}</div>`)}
            ${minimal ? '' : `
            <details class="wiki-advanced automation-editor-section" ${draft.rankTitleTemplate || draft.sessionTitleTemplate || draft.footerText ? 'open' : ''}>
              <summary><i class="lucide" data-lucide="type"></i> Custom text</summary>
              ${card && showRankOptions ? textRow('rankTitleTemplate', 'Single-player title', 'Automatic', rankVars) : ''}
              ${card ? textRow('sessionTitleTemplate', 'Session title', '{player} played for {duration}', sessionVars) : ''}
              ${textRow('footerText', 'Footer', 'Data provided by {provider}', ['game', 'provider', ...(showRankOptions ? ['season'] : [])])}
            </details>`}
          </div>
          <div class="gt-preview-wrap">
            <div class="gt-preview-head">
              <strong>Preview</strong>
              <span class="gt-preview-note">Sample data · not live results</span>
            </div>
            ${ranked ? seg('tab', tab, { rank: 'Rank update', session: 'Session' }, '') : ''}
            <p class="ub-help is-flush">${ranked ? 'Send test posts both a rank update and a session summary.' : 'Send test posts a session summary.'} Schedule and session tracking are controlled in Defaults.</p>
            ${tab === 'rank' ? seg('sample', sample, { single: 'One player', combined: 'Combined players' }, '') : ''}
            <div id="gtStylePreview">${previewHTML()}</div>
            ${testable.length ? `<select id="gtTestPlayer" class="field-select" aria-label="Test profile" aria-describedby="gtTestDestination">${testable.map(p => `<option value="${escapeHTML(p.id)}" ${p.id === selectedTestPlayer ? 'selected' : ''}>${escapeHTML(profileName(p))}</option>`).join('')}</select>
              <p id="gtTestDestination" class="ub-help is-flush">Send test to ${escapeHTML(destination(testable.find(p => p.id === selectedTestPlayer)))}</p>` : ''}
          </div>`;

        body.querySelectorAll('[data-seg]').forEach(group => {
          bindChoiceKeys(group);
          group.onclick = event => {
            const choice = event.target.closest('button');
            if (!choice) return;
            const { seg: name } = group.dataset;
            const { value } = choice.dataset;
            if (name === 'tab') tab = value;
            else if (name === 'sample') sample = value;
            else draft[name] = value;
            render();
            body.querySelector(`[data-seg="${name}"] .active`)?.focus({ preventScroll: true });
            if (name !== 'tab' && name !== 'sample') refreshPreview();
          };
        });
        body.querySelector('[data-color]')?.addEventListener('input', e => { draft.customColor = e.target.value.toUpperCase(); refreshPreview(); });
        body.querySelectorAll('[data-flag]').forEach(box => box.addEventListener('change', () => { draft[box.dataset.flag] = box.checked; refreshPreview(); }));
        body.querySelectorAll('[data-stat-list]').forEach(box => box.addEventListener('change', () => {
          const key = box.dataset.statList;
          draft[key] = box.checked ? [...new Set([...draft[key], box.value])] : draft[key].filter(id => id !== box.value);
          validateDraft();
          refreshPreview();
        }));
        body.querySelector('#gtTestPlayer')?.addEventListener('change', e => {
          selectedTestPlayer = e.target.value;
          if (!gtRanked(targetProvider())) tab = 'session';
          preview = {};
          render();
          body.querySelector('#gtTestPlayer')?.focus({ preventScroll: true });
          refreshPreview();
        });
        body.querySelectorAll('[data-text]').forEach(input => {
          const vars = body.querySelector(`[data-vars-for="${input.dataset.text}"]`);
          input.addEventListener('focus', () => vars?.classList.add('is-open'));
          input.addEventListener('input', () => {
            draft[input.dataset.text] = input.value;
            refreshPreview();
          });
        });
        // Placeholder chips insert at the cursor of their own field.
        body.querySelectorAll('[data-insert]').forEach(btn => btn.addEventListener('mousedown', e => {
          e.preventDefault();
          const input = btn.closest('.automation-editor-row').querySelector('[data-text]');
          const at = input.selectionStart ?? input.value.length;
          input.value = input.value.slice(0, at) + btn.dataset.insert + input.value.slice(input.selectionEnd ?? at);
          input.setSelectionRange(at + btn.dataset.insert.length, at + btn.dataset.insert.length);
          input.dispatchEvent(new Event('input'));
        }));
        refreshIcons();
      };
      render();
      validateDraft();
      refreshPreview();

      document.getElementById('gtResetStyle')?.addEventListener('click', async e => {
        const button = e.currentTarget;
        if (await confirmDialog({ title: 'Use default Discord posts?', message: `Remove the custom style for ${game.displayName} · ${provider.displayName}?`, confirmLabel: 'Use defaults', destructive: true })) {
          commitEditor(button, () => postJSON('/api/gametracker/update', { action: 'updateStyle', ...scope, resetStyle: true }), refreshGameTrackerAfterWrite);
        }
      });
      document.getElementById('gtSendTest')?.addEventListener('click', async (e) => {
        const button = e.currentTarget;
        const playerID = selectedTestPlayer;
        const target = testable.find(p => p.id === playerID);
        if (!target || !await confirmDialog({
          title: 'Send test to Discord?',
          message: `${targetName(target)}. This will post ${gtRanked(targetProvider()) ? 'a rank update and a session summary' : 'a session summary'} using the current draft.${draft.mentionPlayer ? ' Mentions are enabled.' : ''}`,
          confirmLabel: 'Send test'
        }) || !ownsEditor()) return;
        button.disabled = true;
        try {
          await postJSON('/api/gametracker/update', { action: 'sendTest', playerID, testChannelID: target.destinationChannelID, style: draft, combinedPreview: sample === 'combined' });
          if (ownsEditor()) document.getElementById('gtStyleHint').textContent = 'Test posts sent.';
        } catch (error) {
          if (ownsEditor()) document.getElementById('gtStyleHint').textContent = requestErrorText(error, 'Could not send the test posts.');
        } finally {
          button.disabled = false;
        }
      });
      document.getElementById('gtStyleSave')?.addEventListener('click', e => {
        const style = {
          ...draft,
          rankTitleTemplate: draft.rankTitleTemplate.trim(),
          sessionTitleTemplate: draft.sessionTitleTemplate.trim(),
          footerText: draft.footerText.trim()
        };
        commitEditor(e.currentTarget, () => postJSON('/api/gametracker/update', { action: 'updateStyle', ...scope, style }), refreshGameTrackerAfterWrite);
      });
    }

    // Server members by name; keeps a link to someone the bot no longer
    // sees (left the server, cache not loaded) rather than dropping it.
    function gameTrackerMemberSelect(members, selectedID, off) {
      const known = members.some(m => m.id === selectedID);
      const label = (m) => m.username ? `${m.name} (@${m.username})` : m.name;
      return `<select id="gtDiscord" aria-label="Discord member" class="field-select" ${off}>
        <option value="">Not linked</option>
        ${selectedID && !known ? `<option value="${escapeHTML(selectedID)}" selected>Unknown member (${escapeHTML(selectedID)})</option>` : ''}
        ${members.map(m => `<option value="${escapeHTML(m.id)}" ${m.id === selectedID ? 'selected' : ''}>${escapeHTML(label(m))}</option>`).join('')}
      </select>`;
    }

    function openGameTrackerPlayerEditor(playerID, gameID = null, resumeDraft = null) {
      setMessage('');
      const data = gameTrackerData;
      const catalog = data.catalog || { games: [], providers: [] };
      const existing = (data.players || []).find(p => p.id === playerID);
      const readOnly = !!data.isFailoverManagedNode;
      if (playerID && !existing) return;
      const firstGame = (gameID && catalog.games.some(g => g.id === gameID) && gtProviders(gameID).length ? gameID : null) || catalog.games.find(g => gtProviders(g.id).length)?.id || '';
      const draft = resumeDraft || (existing ? {
        id: existing.id, game: existing.game, provider: existing.provider, playerID: existing.playerID,
        displayName: existing.displayName, destinationChannelID: existing.destinationChannelID, isEnabled: existing.isEnabled,
        discordUserID: existing.discordUserID || ''
      } : {
        id: null, game: firstGame,
        provider: gtProviders(firstGame)[0]?.id || '',
        playerID: '', displayName: '', destinationChannelID: '', isEnabled: true, discordUserID: ''
      });

      showModal(existing ? `Edit ${existing.displayName}` : 'Add player', '<div id="gtEditorBody"></div>', `
        ${existing && !readOnly ? '<div class="modal-footer-start"><button id="gtEditorDelete" class="secondary-action is-destructive" type="button"><i class="lucide" data-lucide="trash-2"></i> Remove</button></div>' : ''}
        <span id="gtEditorHint" class="modal-hint"></span>
        <button class="secondary-action" type="button" data-action="hideModal">${readOnly ? 'Close' : 'Cancel'}</button>
        ${readOnly ? '' : `<button id="gtEditorSave" class="primary-action" type="button">${existing ? 'Save' : 'Add Player'}</button>`}
      `, { wide: true });

      const off = readOnly ? 'disabled' : '';
      const selectedProvider = () => gtProviders(draft.game).find(p => p.id === draft.provider);
      const read = () => {
        const el = (id) => document.getElementById(id);
        if (el('gtGame')) draft.game = el('gtGame').value;
        if (el('gtProvider')) draft.provider = el('gtProvider').value;
        if (el('gtName')) draft.displayName = el('gtName').value;
        if (el('gtPlayerID')) draft.playerID = el('gtPlayerID').value;
        if (el('gtDiscord')) draft.discordUserID = el('gtDiscord').value.trim();
        if (el('gtChannel')) draft.destinationChannelID = el('gtChannel').value;
        if (el('gtEnabled')) draft.isEnabled = el('gtEnabled').checked;
      };
      const issue = () => {
        if (!catalog.games.some(g => g.id === draft.game) || !selectedProvider()) return 'Choose an available game and provider.';
        if (!draft.playerID.trim()) return 'Enter the player’s ID for this provider.';
        if (draft.isEnabled && !gtRanked(selectedProvider()) && !draft.discordUserID) return 'Link a Discord member to track sessions.';
        if (!draft.destinationChannelID) return 'Choose a channel for announcements.';
        if (draft.discordUserID && !/^\d{15,22}$/.test(draft.discordUserID)) return 'Discord user IDs are 15–22 digits.';
        return '';
      };
      const validate = () => {
        read();
        const message = issue();
        const save = document.getElementById('gtEditorSave');
        editorValidity(save, document.getElementById('gtEditorHint'), message);
      };
      const render = () => {
        const provider = selectedProvider();
        const missingGame = !catalog.games.some(g => g.id === draft.game);
        const unavailable = (id, name) => `<option selected disabled value="${escapeHTML(id)}">${escapeHTML(name || id)} (unavailable)</option>`;
        const connect = provider && !provider.isConfigured && !readOnly && gtNeedsKey(provider)
          ? gtSecureContext() ? '<button class="mini-btn" type="button" id="gtConnectDraft">Connect provider</button>'
            : '<div class="ub-help">Open the WebUI over HTTPS to connect.</div>'
          : '';
        document.getElementById('gtEditorBody').innerHTML = `
          ${editorSection('user', 'Profile',
            editorRow('Game', `<select id="gtGame" aria-label="Game" class="field-select" ${off}>${missingGame ? unavailable(draft.game, existing?.gameDisplayName) : ''}${catalog.games.map(g => `<option value="${escapeHTML(g.id)}" ${g.id === draft.game ? 'selected' : ''}>${escapeHTML(g.displayName)}</option>`).join('')}</select>`)
            + editorRow('Data provider', `<select id="gtProvider" class="field-select" ${off}>${!provider ? unavailable(draft.provider, existing?.providerDisplayName) : ''}${gtProviders(draft.game).map(p => `<option value="${escapeHTML(p.id)}" ${p.id === draft.provider ? 'selected' : ''}>${escapeHTML(p.displayName)}${p.isConfigured || (!gtNeedsKey(p)) ? '' : ' (not connected)'}</option>`).join('')}</select>`
              + connect, 'gtProvider')
            + editorRow('Display name', `<input id="gtName" aria-label="Display name" class="field-input" value="${escapeHTML(draft.displayName)}" placeholder="Shown in announcements" ${off}>`)
            + editorRow('Player ID', `<input id="gtPlayerID" aria-label="Player ID" class="field-input" value="${escapeHTML(draft.playerID)}" placeholder="${escapeHTML(provider?.playerIDHint || 'Player ID')}" spellcheck="false" ${off}>`))}
          ${editorSection('timer', 'Play sessions',
            editorRow('Discord member', gameTrackerMemberSelect(data.members || [], draft.discordUserID, off)
              + '<div class="ub-help">Links this profile to a Discord account so SwiftBot can spot play sessions from rich presence and post a summary when one ends.</div>'))}
          ${editorSection('megaphone', 'Announcements',
            editorRow('Channel', `<select id="gtChannel" class="field-select" data-channel-picker ${off}><option value="">Select a channel</option>${(data.channels || []).map(c => `<option value="${escapeHTML(c.id)}" ${c.id === draft.destinationChannelID ? 'selected' : ''}>${escapeHTML(c.name)}</option>`).join('')}</select>`)
            + editorToggle('gtEnabled', draft.isEnabled, 'Track this player', '', { disabled: readOnly })
            + '<div class="ub-help">Customise this game’s Discord posts in Games. Shared settings are in Defaults.</div>')}
        `;
        document.getElementById('gtConnectDraft')?.addEventListener('click', () => {
          read();
          openProviderKeyEditor(provider, () => openGameTrackerPlayerEditor(playerID, gameID, draft));
        });
        ['gtGame', 'gtProvider'].forEach(id => document.getElementById(id)?.addEventListener('change', () => {
          read();
          if (id === 'gtGame' && !selectedProvider()) draft.provider = gtProviders(draft.game)[0]?.id || '';
          render();
          document.getElementById(id).focus({ preventScroll: true });
        }));
        validate();
        refreshIcons();
      };
      document.getElementById('gtEditorBody').addEventListener('input', validate);
      document.getElementById('gtEditorBody').addEventListener('change', validate);
      render();

      if (existing && !readOnly) bindEditorDelete('gtEditorDelete', { title: `Remove ${existing.displayName}?`, message: 'Their saved baseline is removed too.', confirmLabel: 'Remove' },
        () => postJSON('/api/gametracker/update', { action: 'deletePlayer', playerID: existing.id }), () => {
          gameTrackerData.players = gameTrackerData.players.filter(item => item.id !== existing.id);
          if (currentView === 'gametracker') renderGameTrackerView();
          return refreshGameTrackerAfterWrite();
        });
      document.getElementById('gtEditorSave')?.addEventListener('click', async e => {
        const button = e.currentTarget;
        read();
        if (issue()) return;
        if (existing && (existing.game !== draft.game || existing.provider !== draft.provider || existing.playerID !== draft.playerID.trim())) {
          if (!await confirmDialog({
            title: 'Change tracked profile?', confirmLabel: 'Change profile', destructive: true,
            message: 'Changing the game, provider or player ID clears the saved baseline. The next check records a new one without posting.'
          })) return;
        }
        commitEditor(button, () => postJSON('/api/gametracker/update', {
          action: 'upsertPlayer', player: { ...draft, playerID: draft.playerID.trim() }
        }), refreshGameTrackerAfterWrite);
      });
    }
