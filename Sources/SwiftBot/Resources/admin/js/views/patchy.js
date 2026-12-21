    let patchyData = null;

    function asOptions(options, selectedID) {
      return (options || []).map(opt => `<option value="${escapeHTML(opt.id)}" ${opt.id === selectedID ? 'selected' : ''}>${escapeHTML(opt.name)}</option>`).join('');
    }

    function asRoleNames(serverID, roleIDs) {
      const roles = patchyData?.rolesByServer?.[serverID] || [];
      const names = (roleIDs || []).map(roleID => roles.find(role => role.id === roleID)?.name || roleID);
      return names.length ? names.join(', ') : 'None';
    }

    function textChannelsForServer(serverID) {
      return patchyData?.textChannelsByServer?.[serverID] || [];
    }

    async function loadPatchy() {
      return readWithNotice('patchyTargets', 'Patchy targets', async () => {
        patchyData = await SwiftBotAPI.getJSON('/api/patchy', { channel: 'patchy' });
        return patchyData;
      }, { hasData: () => !!patchyData, rerender: () => { if (currentView === 'patchy') renderPatchyView(); } });
    }

    const PATCHY_CATEGORIES = [
      { id: 'drivers', title: 'Drivers Monitoring', shortTitle: 'Drivers', icon: 'cpu', color: '#2563EB' },
      { id: 'github', title: 'GitHub Monitoring', shortTitle: 'GitHub', icon: 'code', color: '#4F46E5' },
      { id: 'gaming', title: 'Gaming Platforms', shortTitle: 'Gaming', icon: 'gamepad-2', color: '#9333EA' },
      { id: 'software', title: 'Software Releases', shortTitle: 'Software', icon: 'package', color: '#0D9488' }
    ];

    function patchySourceMeta(kind) {
      const k = (kind || '').toLowerCase();
      if (k === 'nvidia') return { icon: 'cpu', brandIcon: 'nvidia', label: 'NVIDIA', category: 'drivers', color: '#76B900' };
      if (k === 'amd') return { icon: 'circuit-board', brandIcon: 'amd', label: 'AMD', category: 'drivers', color: '#ED1C24' };
      if (k === 'intel arc') return { icon: 'monitor', brandIcon: 'intel', label: 'Intel Arc', category: 'drivers', color: '#0071C5' };
      if (k === 'steam') return { icon: 'gamepad-2', brandIcon: 'steam', label: 'Steam', category: 'gaming', color: '#2563EB' };
      if (k === 'github') return { icon: 'code', brandIcon: 'github', label: 'GitHub', category: 'github', color: '#7C3AED' };
      if (k === 'swiftminer') return { icon: 'zap', label: 'SwiftMiner', category: 'gaming', color: '#00A7D8' };
      return { icon: 'refresh-cw', label: kind || 'Source', category: 'software', color: '#6366F1' };
    }

    const PATCHY_BRAND_ICON_PATHS = {
      amd: 'M18.324 9.137l1.559 1.56h2.556v2.557L24 14.814V9.137zM2 9.52l-2 4.96h1.309l.37-.982H3.9l.408.982h1.338L3.432 9.52zm4.209 0v4.955h1.238v-3.092l1.338 1.562h.188l1.338-1.556v3.091h1.238V9.52H10.47l-1.592 1.845L7.287 9.52zm6.283 0v4.96h2.057c1.979 0 2.88-1.046 2.88-2.472 0-1.36-.937-2.488-2.747-2.488zm1.237.91h.792c1.17 0 1.63.711 1.63 1.57 0 .728-.372 1.572-1.616 1.572h-.806zm-10.985.273l.791 1.932H2.008zm17.137.307l-1.604 1.603v2.25h2.246l1.604-1.607h-2.246z',
      nvidia: 'M8.948 8.798v-1.43a6.7 6.7 0 0 1 .424-.018c3.922-.124 6.493 3.374 6.493 3.374s-2.774 3.851-5.75 3.851c-.398 0-.787-.062-1.158-.185v-4.346c1.528.185 1.837.857 2.747 2.385l2.04-1.714s-1.492-1.952-4-1.952a6.016 6.016 0 0 0-.796.035m0-4.735v2.138l.424-.027c5.45-.185 9.01 4.47 9.01 4.47s-4.08 4.964-8.33 4.964c-.37 0-.733-.035-1.095-.097v1.325c.3.035.61.062.91.062 3.957 0 6.82-2.023 9.593-4.408.459.371 2.34 1.263 2.73 1.652-2.633 2.208-8.772 3.984-12.253 3.984-.335 0-.653-.018-.971-.053v1.864H24V4.063zm0 10.326v1.131c-3.657-.654-4.673-4.46-4.673-4.46s1.758-1.944 4.673-2.262v1.237H8.94c-1.528-.186-2.73 1.245-2.73 1.245s.68 2.412 2.739 3.11M2.456 10.9s2.164-3.197 6.5-3.533V6.201C4.153 6.59 0 10.653 0 10.653s2.35 6.802 8.948 7.42v-1.237c-4.84-.6-6.492-5.936-6.492-5.936z',
      intel: 'M20.42 7.345v9.18h1.651v-9.18zM0 7.475v1.737h1.737V7.474zm9.78.352v6.053c0 .513.044.945.13 1.292.087.34.235.618.44.828.203.21.475.359.803.451.334.093.754.136 1.255.136h.216v-1.533c-.24 0-.445-.012-.593-.037a.672.672 0 0 1-.39-.173.693.693 0 0 1-.173-.377 4.002 4.002 0 0 1-.037-.606v-2.182h1.193v-1.416h-1.193V7.827zm-3.505 2.312c-.396 0-.76.08-1.082.241-.327.161-.6.384-.822.668l-.087.117v-.902H2.658v6.256h1.639v-3.214c.018-.588.16-1.02.433-1.299.29-.297.642-.445 1.044-.445.476 0 .841.149 1.082.433.235.284.359.686.359 1.2v3.324h1.663V12.97c.006-.89-.229-1.595-.686-2.09-.458-.495-1.1-.742-1.917-.742zm10.065.006a3.252 3.252 0 0 0-2.306.946c-.29.29-.525.637-.692 1.033a3.145 3.145 0 0 0-.254 1.273c0 .452.08.878.241 1.274.161.395.39.742.674 1.032.284.29.637.526 1.045.693.408.173.86.26 1.342.26 1.397 0 2.262-.637 2.782-1.23l-1.187-.904c-.248.297-.841.699-1.583.699-.464 0-.847-.105-1.138-.321a1.588 1.588 0 0 1-.593-.872l-.019-.056h4.915v-.587c0-.451-.08-.872-.235-1.267a3.393 3.393 0 0 0-.661-1.033 3.013 3.013 0 0 0-1.02-.692 3.345 3.345 0 0 0-1.311-.248zm-16.297.118v6.256h1.651v-6.256zm16.278 1.286c1.132 0 1.664.797 1.664 1.255l-3.32.006c0-.458.525-1.255 1.656-1.261zm7.073 3.814a.606.606 0 0 0-.606.606.606.606 0 0 0 .606.606.606.606 0 0 0 .606-.606.606.606 0 0 0-.606-.606zm-.008.105a.5.5 0 0 1 .002 0 .5.5 0 0 1 .5.501.5.5 0 0 1-.5.5.5.5 0 0 1-.5-.5.5.5 0 0 1 .498-.5zm-.233.155v.699h.13v-.285h.093l.173.285h.136l-.18-.297a.191.191 0 0 0 .118-.056c.03-.03.05-.074.05-.136 0-.068-.02-.117-.063-.154-.037-.038-.105-.056-.185-.056zm.13.099h.154c.019 0 .037.006.056.012a.064.064 0 0 1 .037.031c.013.013.012.031.012.056a.124.124 0 0 1-.012.055.164.164 0 0 1-.037.031c-.019.006-.037.013-.056.013h-.154Z',
      github: 'M12 .297c-6.63 0-12 5.373-12 12 0 5.303 3.438 9.8 8.205 11.385.6.113.82-.258.82-.577 0-.285-.01-1.04-.015-2.04-3.338.724-4.042-1.61-4.042-1.61C4.422 18.07 3.633 17.7 3.633 17.7c-1.087-.744.084-.729.084-.729 1.205.084 1.838 1.236 1.838 1.236 1.07 1.835 2.809 1.305 3.495.998.108-.776.417-1.305.76-1.605-2.665-.3-5.466-1.332-5.466-5.93 0-1.31.465-2.38 1.235-3.22-.135-.303-.54-1.523.105-3.176 0 0 1.005-.322 3.3 1.23.96-.267 1.98-.399 3-.405 1.02.006 2.04.138 3 .405 2.28-1.552 3.285-1.23 3.285-1.23.645 1.653.24 2.873.12 3.176.765.84 1.23 1.91 1.23 3.22 0 4.61-2.805 5.625-5.475 5.92.42.36.81 1.096.81 2.22 0 1.606-.015 2.896-.015 3.286 0 .315.21.69.825.57C20.565 22.092 24 17.592 24 12.297c0-6.627-5.373-12-12-12',
      steam: 'M11.979 0C5.678 0 .511 4.86.022 11.037l6.432 2.658c.545-.371 1.203-.59 1.912-.59.063 0 .125.004.188.006l2.861-4.142V8.91c0-2.495 2.028-4.524 4.524-4.524 2.494 0 4.524 2.031 4.524 4.527s-2.03 4.525-4.524 4.525h-.105l-4.076 2.911c0 .052.004.105.004.159 0 1.875-1.515 3.396-3.39 3.396-1.635 0-3.016-1.173-3.331-2.727L.436 15.27C1.862 20.307 6.486 24 11.979 24c6.627 0 11.999-5.373 11.999-12S18.605 0 11.979 0zM7.54 18.21l-1.473-.61c.262.543.714.999 1.314 1.25 1.297.539 2.793-.076 3.332-1.375.263-.63.264-1.319.005-1.949s-.75-1.121-1.377-1.383c-.624-.26-1.29-.249-1.878-.03l1.523.63c.956.4 1.409 1.5 1.009 2.455-.397.957-1.497 1.41-2.454 1.012H7.54zm11.415-9.303c0-1.662-1.353-3.015-3.015-3.015-1.665 0-3.015 1.353-3.015 3.015 0 1.665 1.35 3.015 3.015 3.015 1.663 0 3.015-1.35 3.015-3.015zm-5.273-.005c0-1.252 1.013-2.266 2.265-2.266 1.249 0 2.266 1.014 2.266 2.266 0 1.251-1.017 2.265-2.266 2.265-1.253 0-2.265-1.014-2.265-2.265z'
    };

    function patchySourceIconHTML(meta) {
      const path = PATCHY_BRAND_ICON_PATHS[meta.brandIcon];
      if (!path) return `<i class="lucide" data-lucide="${meta.icon}"></i>`;
      return `<svg class="patchy-brand-icon" viewBox="0 0 24 24" aria-hidden="true" focusable="false"><path d="${path}"></path></svg>`;
    }

    function patchySourceTitle(target, meta) {
      if (target.source === 'Steam') {
        const appID = (target.steamAppID || '').trim();
        const name = appID ? (patchyData.steamAppNames || {})[appID] : '';
        return name ? `Steam • ${name}` : 'Steam';
      }
      if (target.source === 'SwiftMiner') {
        const game = (target.swiftMinerGameName || '').trim();
        return game ? `SwiftMiner • ${game}` : 'SwiftMiner';
      }
      if (target.source === 'GitHub') {
        const repo = (target.githubRepo || '').trim();
        return repo ? `GitHub • ${repo}` : 'GitHub';
      }
      if (target.source === 'Apple') {
        return `Apple • ${target.appleProduct || 'macOS'}${target.appleIncludeBetas ? ' (with betas)' : ''}`;
      }
      return meta.label;
    }

    // ---- Patchy ---------------------------------------------------------
    // A status bar, then one compact row per target grouped by category.
    // Editing happens in a dialog with an explicit Save, like Announcer.
    function patchyStatusTone(status) {
      const s = (status || '').toLowerCase();
      if (s.includes('fail') || s.includes('error')) return 'critical';
      if (s.includes('deliver') || s.includes('notified')) return 'healthy';
      if (s.includes('pending') || s.includes('awaiting')) return 'warning';
      return 'neutral';
    }

    function patchyDuplicateReason(target) {
      const others = (patchyData.targets || []).filter(t => t.id !== target.id);
      if (['NVIDIA', 'AMD', 'Intel Arc'].includes(target.source) && others.some(t => t.source === target.source)) {
        return 'Only one driver target is allowed per vendor.';
      }
      if (target.source === 'Steam' && target.steamAppID
        && others.some(t => t.source === 'Steam' && t.steamAppID === target.steamAppID)) {
        return 'Another target already watches this Steam app.';
      }
      if (target.source === 'GitHub' && target.githubRepo
        && others.some(t => t.source === 'GitHub' && (t.githubRepo || '').toLowerCase() === target.githubRepo.toLowerCase())) {
        return 'Another target already watches this repository.';
      }
      return '';
    }

    function patchyTargetSummary(target) {
      const server = (patchyData.servers || []).find(s => s.id === target.serverId);
      const channel = textChannelsForServer(target.serverId).find(c => c.id === target.channelId);
      const parts = [channel ? `#${channel.name}` : 'No channel set'];
      if (target.source === 'GitHub') parts.push(target.githubWatchAllCommits ? 'Commits' : 'Releases only');
      if (server) parts.push(server.name);
      parts.push(target.source === 'SwiftMiner' ? 'on campaign events' : `every ${target.pollingIntervalMinutes || 15} min`);
      if ((target.roleIDs || []).length) parts.push(`pings ${asRoleNames(target.serverId, target.roleIDs)}`);
      return parts.join(' · ');
    }

    function patchyRowHTML(target, readOnly) {
      const meta = patchySourceMeta(target.source);
      const tone = patchyStatusTone(target.lastStatus);
      const checked = relativeTime(target.lastCheckedAt);
      const duplicate = patchyDuplicateReason(target);
      return `
        <div class="ub-item${target.isEnabled ? '' : ' is-off'}" data-patchy-id="${escapeHTML(target.id)}">
          <button class="ub-item-main" type="button" data-patchy-edit>
            <span class="ub-item-icon" style="--brand:${meta.color};">${patchySourceIconHTML(meta)}</span>
            <span class="ub-item-text">
              <span class="ub-item-title">
                ${escapeHTML(patchySourceTitle(target, meta))}
                ${duplicate ? `<span class="badge is-danger" title="${escapeHTML(duplicate)}">Duplicate</span>` : ''}
              </span>
              <span class="ub-item-sub">${escapeHTML(patchyTargetSummary(target))}</span>
            </span>
            <span class="ub-item-status" title="${escapeHTML(target.lastStatus || '')}">
              <span class="ops-dot" data-state="${tone}"></span>
              <span class="ub-item-status-text">${escapeHTML(target.lastStatus || 'Never checked')}</span>
              ${checked ? `<span class="ub-item-time">${checked}</span>` : ''}
            </span>
            <i class="lucide ub-item-chevron" data-lucide="chevron-right"></i>
          </button>
          <label class="switch" title="${target.isEnabled ? 'Enabled' : 'Disabled'}">
            <input class="patchy-enabled" type="checkbox" ${target.isEnabled ? 'checked' : ''} ${readOnly ? 'disabled' : ''} aria-label="Enable ${escapeHTML(patchySourceTitle(target, meta))}">
            <span class="switch-track"><span class="switch-knob"></span></span>
          </label>
        </div>`;
    }

    function renderPatchyView() {
      if (!patchyData) return;
      const top = document.getElementById('patchyTop');
      const targetsNode = document.getElementById('patchyTargets');
      const addButton = document.getElementById('patchyAddTarget');
      const runButton = document.getElementById('patchyRunCheck');
      if (!top || !targetsNode || !addButton || !runButton) return;

      const readOnly = !!patchyData.isFailoverManagedNode;
      const targets = patchyData.targets || [];
      const failed = targets.filter(t => patchyStatusTone(t.lastStatus) === 'critical').length;
      const active = targets.filter(t => t.isEnabled).length;
      const healthState = !patchyData.monitoringEnabled ? 'neutral' : (failed ? 'critical' : 'healthy');
      const healthText = !patchyData.monitoringEnabled
        ? 'Monitoring is paused'
        : (failed ? `${failed} target${failed === 1 ? '' : 's'} failing` : `${active} of ${targets.length} target${targets.length === 1 ? '' : 's'} active`);
      const cycleText = patchyData.isCycleRunning
        ? 'Checking now…'
        : (relativeTime(patchyData.lastCycleAt) ? `Last check ${relativeTime(patchyData.lastCycleAt)}` : 'Not checked yet');

      top.innerHTML = `
        ${readOnly ? `
          <div class="ub-status-lock">
            <i class="lucide" data-lucide="lock"></i>
            <span><strong>Managed by the SwiftMesh leader.</strong> This node is in a failover cluster, so Patchy is read-only here.</span>
          </div>` : ''}
        <div class="ub-status-cell">
          <span class="ub-status-label">Monitoring</span>
          <label class="switch"><input id="patchyMonitoring" aria-label="Patchy monitoring" type="checkbox" ${patchyData.monitoringEnabled ? 'checked' : ''} ${readOnly ? 'disabled' : ''}><span class="switch-track"><span class="switch-knob"></span></span></label>
        </div>
        <div class="ub-status-cell ub-status-health">
          <span class="ops-dot" data-state="${healthState}"></span>
          <span>
            <span class="ub-status-title">${healthText}</span>
            <span class="ub-status-sub">${cycleText}</span>
          </span>
        </div>
      `;

      top.querySelector('#patchyMonitoring')?.addEventListener('change', async (e) => {
        await postJSON('/api/patchy/state', { monitoringEnabled: e.target.checked });
        await Promise.all([loadPatchy(), loadConfig(), loadOverview()]);
      });

      addButton.disabled = readOnly;
      addButton.onclick = openPatchyNewTarget;
      runButton.disabled = readOnly;
      runButton.onclick = async () => {
        await postJSON('/api/patchy/check', {});
        await loadPatchy();
      };

      const groups = PATCHY_CATEGORIES
        .map(cat => ({ cat, items: targets.filter(t => patchySourceMeta(t.source).category === cat.id) }))
        .filter(group => group.items.length);
      targetsNode.innerHTML = groups.length
        ? groups.map(({ cat, items }) => `
            <div class="ub-group-label">${escapeHTML(cat.shortTitle)}</div>
            ${items.map(t => patchyRowHTML(t, readOnly)).join('')}
          `).join('')
        : `<div class="placeholder">No Patchy targets yet. Use <strong>Add Target</strong> to watch drivers, games, repositories or Apple releases.</div>`;

      targetsNode.querySelectorAll('[data-patchy-id]').forEach(row => {
        const targetID = row.dataset.patchyId;
        row.querySelector('[data-patchy-edit]')?.addEventListener('click', () => openPatchyTargetEditor(targetID));
        row.querySelector('.patchy-enabled')?.addEventListener('change', async (e) => {
          await postJSON('/api/patchy/target/toggle', { targetID, enabled: e.target.checked });
          await loadPatchy();
        });
      });
      refreshIcons();
    }

    const PATCHY_DRIVER_SOURCES = ['NVIDIA', 'AMD', 'Intel Arc'];
    const PATCHY_SOURCE_BLURBS = {
      'NVIDIA': 'GeForce driver releases',
      'AMD': 'Radeon driver releases',
      'Intel Arc': 'Arc graphics driver releases',
      'Apple': 'macOS, iOS, Xcode and more',
      'Steam': 'Patch notes for a Steam game',
      'GitHub': 'Published releases or commits',
      'SwiftMiner': 'Twitch Drops for a game'
    };

    // SwiftMiner is only a choice once it's paired and switched on.
    function patchySourceAvailable(kind) {
      return kind !== 'SwiftMiner' || !!patchyData.swiftMinerLinked;
    }

    // Step one of adding a target: pick what to watch. Nothing is saved
    // until the form's Add button, so Cancel never leaves a target behind.
    function openPatchyNewTarget() {
      const used = new Set((patchyData.targets || []).map(t => t.source));
      const tiles = (patchyData.sourceKinds || []).filter(patchySourceAvailable).map(kind => {
        const meta = patchySourceMeta(kind);
        const taken = PATCHY_DRIVER_SOURCES.includes(kind) && used.has(kind);
        return `
          <button class="ub-tile" type="button" data-source="${escapeHTML(kind)}" ${taken ? 'disabled' : ''}>
            <span class="ub-item-icon" style="--brand:${meta.color};">${patchySourceIconHTML(meta)}</span>
            <span class="ub-tile-text">
              <span class="ub-tile-title">${escapeHTML(meta.label)}</span>
              <span class="ub-tile-sub">${taken ? 'Already added' : escapeHTML(PATCHY_SOURCE_BLURBS[kind] || '')}</span>
            </span>
          </button>`;
      }).join('');

      showModal('New target', `
        <p class="patchy-picker-lede">What should Patchy watch?</p>
        <div class="ub-tile-grid">${tiles}</div>
      `, '<button class="secondary-action" type="button" data-action="hideModal">Cancel</button>', { wide: true });

      document.querySelectorAll('.ub-tile:not([disabled])').forEach(tile => {
        tile.addEventListener('click', () => {
          const serverId = (patchyData.servers || [])[0]?.id || '';
          showPatchyEditor({
            id: autoNewID(),
            isEnabled: true,
            source: tile.dataset.source,
            steamAppID: '',
            useSteamIcon: true,
            githubRepo: '',
            githubBranch: '',
            githubWatchAllCommits: false,
            githubBranchMode: 'main',
            appleProduct: 'macOS',
            appleIncludeBetas: false,
            swiftMinerGameName: (patchyData.swiftMinerGames || [])[0]?.name || '',
            pollingIntervalMinutes: 60,
            embedColorHex: '',
            summarizeWithAppleIntelligence: false,
            serverId,
            channelId: textChannelsForServer(serverId)[0]?.id || '',
            roleIDs: [],
            lastCheckedAt: null,
            lastRunAt: null,
            lastStatus: 'Never checked'
          }, { isNew: true });
        });
      });
      refreshIcons();
    }

    function openPatchyTargetEditor(targetID) {
      const saved = (patchyData.targets || []).find(t => t.id === targetID);
      if (saved) showPatchyEditor(structuredClone(saved), { isNew: false });
    }

    // A SwiftMiner game typed by hand rather than picked from the games
    // SwiftMiner has already announced.
    function patchySwiftMinerTyping(draft) {
      const games = patchyData.swiftMinerGames || [];
      const current = (draft.swiftMinerGameName || '').trim().toLowerCase();
      return !games.length || !!draft.swiftMinerCustomGame || (!!current && !games.some(g => g.name.toLowerCase() === current));
    }

    // A typed game is checked against Twitch's directory through SwiftMiner,
    // so a typo can't save a target that never posts.
    function patchySwiftMinerExactGame(draft) {
      const name = (draft.swiftMinerGameName || '').trim().toLowerCase();
      return (draft.swiftMinerCheck?.games || []).find(g => g.name.toLowerCase() === name);
    }

    function patchySwiftMinerCheckHTML(draft) {
      const name = (draft.swiftMinerGameName || '').trim();
      const check = draft.swiftMinerCheck;
      if (name.length < 2) return '';
      if (!check || check.query !== name) return 'Checking Twitch…';
      if (check.state === 'error') return `Couldn’t check this on Twitch: ${escapeHTML(check.message)}`;
      const exact = patchySwiftMinerExactGame(draft);
      if (exact) return `<i class="lucide" data-lucide="circle-check"></i> <strong>${escapeHTML(exact.name)}</strong> is a game on Twitch.`;
      const suggestions = check.games.slice(0, 5)
        .map(g => `<button type="button" class="chip patchy-game-suggestion" data-game="${escapeHTML(g.name)}">${escapeHTML(g.name)}</button>`)
        .join(' ');
      return `Twitch has no game called “${escapeHTML(name)}”.${suggestions ? ` Did you mean ${suggestions}` : ''}`;
    }

    // What stops this target being saved, or '' when it's ready.
    function patchyValidationIssue(draft) {
      if (draft.source === 'Steam' && !/^\d+$/.test(draft.steamAppID || '')) return 'Enter the game’s Steam App ID (numbers only).';
      if (draft.source === 'GitHub' && !/^[\w.-]+\/[\w.-]+$/.test(draft.githubRepo || '')) return 'Enter the repository as owner/repo.';
      if (draft.source === 'GitHub' && draft.githubWatchAllCommits && draft.githubBranchMode === 'specific' && !(draft.githubBranch || '').trim()) return 'Enter the branch to watch.';
      if (draft.source === 'SwiftMiner' && !(draft.swiftMinerGameName || '').trim()) return 'Choose the game to follow.';
      if (draft.source === 'SwiftMiner' && patchySwiftMinerTyping(draft)) {
        const name = draft.swiftMinerGameName.trim();
        if (name.length < 2) return 'Enter the game’s name.';
        if (draft.swiftMinerCheck?.query !== name) return 'Checking the game on Twitch…';
        if (draft.swiftMinerCheck.state === 'ok' && !patchySwiftMinerExactGame(draft)) return 'Choose a game Twitch knows.';
      }
      if (!draft.channelId) return 'Choose a channel to post in.';
      return patchyDuplicateReason(draft);
    }

    function showPatchyEditor(draft, { isNew }) {
      const readOnly = !!patchyData.isFailoverManagedNode;
      const targetID = draft.id;
      const meta = patchySourceMeta(draft.source);
      const title = isNew ? `New ${meta.label} target` : patchySourceTitle(draft, meta);

      const footer = isNew
        ? `
          <div class="modal-footer-start">
            <button id="patchyEditorBack" class="secondary-action" type="button"><i class="lucide" data-lucide="chevron-left"></i> Change source</button>
          </div>
          <span id="patchyEditorHint" class="modal-hint"></span>
          <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
          <button id="patchyEditorSave" class="primary-action" type="button">Add Target</button>`
        : `
          <div class="modal-footer-start">
            <button id="patchyEditorPull" class="secondary-action" type="button" ${readOnly ? 'disabled' : ''} title="Fetch and post the latest update now"><i class="lucide" data-lucide="download"></i> Pull</button>
            <button id="patchyEditorTest" class="secondary-action" type="button" ${readOnly ? 'disabled' : ''} title="Send a test notification"><i class="lucide" data-lucide="flask-conical"></i> Test</button>
            <button id="patchyEditorDelete" class="secondary-action is-destructive" type="button" ${readOnly ? 'disabled' : ''}><i class="lucide" data-lucide="trash-2"></i> Delete</button>
          </div>
          <span id="patchyEditorHint" class="modal-hint"></span>
          <button class="secondary-action" type="button" data-action="hideModal">${readOnly ? 'Close' : 'Cancel'}</button>
          ${readOnly ? '' : '<button id="patchyEditorSave" class="primary-action" type="button">Save</button>'}`;

      const isFailing = draft.isEnabled && /^failed/i.test(draft.lastStatus || '');
      const modalStatus = isNew ? null
        : !draft.isEnabled ? { label: 'Disabled' }
        : isFailing ? { label: 'Failed', tone: 'error' }
        : { label: 'Healthy', tone: 'success' };
      showModal(title, `${isFailing ? `<div class="ub-notice glass" style="--notice:var(--status-failed);"><i class="lucide" data-lucide="circle-alert"></i><span><strong>Last check failed</strong><br>${escapeHTML(draft.lastStatus)}${draft.lastCheckedAt ? ` · ${escapeHTML(relativeTime(draft.lastCheckedAt))}` : ''}</span></div>` : ''}<div id="patchyEditorBody"></div>`, footer, {
        wide: true,
        icon: patchySourceIconHTML(meta),
        iconColor: meta.color,
        subtitle: PATCHY_SOURCE_BLURBS[draft.source] || '',
        status: modalStatus
      });
      renderPatchyEditor(draft, readOnly, isNew);

      document.getElementById('patchyEditorBack')?.addEventListener('click', openPatchyNewTarget);

      const refreshStatus = async () => {
        await loadPatchy();
        const fresh = (patchyData.targets || []).find(t => t.id === targetID);
        if (!fresh) return;
        readPatchyEditorInto(draft);
        Object.assign(draft, { lastStatus: fresh.lastStatus, lastCheckedAt: fresh.lastCheckedAt, lastRunAt: fresh.lastRunAt });
        renderPatchyEditor(draft, readOnly, isNew);
      };
      const busy = async (button, label, work) => {
        const original = button.innerHTML;
        button.disabled = true;
        button.textContent = label;
        try { await work(); } catch (error) { setMessage(error.message || 'Patchy action failed.', 'error'); }
        button.disabled = false;
        button.innerHTML = original;
        refreshIcons();
      };

      document.getElementById('patchyEditorPull')?.addEventListener('click', (e) => busy(e.currentTarget, 'Pulling…', async () => {
        await postJSON('/api/patchy/target/pull', { targetID });
        await refreshStatus();
      }));
      // The server waits for the real send, so say what happened right here:
      // "sent", or Discord's / the source's own error.
      document.getElementById('patchyEditorTest')?.addEventListener('click', (e) => busy(e.currentTarget, 'Sending…', async () => {
        const show = (text, ok) => {
          const hint = document.getElementById('patchyEditorHint');
          if (!hint) return;
          hint.textContent = text;
          hint.classList.toggle('is-ok', ok);
          hint.classList.toggle('is-error', !ok);
        };
        let result;
        try {
          await postJSON('/api/patchy/target/test', { targetID });
          const channel = document.getElementById('peChannel')?.selectedOptions?.[0]?.textContent?.trim();
          result = [channel ? `✓ Test post sent to ${channel.startsWith('#') ? channel : `#${channel}`}` : '✓ Test post sent', true];
        } catch (error) {
          const message = requestErrorBody(error)?.message || error.message || 'Test failed.';
          result = [`Test failed: ${message}`, false];
        }
        // Refreshing re-renders the dialog, so show the result after it.
        await refreshStatus();
        show(...result);
      }));
      const reload = () => Promise.all([loadPatchy(), loadConfig(), loadOverview()]);
      bindEditorDelete('patchyEditorDelete', { title: 'Delete this Patchy target?', message: 'This can’t be undone.' },
        () => postJSON('/api/patchy/target/delete', { targetID }), () => {
          patchyData.targets = patchyData.targets.filter(item => item.id !== targetID);
          if (currentView === 'patchy') renderPatchyView();
          return reload();
        });
      document.getElementById('patchyEditorSave')?.addEventListener('click', e => {
        readPatchyEditorInto(draft);
        if (patchyValidationIssue(draft)) return;
        const { swiftMinerCustomGame, swiftMinerCheck, ...target } = draft;
        const exact = patchySwiftMinerExactGame(draft);
        if (exact) target.swiftMinerGameName = exact.name;
        commitEditor(e.currentTarget, () => postJSON('/api/patchy/target/upsert', { target }), reload);
      });
      refreshIcons();
    }

    // Keeps the Save/Add button and the footer hint in step with the form.
    function updatePatchyEditorValidity(draft) {
      const button = document.getElementById('patchyEditorSave');
      const hint = document.getElementById('patchyEditorHint');
      if (!button) return;
      const probe = structuredClone(draft);
      readPatchyEditorInto(probe);
      editorValidity(button, hint, patchyValidationIssue(probe));
    }

    function renderPatchyEditor(draft, readOnly, isNew) {
      const root = document.getElementById('patchyEditorBody');
      if (!root) return;
      const off = readOnly ? 'disabled' : '';
      const rerender = event => {
        const id = event.currentTarget.id;
        readPatchyEditorInto(draft);
        renderPatchyEditor(draft, readOnly, isNew);
        document.getElementById(id)?.focus({ preventScroll: true });
      };
      const toggle = (id, on, title, description) =>
        editorToggle(id, on, title, description, { disabled: readOnly });
      const input = (id, value, placeholder, extra = '') =>
        `<input id="${id}" class="field-input" value="${escapeHTML(value || '')}" placeholder="${escapeHTML(placeholder || '')}" ${extra} ${off}>`;

      // Drivers are one-per-vendor, so hide vendors other targets already use.
      const usedDrivers = (patchyData.targets || [])
        .filter(t => t.id !== draft.id && PATCHY_DRIVER_SOURCES.includes(t.source))
        .map(t => t.source);
      const sourceOptions = (patchyData.sourceKinds || [])
        .filter(kind => kind === draft.source || (!usedDrivers.includes(kind) && patchySourceAvailable(kind)))
        .map(kind => `<option value="${kind}" ${kind === draft.source ? 'selected' : ''}>${kind}</option>`).join('');

      let sourceFields = '';
      if (draft.source === 'Steam') {
        const appName = (patchyData.steamAppNames || {})[draft.steamAppID];
        sourceFields = editorRow('Steam App ID', input('peSteamApp', draft.steamAppID, 'e.g. 2073850', 'inputmode="numeric" autocomplete="off"')
            + `<div class="ub-help">${appName ? `Watching <strong>${escapeHTML(appName)}</strong>.` : 'The number in the game’s Steam store URL.'}</div>`)
          + toggle('peSteamIcon', draft.useSteamIcon, 'Use the game’s Steam icon', 'Posts show the game artwork instead of the Steam logo.');
      } else if (draft.source === 'Apple') {
        const products = ['macOS', 'iOS', 'iPadOS', 'tvOS', 'watchOS', 'visionOS', 'Xcode', 'Safari'];
        sourceFields = editorRow('Product', `<select id="peAppleProduct" class="field-select" ${off}>${products.map(p => `<option ${p === draft.appleProduct ? 'selected' : ''}>${p}</option>`).join('')}</select>`)
          + toggle('peAppleBetas', draft.appleIncludeBetas, 'Include betas', 'Also post developer and public beta releases.');
      } else if (draft.source === 'GitHub') {
        const modes = [['main', 'Default branch'], ['specific', 'A specific branch'], ['all', 'All branches']];
        sourceFields = editorRow('Repository', input('peGithubRepo', draft.githubRepo, 'owner/repo', 'autocomplete="off" spellcheck="false"'), 'peGithubRepo')
          + editorRow('Post', `<select id="peGithubUpdates" class="field-select" ${off}>
              <option value="releases" ${!draft.githubWatchAllCommits ? 'selected' : ''}>Releases only</option>
              <option value="commits" ${draft.githubWatchAllCommits ? 'selected' : ''}>Commits</option>
            </select>` + (draft.githubWatchAllCommits ? '' : '<div class="ub-help">Only published releases trigger posts. Commits and standalone tags are ignored.</div>'), 'peGithubUpdates')
          + (draft.githubWatchAllCommits
            ? editorRow('Branch', `<select id="peGithubMode" class="field-select" ${off}>${modes.map(([v, l]) => `<option value="${v}" ${v === draft.githubBranchMode ? 'selected' : ''}>${l}</option>`).join('')}</select>`, 'peGithubMode')
              + (draft.githubBranchMode === 'specific' ? editorRow('Branch name', input('peGithubBranch', draft.githubBranch, 'main', 'autocomplete="off" spellcheck="false"'), 'peGithubBranch') : '')
            : '');
      } else if (draft.source === 'SwiftMiner') {
        // Games come from the campaigns SwiftMiner has announced; "Another
        // game" covers one it hasn't seen Drops for yet.
        const games = patchyData.swiftMinerGames || [];
        const current = (draft.swiftMinerGameName || '').trim();
        const match = games.find(g => g.name.toLowerCase() === current.toLowerCase());
        const typing = patchySwiftMinerTyping(draft);
        const picker = games.length
          ? `<select id="peSwiftMinerGamePick" class="field-select" ${off}>
              ${games.map(g => `<option value="${escapeHTML(g.name)}" ${!typing && match?.name === g.name ? 'selected' : ''}>${escapeHTML(g.name)}</option>`).join('')}
              <option value="" ${typing ? 'selected' : ''}>Another game…</option>
            </select>`
          : '';
        const typed = typing
          ? input('peSwiftMinerGame', current, 'The game’s name on Twitch, e.g. THE FINALS', 'autocomplete="off"')
            + '<div id="peSwiftMinerCheck" class="ub-help"></div>'
          : '';
        const latest = !typing && match
          ? `Latest campaign: <strong>${escapeHTML(match.latestCampaignName)}</strong>.`
          : games.length ? '' : 'SwiftMiner hasn’t announced any Drops yet, so type the game.';
        sourceFields = editorRow('Game', picker + typed
          + `<div class="ub-help">Posts an embed here when SwiftMiner finds new Drops for this game. ${latest}</div>`);
      } else if (PATCHY_DRIVER_SOURCES.includes(draft.source)) {
        sourceFields = `<div class="ub-help">Posts when ${escapeHTML(draft.source)} publishes a new driver.</div>`;
      }

      const servers = patchyData.servers || [];
      const channels = textChannelsForServer(draft.serverId);
      const roles = patchyData.rolesByServer?.[draft.serverId] || [];
      const selectedRoles = new Set(draft.roleIDs || []);
      const rolesHTML = roles.length
        ? `<select id="peRoles" multiple data-role-picker aria-label="Roles to mention" ${off}>${roles.map(role => `
            <option value="${escapeHTML(role.id)}" ${selectedRoles.has(role.id) ? 'selected' : ''}>@${escapeHTML(role.name)}</option>`).join('')}</select>`
        : '<div class="ub-help">No roles found for this server.</div>';

      const accents = [
        ['Green', '#76B900'], ['Red', '#ED1C24'], ['Sky blue', '#0071C5'], ['Blue', '#2563EB'],
        ['Purple', '#7C3AED'], ['Teal', '#0D9488'], ['Amber', '#F59E0B']
      ];
      const accent = (draft.embedColorHex || '').toLowerCase();
      const accentHTML = `
        <div class="ac-choice-row">
          <div class="ac-choice-row" id="peColours" role="radiogroup" aria-label="Embed colour">
            <button type="button" class="ac-tint-choice" role="radio" aria-checked="${!accent}" data-color="" title="Brand colour" aria-label="Use the brand colour" ${off}>A</button>
            ${accents.map(([name, color]) => `<button type="button" class="ac-tint-choice" role="radio" aria-checked="${accent === color.toLowerCase()}" style="--swatch:${color};" data-color="${color}" aria-label="${name}" title="${name}" ${off}></button>`).join('')}
          </div>
          <input id="peAccentCustom" type="color" value="${escapeHTML(draft.embedColorHex || '#5865F2')}" title="Custom colour" aria-label="Custom colour" ${off}>
        </div>`;

      const delivery = editorRow('Server', `<select id="peServer" aria-label="Server" class="field-select" ${off}>${asOptions(servers, draft.serverId)}</select>`)
        + editorRow('Channel', channels.length
          ? `<select id="peChannel" class="field-select" data-channel-picker ${off}>${asOptions(channels, draft.channelId)}</select>`
          : '<div class="ub-help">No text channels found for this server.</div>')
        + editorRow('Mention roles', rolesHTML)
        + (draft.source === 'SwiftMiner'
          ? editorRow('Posts', '<div class="ub-help wiki-instructions">When SwiftMiner finds a new Drops campaign.</div>')
          : editorRow('Check every', `<div class="patchy-interval">${input('peInterval', String(draft.pollingIntervalMinutes || 15), '', 'aria-label="Check every (minutes)" type="number" min="5" max="1440"')}<span>minutes</span></div>`))
        + editorRow('Accent colour', accentHTML)
        + (draft.source === 'SwiftMiner' ? '' : toggle('peAI', draft.summarizeWithAppleIntelligence, 'Summarise with Apple Intelligence', 'Shorten long patch notes before posting.'));

      const statusRow = (icon, label, value, full) => `<div class="ub-editor-stat"><i class="lucide" data-lucide="${icon}"></i><span>${label}</span><strong title="${escapeHTML(full || '')}">${escapeHTML(value)}</strong></div>`;
      const status = isNew ? '' : editorSection('activity', 'Status', `
        <div class="ub-editor-stats">
          ${statusRow('refresh-cw', 'Last check', relativeTime(draft.lastCheckedAt) || 'Never', formatTime(draft.lastCheckedAt))}
          ${statusRow('send', 'Last post', relativeTime(draft.lastRunAt) || 'Never', formatTime(draft.lastRunAt))}
          ${statusRow('file-text', 'Latest result', draft.lastStatus || 'Never checked')}
        </div>`);

      // New targets chose their source in step one; editing can still switch it.
      const sourceSection = isNew
        ? (sourceFields ? editorSection('radar', 'Source', sourceFields) : '')
        : editorSection('radar', 'Source', editorRow('Watch', `<select id="peSource" aria-label="Watch" class="field-select" ${off}>${sourceOptions}</select>`) + sourceFields);

      const duplicate = isNew ? '' : patchyDuplicateReason(draft);
      root.innerHTML = `
        ${duplicate ? `<div class="ac-note patchy-dup-note"><i class="lucide" data-lucide="triangle-alert"></i> ${escapeHTML(duplicate)}</div>` : ''}
        ${sourceSection}
        ${editorSection('send', 'Delivery', delivery)}
        ${status}
      `;

      ['peSource', 'peGithubUpdates', 'peGithubMode', 'peServer', 'peSwiftMinerGamePick'].forEach(id => document.getElementById(id)?.addEventListener('change', rerender));
      const colours = root.querySelector('#peColours');
      const custom = root.querySelector('#peAccentCustom');
      if (colours) {
        const select = bindRadioChoices(colours, chip => {
          draft.embedColorHex = chip.dataset.color;
          custom.value = draft.embedColorHex || '#5865f2';
        });
        custom.addEventListener('input', () => {
          draft.embedColorHex = custom.value;
          select([...colours.querySelectorAll('[data-color]')].find(chip => chip.dataset.color.toLowerCase() === custom.value));
        });
      }
      const gameInput = document.getElementById('peSwiftMinerGame');
      if (gameInput && !readOnly) {
        let timer;
        const showCheck = () => {
          const box = document.getElementById('peSwiftMinerCheck');
          if (!box) return;
          box.innerHTML = patchySwiftMinerCheckHTML(draft);
          box.querySelectorAll('.patchy-game-suggestion').forEach(button => button.addEventListener('click', () => {
            gameInput.value = button.dataset.game;
            checkGame(0);
          }));
          refreshIcons();
          updatePatchyEditorValidity(draft);
        };
        const checkGame = (delay = 350) => {
          SwiftBotLifecycle.cancelViewTimer('patchy', timer);
          const query = gameInput.value.trim();
          draft.swiftMinerGameName = query;
          showCheck();
          if (query.length < 2 || draft.swiftMinerCheck?.query === query) return;
          timer = SwiftBotLifecycle.setViewTimeout('patchy', async () => {
            if (!gameInput.isConnected) return;
            let check;
            try {
              const response = await SwiftBotAPI.request(`/api/patchy/swiftminer/games?q=${encodeURIComponent(query)}`);
              const body = await response.json().catch(() => ({}));
              check = response.ok
                ? { query, state: 'ok', games: body.games || [] }
                : { query, state: 'error', message: body.message || `request failed (${response.status})`, games: [] };
            } catch (error) {
              check = { query, state: 'error', message: error.message || 'request failed', games: [] };
            }
            // A newer keystroke owns the result now.
            if (!gameInput.isConnected || (draft.swiftMinerGameName || '').trim() !== query) return;
            draft.swiftMinerCheck = check;
            showCheck();
          }, delay);
        };
        gameInput.addEventListener('input', () => checkGame());
        checkGame(0);
      }
      root.addEventListener('input', () => updatePatchyEditorValidity(draft));
      root.addEventListener('change', () => updatePatchyEditorValidity(draft));
      updatePatchyEditorValidity(draft);
      refreshIcons();
    }

    // Pulls every field currently in the editor back into `draft`; fields not
    // shown for this source are absent and keep their existing value.
    function readPatchyEditorInto(draft) {
      const el = (id) => document.getElementById(id);
      const text = (id, key) => { if (el(id)) draft[key] = el(id).value.trim(); };
      const check = (id, key) => { if (el(id)) draft[key] = el(id).checked; };

      if (el('peSource')) draft.source = el('peSource').value;
      text('peSteamApp', 'steamAppID');
      check('peSteamIcon', 'useSteamIcon');
      if (el('peAppleProduct')) draft.appleProduct = el('peAppleProduct').value;
      check('peAppleBetas', 'appleIncludeBetas');
      text('peGithubRepo', 'githubRepo');
      if (el('peGithubMode')) draft.githubBranchMode = el('peGithubMode').value;
      text('peGithubBranch', 'githubBranch');
      if (el('peGithubUpdates')) draft.githubWatchAllCommits = el('peGithubUpdates').value === 'commits';
      if (el('peSwiftMinerGamePick')) {
        draft.swiftMinerCustomGame = !el('peSwiftMinerGamePick').value;
        if (!draft.swiftMinerCustomGame) draft.swiftMinerGameName = el('peSwiftMinerGamePick').value;
        else if (!el('peSwiftMinerGame')) draft.swiftMinerGameName = '';
      }
      if (draft.swiftMinerCustomGame !== false) text('peSwiftMinerGame', 'swiftMinerGameName');

      const serverChanged = el('peServer') && draft.serverId !== el('peServer').value;
      if (el('peServer')) {
        draft.serverId = el('peServer').value;
        if (serverChanged) {
          // Channels and roles belong to a server; reset them when it changes.
          draft.channelId = textChannelsForServer(draft.serverId)[0]?.id || '';
          draft.roleIDs = [];
        }
      }
      if (el('peChannel') && textChannelsForServer(draft.serverId).some(c => c.id === el('peChannel').value)) {
        draft.channelId = el('peChannel').value;
      }
      if (!serverChanged && el('peRoles')) {
        draft.roleIDs = [...el('peRoles').selectedOptions].map(option => option.value);
      }
      if (el('peInterval')) {
        const minutes = parseInt(el('peInterval').value, 10);
        draft.pollingIntervalMinutes = Number.isFinite(minutes) ? Math.min(1440, Math.max(5, minutes)) : 15;
      }
      check('peAI', 'summarizeWithAppleIntelligence');
      if (el('peAccentCustom') && el('peAccentCustom').value.toLowerCase() !== (draft.embedColorHex || '#5865f2').toLowerCase()) {
        draft.embedColorHex = el('peAccentCustom').value;
      }
    }
