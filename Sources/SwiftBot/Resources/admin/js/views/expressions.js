// Expressions Library view module:
// Emojis & Soundboard destinations, each with On server | Vault | Collections,
// deterministic bidirectional Swap drawer, bulk actions, audio waveform previews,
// local media editing, member submissions, packs, and optional on-demand on-device AI naming.

(function () {
  let data = null;
  let destination = 'emojis'; // 'emojis' | 'soundboard'
  let subTab = 'server';      // 'server' | 'vault' | 'collections' | 'submissions'
  let selectedGuildID = '';
  let searchQuery = '';
  let filterMode = 'all';     // 'all' | 'unused' | 'favourites' | 'protected' | 'static' | 'animated' | 'unbacked'
  let sortMode = 'most_used';
  let activeCollectionID = '';
  let showSwiftBotManaged = false;
  let selectedIDs = new Set();
  let swapState = null;       // { direction: 'out'|'in', kind: 'emoji'|'sound', anchorID: string, selectedCandidateID: string, showAll: boolean, search: string }

  function isSwiftBotOwned(item) {
    if (!item) return false;
    return Boolean(item.isBotManaged || String(item.name || '').toLowerCase().startsWith('swiftbot_'));
  }
  let activeAudio = null;
  let playingSoundID = null;

  function stopAudio() {
    if (activeAudio) {
      try { activeAudio.pause(); activeAudio.src = ''; } catch {}
      activeAudio = null;
    }
    playingSoundID = null;
  }

  function updatePlayingUI() {
    document.querySelectorAll('[data-expr-play]').forEach((btn) => {
      const playing = btn.dataset.exprPlay === playingSoundID;
      btn.classList.toggle('is-playing', playing);
      btn.setAttribute('aria-label', playing ? 'Stop preview' : 'Play preview');
      btn.innerHTML = `<i class="lucide" data-lucide="${playing ? 'square' : 'play'}"></i>`;
      btn.closest('.expr-row')?.classList.toggle('is-playing', playing);
    });
    if (typeof refreshIcons === 'function') refreshIcons();
  }

  function togglePlayAudio(id, url, volume, onError) {
    if (playingSoundID === id) { stopAudio(); updatePlayingUI(); return; }
    if (!url) return;
    stopAudio();
    const audio = new Audio(url);
    audio.volume = Math.min(1, Math.max(0, Number(volume ?? 1)));
    activeAudio = audio;
    playingSoundID = id;
    updatePlayingUI();
    const finish = () => { if (activeAudio === audio) { stopAudio(); updatePlayingUI(); } };
    audio.addEventListener('ended', finish);
    const failed = () => {
      if (activeAudio !== audio) return;
      if (onError) onError();
      else setMessage('Preview unavailable. Refresh and try again.', 'error');
      finish();
    };
    audio.addEventListener('error', failed);
    audio.play().catch(failed);
  }

  function formatBytesCompact(bytes) {
    const n = Number(bytes) || 0;
    if (n >= 1024 * 1024) return `${(n / (1024 * 1024)).toFixed(1)} MB`;
    if (n >= 1024) return `${Math.round(n / 1024)} KB`;
    return `${n} B`;
  }

  function formatDuration(seconds) {
    if (typeof seconds !== 'number' || !Number.isFinite(seconds) || seconds <= 0) return '—';
    return `${seconds.toFixed(1)}s`;
  }

  function formatLastUsed(iso) {
    if (!iso) return 'Never used';
    return typeof relativeTime === 'function' ? `Last used ${relativeTime(iso)}` : 'Recently used';
  }

  function renderWaveform(peaks) {
    const bars = Array.isArray(peaks) && peaks.length ? peaks.slice(0, 18) : [0.2, 0.45, 0.7, 0.9, 0.6, 0.8, 0.5, 0.65, 0.4, 0.3, 0.5, 0.35, 0.25, 0.2];
    return `<span class="expr-waveform" aria-hidden="true">${bars.map(p => `<span class="expr-wave-bar" style="height:${Math.max(18, Math.round(Number(p) * 100))}%"></span>`).join('')}</span>`;
  }

  function changeLibrary(tab, collection = activeCollectionID, filter = 'all') {
    stopDiscovery();
    if (tab !== 'discover') discovery = null;
    subTab = tab;
    activeCollectionID = tab === 'collections' ? '' : collection;
    filterMode = filter;
    searchQuery = '';
    selectedIDs.clear();
    swapState = null;
    stopAudio();
    renderExpressionsView();
  }

  async function loadExpressions(guildID) {
    const query = guildID ? `?guildId=${encodeURIComponent(guildID)}` : '';
    const json = await SwiftBotAPI.getJSON(`/api/expressions${query}`, { channel: 'expressions', timeoutMs: 30000 });
    if (!json) throw new Error('Empty Expressions response');
    if (selectedGuildID !== (json.selectedGuildID || '')) {
      if (discovery?.anchor) { stopDiscovery(); discovery = null; subTab = 'server'; }
      swapState = null;
      selectedIDs.clear();
      activeCollectionID = '';
    }
    data = json;
    selectedGuildID = json.selectedGuildID || '';
    return data;
  }

  async function runAction(payload, successLabel = 'Saved', inline = false) {
    try {
      await postJSON('/api/expressions/action', payload);
      if (typeof showSaveStatus === 'function') showSaveStatus('saved', successLabel);
      // A failed reread must never invite resubmission of an accepted write.
      if (payload.guildID !== selectedGuildID) return true;
      if (payload.action === 'bulkAction') payload.itemIDs.forEach(id => selectedIDs.delete(id));
      try {
        await loadExpressions(selectedGuildID);
        readNotice(document.getElementById('expressionsWorkspace'));
      } catch (error) {
        if (error.stale) return true;
        readNotice(document.getElementById('expressionsWorkspace'), 'Expressions', { stale: true, retry: refreshExpressions });
        setMessage('Saved. Refresh Expressions to see the latest data.', 'error');
      }
      if (currentView === 'expressions') renderExpressionsView();
      return true;
    } catch (err) {
      if (inline) throw err;
      const message = requestErrorBody(err)?.error || 'That didn’t work.';
      if (typeof setMessage === 'function') setMessage(message, 'error');
      return false;
    }
  }

  function nameTokens(name) {
    const stop = new Set(['the', 'and', 'gif', 'img', 'image', 'sound', 'clip', 'emoji', 'swiftbot']);
    return new Set(String(name || '').toLowerCase().split(/[^a-z0-9]+/).filter(t => t.length >= 3 && !stop.has(t)));
  }

  // Deterministic client-side swap ranker mirroring ExpressionIntelligence on the server.
  function computeSwapCandidates(state) {
    if (!data || !state) return [];
    const isEmoji = state.kind === 'emoji';
    const liveList = isEmoji ? (data.emojis || []) : (data.sounds || []);
    const vaultList = (data.vault || []).filter(v => v.kind === state.kind && !v.isOnServer);

    if (state.direction === 'in') {
      const incoming = (data.vault || []).find(v => v.id === state.anchorID);
      if (!incoming) return [];
      const inTokens = nameTokens(incoming.name);
      const inCols = new Set(incoming.collectionIDs || []);
      const eligible = liveList.filter(item => {
        if (item.managed || item.isProtected || isSwiftBotOwned(item)) return false;
        if (isEmoji && !!item.animated !== !!incoming.animated) return false;
        return true;
      });
      return eligible.map(item => {
        let score = 0;
        let reason = '';
        if ((item.uses30d || 0) === 0 && (item.totalUses || 0) === 0) {
          score += 100; reason = 'Never used on this server';
        } else if ((item.uses30d || 0) === 0 && (item.uses60d || 0) === 0) {
          score += 85; reason = 'Not used in the last 60 days';
        } else if ((item.uses30d || 0) === 0) {
          score += 75; reason = 'Not used in the last 30 days';
        } else if (item.uses30d <= 2) {
          score += 45; reason = `Low activity · ${formatLastUsed(item.lastUsedAt)}`;
        } else {
          score += Math.max(0, 30 - Math.min(30, item.uses30d));
          reason = `${item.uses30d} uses in the last 30 days`;
        }
        if (item.isFavourite) score -= 40;
        if (item.isBackedUp) score += 5;
        if ([...nameTokens(item.name)].some(t => inTokens.has(t))) score += 10;
        if ((item.collectionIDs || []).some(c => inCols.has(c))) score += 6;
        if (isEmoji && item.animated && (item.uses30d || 0) === 0) reason = 'Unused animated emoji';
        return { item, score, reason };
      }).sort((a, b) => (b.score - a.score) || ((a.item.uses30d || 0) - (b.item.uses30d || 0)) || a.item.name.localeCompare(b.item.name));
    } else {
      const outgoing = liveList.find(x => x.id === state.anchorID);
      if (!outgoing) return [];
      const outTokens = nameTokens(outgoing.name);
      const outCols = new Set(outgoing.collectionIDs || []);
      const eligible = vaultList.filter(v => !isEmoji || !!v.animated === !!outgoing.animated);
      return eligible.map(item => {
        let score = 0;
        let reason = '';
        if (item.isFavourite) { score += 45; reason = 'Marked as favourite'; }
        if ((item.totalUses || 0) >= 20) {
          score += 40 + Math.min(30, Math.floor(item.totalUses / 5));
          reason = isEmoji ? 'Previously popular on this server' : 'Frequently played before being archived';
        } else if ((item.totalUses || 0) > 0) {
          score += 20 + item.totalUses;
          if (!reason) reason = `Used ${item.totalUses} times previously`;
        }
        if ([...nameTokens(item.name)].some(t => outTokens.has(t))) {
          score += 18;
          if (!reason) reason = `Similar to ${outgoing.name}`;
        }
        if ((item.collectionIDs || []).some(c => outCols.has(c))) {
          score += 12;
          if (!reason) reason = 'From the same collection';
        }
        if (!reason) reason = isEmoji ? (item.animated ? 'Suitable replacement for an animated emoji' : 'Ready in Vault') : 'Ready in Vault';
        return { item, score, reason };
      }).sort((a, b) => (b.score - a.score) || ((b.item.totalUses || 0) - (a.item.totalUses || 0)) || a.item.name.localeCompare(b.item.name));
    }
  }

  function reviewReplacement(kind, anchor, savedID) {
    const saved = data?.vault?.find(v => v.kind === kind && v.id === savedID && !v.isOnServer);
    if (saved && !anchor) return openSwapModal('in', kind, saved.id);
    if (saved && anchor) {
      const state = { direction: 'out', kind, anchorID: anchor.id, selectedCandidateID: saved.id, showAll: true, search: '' };
      if (computeSwapCandidates(state).some(c => c.item.id === saved.id)) {
        stopAudio();
        swapState = state;
        renderSwapModal();
        byID('modalBody').querySelector('.is-picked')?.scrollIntoView({ block: 'nearest' });
        return;
      }
    }
    setMessage('Check the Vault for a compatible item that is not already on this server.', 'error');
  }

  function openSwapModal(direction, kind, anchorID) {
    stopAudio();
    swapState = { direction, kind, anchorID, selectedCandidateID: '', showAll: false, search: '' };
    const candidates = computeSwapCandidates(swapState);
    if (candidates.length) swapState.selectedCandidateID = candidates[0].item.id;
    renderSwapModal();
  }

  function renderSwapModal(restoreSearchFocus = false) {
    if (!swapState || !data) return;
    const isEmoji = swapState.kind === 'emoji';
    const liveList = isEmoji ? (data.emojis || []) : (data.sounds || []);
    const vaultList = (data.vault || []).filter(v => v.kind === swapState.kind);
    const anchor = swapState.direction === 'in'
      ? vaultList.find(v => v.id === swapState.anchorID)
      : liveList.find(x => x.id === swapState.anchorID);
    if (!anchor) return;

    const readOnly = !!data.isFailoverManagedNode || !selectedGuildID || currentUser?.role === 'viewer';
    const swapGuildID = selectedGuildID;
    const currentServerName = (data.servers || []).find(s => s.id === selectedGuildID)?.name || 'this server';
    const allCandidates = computeSwapCandidates(swapState);
    const q = (swapState.search || '').trim().toLowerCase();
    const filteredCandidates = q
      ? allCandidates.filter(c => String(c.item.name || '').toLowerCase().includes(q) || String(c.reason || '').toLowerCase().includes(q))
      : allCandidates;
    // Clearing a filter must not collapse the checked replacement out of the list.
    if (!q && filteredCandidates.findIndex(c => c.item.id === swapState.selectedCandidateID) >= 3) swapState.showAll = true;
    const visibleCandidates = (q || swapState.showAll) ? filteredCandidates : filteredCandidates.slice(0, 3);
    const hiddenCount = Math.max(0, filteredCandidates.length - visibleCandidates.length);
    if (filteredCandidates.length && !filteredCandidates.some(c => c.item.id === swapState.selectedCandidateID)) {
      swapState.selectedCandidateID = filteredCandidates[0].item.id;
    } else if (!filteredCandidates.length) {
      swapState.selectedCandidateID = '';
    }
    const noun = isEmoji ? 'emoji' : 'soundboard clip';
    const anchorIsBot = swapState.direction === 'out' && isSwiftBotOwned(anchor);

    const anchorThumb = isEmoji
      ? `<span class="expr-thumb"><img src="${escapeHTML(anchor.mediaURL || anchor.imageURL)}" alt=""></span>`
      : `<button class="icon-btn expr-play-btn${playingSoundID === anchor.id ? ' is-playing' : ''}" type="button" data-expr-play="${escapeHTML(anchor.id)}" data-expr-url="${escapeHTML(anchor.mediaURL || anchor.audioURL || '')}" data-expr-vol="${anchor.volume ?? 1}" ${(anchor.mediaURL || anchor.audioURL) ? '' : 'disabled'}><i class="lucide" data-lucide="${playingSoundID === anchor.id ? 'square' : 'play'}"></i></button>`;
    const anchorMeta = isEmoji
      ? `${anchor.animated ? 'Animated' : 'Static'}${anchor.byteCount ? ` · ${formatBytesCompact(anchor.byteCount)}` : ''}`
      : `${formatDuration(anchor.durationSeconds)} · ${Math.round(Number(anchor.volume ?? 1) * 100)}%`;

    const summary = candidate => {
      if (!candidate) return '';
      const [original, replacement] = swapState.direction === 'in' ? [candidate, anchor] : [anchor, candidate];
      return `Replace ${original.name} with ${replacement.name}`;
    };
    const outgoing = swapState.direction === 'out' && !readOnly;
    const bodyHTML = `
      <div class="expr-swap-modal-body">
        <p class="ub-help is-flush">${swapState.direction === 'in'
          ? `Add this ${noun} to <strong>${escapeHTML(currentServerName)}</strong> by swapping with an existing one.`
          : `Choose a replacement for this ${noun} on ${escapeHTML(currentServerName)}.`}</p>

        ${anchorIsBot ? `
        <div class="expr-swap-warn">
          <i class="lucide" data-lucide="triangle-alert"></i>
          <div>
            <strong>SwiftBot-managed emoji</strong>
            This emoji was added by SwiftBot (such as a Game Tracker rank badge). Swapping it out may cause SwiftBot posts to fall back to plain text until reinstalled.
          </div>
        </div>` : ''}

        <div>
          <div class="expr-drawer-section-label"><span>${swapState.direction === 'in' ? 'Adding to server' : 'Moving to Vault'}</span></div>
          <div class="expr-swap-anchor">
            ${anchorThumb}
            <div class="expr-swap-opt-text">
              <span class="expr-swap-opt-name">${isEmoji ? `:${escapeHTML(anchor.name)}:` : escapeHTML(anchor.name)}</span>
              <span class="expr-swap-opt-reason">${escapeHTML(anchorMeta)}</span>
            </div>
          </div>
        </div>

        ${outgoing ? `<div class="expr-bulk-actions">
          <button type="button" class="secondary-action" id="exprSwapUpload">Upload file</button>
          ${data.providers?.some(p => p.kind === swapState.kind) ? '<button type="button" class="secondary-action" id="exprSwapDiscover">Discover</button>' : ''}
        </div>` : ''}
        <div class="expr-swap-divider"><i class="lucide" data-lucide="arrow-up-down"></i></div>

        <div>
          <div class="expr-drawer-section-label">
            <span>${q ? `Matching ${swapState.direction === 'in' ? 'active' : 'Vault'} items (${filteredCandidates.length})` : 'Suggested swaps'}</span>
            <span>${swapState.direction === 'in' ? 'Sorted by least used' : 'Sorted by best fit'}</span>
          </div>
          <input id="exprSwapSearch" class="field-input" type="search" value="${escapeHTML(swapState.search || '')}" placeholder="${swapState.direction === 'in' ? 'Search active server items…' : 'Search Vault archive…'}" aria-label="Search swap candidates">
          ${filteredCandidates.length ? `
            <div class="expr-swap-list">
              ${visibleCandidates.map((c, idx) => {
                const picked = swapState.selectedCandidateID === c.item.id;
                const thumb = isEmoji
                  ? `<span class="expr-thumb"><img src="${escapeHTML(c.item.mediaURL || c.item.imageURL)}" alt=""></span>`
                  : `<button class="icon-btn expr-play-btn${playingSoundID === c.item.id ? ' is-playing' : ''}" type="button" data-expr-play="${escapeHTML(c.item.id)}" data-expr-url="${escapeHTML(c.item.mediaURL || c.item.audioURL || '')}" data-expr-vol="${c.item.volume ?? 1}" ${(c.item.mediaURL || c.item.audioURL) ? '' : 'disabled'}><i class="lucide" data-lucide="${playingSoundID === c.item.id ? 'square' : 'play'}"></i></button>`;
                return `
                  <label class="expr-swap-option${picked ? ' is-picked' : ''}">
                    <input type="radio" name="exprSwapChoice" value="${escapeHTML(c.item.id)}"${picked ? ' checked' : ''}>
                    ${thumb}
                    <span class="expr-swap-opt-text">
                      <span class="expr-swap-opt-name">${isEmoji ? `:${escapeHTML(c.item.name)}:` : escapeHTML(c.item.name)}</span>
                      <span class="expr-swap-opt-reason">${escapeHTML(c.reason)}</span>
                    </span>
                    ${!q && idx === 0 ? '<span class="badge is-accent">Best match</span>' : ''}
                  </label>`;
              }).join('')}
            </div>
            ${hiddenCount > 0 ? `<button id="exprSwapShowAll" class="expr-rename-hint" type="button">Other options (${hiddenCount} more) <i class="lucide" data-lucide="chevron-right" aria-hidden="true"></i></button>` : ''}
          ` : `<div class="ub-empty expr-swap-empty"><div class="ub-empty-sub">${q ? 'No matching items found.' : `No compatible ${isEmoji ? (anchor.animated ? 'animated ' : 'static ') : ''}${noun}s available to swap.`}</div></div>`}
        </div>

        <div class="expr-swap-safe">
          <i class="lucide" data-lucide="shield-check"></i>
          <div>
            <strong id="exprSwapSummary">${escapeHTML(summary(visibleCandidates.find(c => c.item.id === swapState.selectedCandidateID)?.item))}</strong>
            SwiftBot backs up the original ${noun} to the Vault before removal. Discord assigns a new ID.
          </div>
        </div>
      </div>`;

    const footerHTML = `
      <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
      <button id="exprSwapConfirm" class="primary-action" type="button" ${readOnly || !swapState.selectedCandidateID ? 'disabled' : ''}><i class="lucide" data-lucide="arrow-left-right"></i> Swap &amp; Add</button>`;

    showModal('Swap Expression', bodyHTML, footerHTML);
    modalDismissHandler = () => { stopAudio(); updatePlayingUI(); };
    refreshIcons();

    const overlay = document.getElementById('modalOverlay');
    const swapKind = swapState.kind;
    byID('exprSwapUpload')?.addEventListener('click', () => { hideModal(); openUpload(swapKind, { replacement: anchor }); });
    byID('exprSwapDiscover')?.addEventListener('click', () => { hideModal(); startDiscovery(anchor); byID('exprDiscoverQuery')?.focus(); });
    const searchInput = overlay?.querySelector('#exprSwapSearch');
    if (restoreSearchFocus && searchInput) {
      searchInput.focus();
      searchInput.setSelectionRange(searchInput.value.length, searchInput.value.length);
    }
    searchInput?.addEventListener('input', (e) => {
      if (!swapState) return;
      swapState.search = e.currentTarget.value;
      renderSwapModal(true);
    });
    overlay?.querySelector('#exprSwapShowAll')?.addEventListener('click', () => {
      if (swapState) { swapState.showAll = true; renderSwapModal(); }
    });
    overlay?.querySelectorAll('input[name="exprSwapChoice"]').forEach(r => r.addEventListener('change', () => {
      if (!swapState || !r.checked) return;
      swapState.selectedCandidateID = r.value;
      overlay.querySelectorAll('.expr-swap-option').forEach(option => option.classList.toggle('is-picked', option.contains(r)));
      byID('exprSwapSummary').textContent = summary(visibleCandidates.find(c => c.item.id === r.value)?.item);
    }));
    overlay?.querySelectorAll('[data-expr-play]').forEach(btn => btn.addEventListener('click', (e) => {
      e.preventDefault();
      e.stopPropagation();
      togglePlayAudio(btn.dataset.exprPlay, btn.dataset.exprUrl, btn.dataset.exprVol);
    }));
    overlay?.querySelector('#exprSwapConfirm')?.addEventListener('click', async (e) => {
      if (!swapState || !swapState.selectedCandidateID || selectedGuildID !== swapGuildID) return;
      e.currentTarget.disabled = true;
      const outgoingID = swapState.direction === 'in' ? swapState.selectedCandidateID : swapState.anchorID;
      const targetVaultID = swapState.direction === 'in' ? swapState.anchorID : swapState.selectedCandidateID;
      const kind = swapState.kind;
      hideModal();
      swapState = null;
      await runAction({
        action: 'swapExpressions',
        guildID: selectedGuildID,
        id: 'swap',
        kind,
        outgoingID,
        targetVaultID
      }, 'Swapped');
    });
  }

  // ---- Modals ----

  function openRenameModal(kind, item, isVault) {
    const isEmoji = kind === 'emoji';
    showModal(`Rename ${isEmoji ? `:${item.name}:` : item.name}`, `
      <p class="ub-help">${isEmoji ? 'Emoji names must be 2–32 letters, numbers, or underscores.' : 'Sound names must be 2–32 characters.'}</p>
      <label class="mesh-field"><span class="field-label">Name</span>
        <input id="exprRenameInput" class="field-input" value="${escapeHTML(item.name)}" minlength="2" maxlength="32" autocomplete="off" spellcheck="false">
      </label>
      ${!isEmoji && !isVault ? `
      <label class="mesh-field expr-volume-field">
        <span class="field-label">Volume (<span id="exprVolLbl">${Math.round(Number(item.volume ?? 1) * 100)}%</span>)</span>
        <input id="exprVolInput" type="range" min="0" max="100" value="${Math.round(Number(item.volume ?? 1) * 100)}" class="expr-volume">
      </label>` : ''}`, `
      <span id="exprModalHint" class="modal-hint"></span>
      <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
      <button id="exprRenameSave" class="primary-action" type="button">Save</button>`);
    const input = document.getElementById('exprRenameInput');
    const volInput = document.getElementById('exprVolInput');
    volInput?.addEventListener('input', () => {
      const lbl = document.getElementById('exprVolLbl');
      if (lbl) lbl.textContent = `${volInput.value}%`;
    });
    input?.focus(); input?.select();
    document.getElementById('exprRenameSave')?.addEventListener('click', async (e) => {
      const nextName = (input?.value || '').trim();
      if (isEmoji ? !/^[A-Za-z0-9_]{2,32}$/.test(nextName) : (nextName.length < 2 || nextName.length > 32)) {
        document.getElementById('exprModalHint').textContent = isEmoji ? 'Use 2–32 letters, numbers, or underscores.' : 'Must be 2–32 characters.';
        return;
      }
      e.currentTarget.disabled = true;
      hideModal();
      if (isVault) {
        await runAction({ action: 'renameVaultItem', guildID: selectedGuildID, id: item.id, name: nextName }, 'Renamed');
      } else if (isEmoji) {
        await runAction({ action: 'renameEmoji', guildID: selectedGuildID, id: item.id, name: nextName }, 'Renamed');
      } else {
        const vol = Math.min(1, Math.max(0, Number(volInput?.value ?? 100) / 100));
        await runAction({ action: 'updateSound', guildID: selectedGuildID, id: item.id, name: nextName, volume: vol }, 'Saved');
      }
    });
  }

  function openCollectionsModal(kind, item, bulk = null) {
    const collections = (data?.collections || []).filter(c => !c.kind || c.kind === kind);
    const current = new Set(item?.collectionIDs || []);
    showModal(bulk ? `Add ${bulk.itemIDs.length} to collections` : `Collections for ${kind === 'emoji' ? `:${item.name}:` : item.name}`, `
      ${collections.length ? `
        <div class="expr-rename-list">
          ${collections.map(c => `
            <label class="expr-swap-option">
              <input type="checkbox" value="${escapeHTML(c.id)}"${current.has(c.id) ? ' checked' : ''}>
              <span class="expr-swap-opt-name">${escapeHTML(c.name)}</span>
            </label>`).join('')}
        </div>` : '<p class="ub-help is-leading">No collections yet. Create one below.</p>'}
      ${bulk ? '' : `<div class="page-filters-row">
        <input id="exprNewColInline" aria-label="New collection name"  class="field-input ub-flex-fill" placeholder="New collection name…" maxlength="40">
        <button id="exprAddColInline" class="secondary-action" type="button">Create</button>
      </div>`}`, `
      <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
      <button id="exprSaveCols" class="primary-action" type="button"${bulk ? ' disabled' : ''}>${bulk ? 'Add' : 'Save'}</button>`);
    const save = document.getElementById('exprSaveCols');
    const list = document.querySelector('#modalBody .expr-rename-list');
    if (bulk) list.addEventListener('change', () => { save.disabled = !list.querySelector('input:checked'); });
    document.getElementById('exprAddColInline')?.addEventListener('click', async () => {
      const val = (document.getElementById('exprNewColInline')?.value || '').trim();
      if (!val) return;
      await runAction({ action: 'createCollection', guildID: selectedGuildID, id: 'new', name: val, kind }, 'Collection created');
      openCollectionsModal(kind, item);
    });
    document.getElementById('exprSaveCols')?.addEventListener('click', async (e) => {
      const checked = Array.from(document.querySelectorAll('#modalOverlay input[type="checkbox"]:checked')).map(cb => cb.value);
      if (bulk && (!checked.length || bulk.guildID !== selectedGuildID)) return;
      e.currentTarget.disabled = true;
      hideModal();
      if (bulk) return runAction({ ...bulk, collectionIDs: checked }, 'Added to collections');
      await runAction({ action: 'setItemCollections', guildID: selectedGuildID, id: item.id, kind, collectionIDs: checked }, 'Collections updated');
    });
  }

  function openCreateCollectionModal() {
    const kind = destination === 'soundboard' ? 'sound' : 'emoji';
    showModal('New collection', `
      <p class="ub-help">Group related ${destination === 'soundboard' ? 'soundboard clips' : 'emojis'} without duplicating stored assets.</p>
      <label class="mesh-field"><span class="field-label">Collection name</span>
        <input id="exprColNameInput" class="field-input" placeholder="e.g. THE FINALS, Memes, Christmas" maxlength="40" autocomplete="off">
      </label>`, `
      <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
      <button id="exprColCreateSave" class="primary-action" type="button">Create</button>`);
    document.getElementById('exprColNameInput')?.focus();
    document.getElementById('exprColCreateSave')?.addEventListener('click', async (e) => {
      const name = (document.getElementById('exprColNameInput')?.value || '').trim();
      if (!name) return;
      e.currentTarget.disabled = true;
      hideModal();
      await runAction({ action: 'createCollection', guildID: selectedGuildID, id: 'new', name, kind }, 'Collection created');
    });
  }

  const byID = id => document.getElementById(id);
  const actionPath = '/api/expressions/action';
  const memberPath = '/api/member/expressions';
  const cancel = '<button class="secondary-action" type="button" data-action="hideModal">Cancel</button>';
  const range = (id, label, value, min, max, step = 1) =>
    editorRow(label, `<input class="expr-volume" type="range" id="${id}" min="${min}" max="${max}" step="${step}" value="${value}">`, id);
  const input = (id, label, type, extra = '') => editorRow(label,
    `<input class="field-input" id="${id}" type="${type}" ${extra}>`, id);

  async function asBase64(blob) {
    const bytes = new Uint8Array(await blob.arrayBuffer());
    let text = '';
    for (let i = 0; i < bytes.length; i += 8192) text += String.fromCharCode(...bytes.subarray(i, i + 8192));
    return btoa(text);
  }

  async function mediaFile(url, name, cancellation) {
    const timeout = AbortSignal.timeout(20000);
    const signal = cancellation ? AbortSignal.any([timeout, cancellation]) : timeout;
    const res = await SwiftBotAPI.request(url, { signal });
    if (!res.ok) throw Object.assign(new Error('Could not read the saved file.'), { status: res.status });
    const blob = await res.blob();
    return new File([blob], name, { type: blob.type });
  }

  // Keep source media local. Only the selected PCM samples leave the browser.
  async function soundDraft(file, host, item, current) {
    const offline = new OfflineAudioContext(1, 1, 48000);
    const buffer = await offline.decodeAudioData(await file.arrayBuffer());
    if (!current()) return;
    const count = buffer.length;
    const mono = new Float32Array(count);
    for (let ch = 0; ch < buffer.numberOfChannels; ch++) {
      const samples = buffer.getChannelData(ch);
      for (let i = 0; i < count; i++) mono[i] += samples[i] / buffer.numberOfChannels;
    }
    const volume = Math.round((item?.volume ?? 1) * 100);
    host.innerHTML = editorSection('audio-waveform', 'Trim sound',
      `<canvas class="expr-trim" id="exprWave" width="1000" height="140" aria-label="Drag either end of the selection or use the sliders"></canvas>
       <div class="expr-insight-head expr-playback"><button class="mini-btn" id="exprListen" type="button">Play selection</button><output id="exprTime"></output></div>`
      + range('exprFrom', 'Start', 0, 0, count - 1)
      + range('exprTo', 'End', Math.min(count, 249600), 1, count)
      + range('exprImportVol', 'Volume', volume, 0, 100)
      + input('exprImportEmoji', 'Emoji (optional)', 'text', `maxlength="20" value="${escapeHTML(item?.emojiName || '')}"`)
      + editorToggle('exprNormal', !item, 'Normalise volume', 'Set the loudest peak to 90% before applying volume.')
      + editorToggle('exprFade', false, 'Fade in and out', 'Soften both ends over 50 ms.'));
    const wave = byID('exprWave'), from = byID('exprFrom'), to = byID('exprTo'), gain = byID('exprImportVol');
    const play = byID('exprListen');
    const ctx = wave.getContext('2d');
    const peaks = new Float32Array(250);
    for (let i = 0; i < count; i++) {
      const bin = Math.floor(i * peaks.length / count);
      peaks[bin] = Math.max(peaks[bin], Math.abs(mono[i]));
    }
    let audio, source;
    function stop() {
      if (source) { source.onended = null; source.stop(); source = null; }
      play.textContent = 'Play selection';
    }
    function draw(changed) {
      stop();
      let a = +from.value, b = +to.value;
      if (changed === to) a = Math.max(b - 249600, Math.min(b - 1, a));
      else b = Math.min(a + 249600, Math.max(a + 1, b));
      from.value = a;
      to.value = b;
      const seconds = n => (n / 48000).toFixed(2) + 's';
      from.setAttribute('aria-valuetext', seconds(a));
      to.setAttribute('aria-valuetext', seconds(b));
      byID('exprTime').textContent = `${seconds(a)} – ${seconds(b)} · ${seconds(b - a)} · ${gain.value}%`;
      ctx.clearRect(0, 0, wave.width, wave.height);
      const ink = getComputedStyle(wave);
      const x = a / count * wave.width, end = b / count * wave.width;
      ctx.fillStyle = ink.color;
      ctx.globalAlpha = 0.12;
      ctx.fillRect(x, 0, end - x, wave.height);
      ctx.globalAlpha = 1;
      peaks.forEach((p, i) => {
        ctx.fillStyle = i * 4 >= x && i * 4 <= end ? ink.color : ink.getPropertyValue('--muted');
        const h = Math.max(3, Math.min(130, p * 130));
        ctx.fillRect(i * 4, (wave.height - h) / 2, 3, h);
      });
      ctx.fillStyle = ink.color;
      for (const pos of [x, end]) ctx.fillRect(Math.min(994, Math.max(0, pos - 3)), 0, 6, wave.height);
    }
    let handle;
    function drag(event) {
      const rect = wave.getBoundingClientRect();
      const value = Math.round(count * (event.clientX - rect.left) / rect.width);
      if (event.type === 'pointerdown') {
        wave.setPointerCapture(event.pointerId);
        handle = Math.abs(+from.value - value) < Math.abs(+to.value - value) ? from : to;
      }
      if (wave.hasPointerCapture(event.pointerId)) { handle.value = value; draw(handle); }
    }
    wave.onpointerdown = wave.onpointermove = drag;
    host.oninput = event => draw(event.target);
    draw();
    function selection() {
      const out = mono.slice(+from.value, +to.value);
      let peak = 0;
      for (const n of out) peak = Math.max(peak, Math.abs(n));
      const multiplier = byID('exprNormal').checked && peak > 0 ? 0.9 / peak : 1;
      const fade = byID('exprFade').checked ? Math.min(2400, out.length / 2) : 0;
      for (let i = 0; i < out.length; i++) {
        const envelope = fade ? Math.min(1, i / fade, (out.length - i - 1) / fade) : 1;
        out[i] = Math.max(-1, Math.min(1, out[i] * multiplier * envelope));
      }
      return out;
    }
    play.onclick = () => {
      if (source) return stop();
      audio ||= new AudioContext();
      const samples = selection();
      const clip = audio.createBuffer(1, samples.length, 48000);
      clip.copyToChannel(samples, 0);
      source = audio.createBufferSource();
      source.buffer = clip;
      const level = audio.createGain();
      level.gain.value = gain.value / 100;
      source.connect(level).connect(audio.destination);
      source.onended = () => { source = null; play.textContent = 'Play selection'; };
      source.start();
      play.textContent = 'Stop preview';
    };
    return {
      dispose() { stop(); audio?.close(); host.oninput = null; },
      async read() {
        const samples = selection();
        const pcm = new DataView(new ArrayBuffer(samples.length * 2));
        samples.forEach((v, i) => pcm.setInt16(i * 2, Math.round(v * 32767), true));
        return { volume: gain.value / 100, emojiName: byID('exprImportEmoji').value.trim(),
          mediaBase64: await asBase64(new Blob([pcm.buffer])) };
      }
    };
  }

  async function imageDraft(file, host, item, current) {
    const gif = (await file.slice(0, 3).text()) === 'GIF';
    if (gif && file.size > 740000) throw new Error('Choose a GIF under 740 KB for automatic optimisation.');
    const image = new Image();
    const url = URL.createObjectURL(file);
    image.src = url;
    try { await image.decode(); } finally { URL.revokeObjectURL(url); }
    if (!current()) return;
    host.innerHTML = editorSection('crop', 'Crop emoji',
      `<div class="expr-image-preview"><canvas id="exprCrop" width="128" height="128"></canvas>
        <canvas id="exprTiny" width="24" height="24"></canvas><span class="ub-help">Chat size${gif ? ' · GIF preview shows the first frame' : ''}</span></div>`
      + range('exprZoom', 'Zoom', 100, 100, 500) + range('exprX', 'Horizontal', 50, 0, 100)
      + range('exprY', 'Vertical', 50, 0, 100)
      + editorToggle('exprKey', false, 'Remove solid background', 'Make colours close to the top left pixel transparent.'));
    const canvas = byID('exprCrop'), ctx = canvas.getContext('2d', { willReadFrequently: true });
    const tiny = byID('exprTiny').getContext('2d');
    function settings() {
      return { cropX: byID('exprX').value / 100, cropY: byID('exprY').value / 100,
        zoom: byID('exprZoom').value / 100, removeBackground: byID('exprKey').checked };
    }
    function draw() {
      const { cropX, cropY, zoom, removeBackground } = settings();
      const w = image.naturalWidth, h = image.naturalHeight, size = Math.min(w, h) / zoom;
      ctx.clearRect(0, 0, 128, 128);
      ctx.drawImage(image, (w - size) * cropX, (h - size) * cropY, size, size, 0, 0, 128, 128);
      if (removeBackground) {
        const pixels = ctx.getImageData(0, 0, 128, 128);
        const d = pixels.data;
        for (let i = 0; i < d.length; i += 4) {
          if (Math.abs(d[i] - d[0]) < 32 && Math.abs(d[i+1] - d[1]) < 32 && Math.abs(d[i+2] - d[2]) < 32) d[i+3] = 0;
        }
        ctx.putImageData(pixels, 0, 0);
      }
      tiny.clearRect(0, 0, 24, 24);
      tiny.drawImage(canvas, 0, 0, 24, 24);
    }
    host.oninput = draw;
    draw();
    return {
      animated: gif,
      dispose() { host.oninput = null; },
      async read() {
        return gif ? { ...settings(), mediaBase64: await asBase64(file) }
          : { mediaBase64: canvas.toDataURL('image/png').split(',')[1] };
      }
    };
  }

  function capacityKnown(kind) {
    return !data.error && (kind !== 'sound' || data.soundboardCapacity?.available !== false);
  }

  function hasRoom(kind, animated) {
    if (!capacityKnown(kind)) return false;
    if (kind === 'sound') return data.soundboardCapacity.used < data.soundboardCapacity.limit;
    const pool = animated ? 'animated' : 'static';
    return data.emojiCapacity[pool + 'Used'] < data.emojiCapacity[pool + 'Limit'];
  }

  function openUpload(kind, { member, review, revision, files, collection, pack, refresh, discovered, replacement } = {}) {
    const guildID = member?.guildID || selectedGuildID;
    const server = (member || data).servers.find(s => s.id === guildID)?.name || 'this server';
    const sound = kind === 'sound';
    const noun = sound ? 'sound' : 'emoji';
    const publishReview = review && data.community.policy.publish;
    const existing = review || revision;
    const multiple = !existing && !member && !discovered && !replacement;
    const title = replacement ? `Replace ${replacement.name}` : discovered ? `Import ${noun}` : review ? `Review ${noun}` : revision ? 'Save a new sound version' : member ? `Submit ${noun}` : `Upload ${noun}`;
    const label = replacement ? 'Save and review swap' : review ? (publishReview ? 'Approve and publish' : 'Approve to Vault') : member ? 'Submit for review' : 'Save to Vault';
    const direct = !member && !existing && !pack && !replacement;
    stopAudio();
    updatePlayingUI();
    showModal(title,
      `<div id="exprDrop">
        ${discovered ? editorSection('globe', 'Source',
          `<p class="ub-help">${sourceCredit(discovered.source)}</p>
          <label><input type="checkbox" id="exprRights"> I have permission to edit and use this ${noun} here and will provide any required credit.</label>`) : ''}
        ${existing || pack || discovered ? '' : editorSection('upload', 'Choose or drop files',
          input('exprImportFile', sound ? 'Audio or video' : 'Image', 'file', `${multiple ? 'multiple' : ''} accept="${sound ? 'audio/*,video/*,.ogg,.m4a,.wav,.mp3' : 'image/png,image/jpeg,image/webp,image/gif,image/avif'}"`)
          + `<p class="ub-help">${sound ? 'Trim up to 5.2 seconds. Only your selection is uploaded and compressed to Ogg.' : 'Images are resized to 128 pixels. GIFs up to 740 KB are optimised to fit 256 KB.'}</p>`)}
        <div class="expr-library-head"><p class="ub-help" id="exprProgress" role="status"></p>
          <button class="mini-btn hidden" id="exprBatch" type="button">Save remaining to Vault</button></div>
        <div id="exprFields" class="hidden">${input('exprImportName', 'Name', 'text', 'maxlength="32" autocomplete="off"')}
          <div id="exprDraft"></div>
        </div>
        <p class="ub-help" id="exprDestination"></p>
      </div>`,
      `${cancel}<button id="exprSkip" class="tertiary-action hidden" type="button">Skip</button>
       <button id="exprImportSave" class="${direct ? 'secondary-action' : 'primary-action'}" type="button" disabled>${label}</button>
       ${direct ? '<button id="exprPublish" class="primary-action" type="button" disabled>Add to server</button>' : ''}
       ${discovered && !replacement ? '<button id="exprSaveSwap" class="primary-action hidden" type="button" disabled>Save and swap…</button>' : ''}`,
      { wide: true, subtitle: server });
    refreshIcons();
    const drop = byID('exprDrop'), picker = byID('exprImportFile'), host = byID('exprDraft'), progress = byID('exprProgress');
    const save = byID('exprImportSave'), add = byID('exprPublish'), skip = byID('exprSkip'), name = byID('exprImportName');
    const batch = byID('exprBatch'), saveSwap = byID('exprSaveSwap');
    let queue = [], index = 0, generation = 0, draft, closed = false, accepted = 0;
    const dispose = () => { draft?.dispose(); draft = null; };
    modalDismissHandler = () => {
      closed = true;
      dispose();
      if (accepted && !member && selectedGuildID === guildID && currentView === 'expressions') refreshExpressions();
    };
    async function load() {
      const token = ++generation;
      const current = () => token === generation && !closed && drop.isConnected;
      dispose();
      save.disabled = true;
      if (add) add.disabled = true;
      byID('editorError')?.remove();
      byID('exprFields').classList.add('hidden');
      byID('exprDestination').textContent = '';
      host.replaceChildren();
      skip.classList.toggle('hidden', index + 1 >= queue.length);
      batch.classList.add('hidden');
      const file = queue[index];
      const source = existing || pack?.[index];
      if (!file) { progress.textContent = ''; return; }
      progress.textContent = 'Preparing preview…';
      try {
        if (file.size > 64 * 1024 * 1024) throw new Error('Choose a file under 64 MB.');
        const next = await (sound ? soundDraft : imageDraft)(file, host, source, current);
        if (!current()) return;
        draft = next;
        const base = file.name.replace(/\.[^.]+$/, '');
        name.value = source?.name || (sound ? base.replace(/[_-]+/g, ' ') : base.replace(/[^a-z0-9_]+/gi, '_').toLowerCase()).slice(0, 32);
        if (discovered && name.value.length < 2) name.value = noun + '_' + discovered.source.itemID;
        if (sound && !source) {
          const icons = [['laugh|haha', '😂'], ['applause|clap', '👏'], ['cat|meow', '🐱'], ['alert|alarm', '🚨'], ['cheer|party', '🎉']];
          const suggestion = icons.find(([pattern]) => new RegExp(pattern, 'i').test(base));
          if (suggestion || discovered) byID('exprImportEmoji').value = suggestion?.[1] || '🔊';
        }
        progress.textContent = `${queue.length > 1 ? (index + 1) + ' of ' + queue.length + ' · ' : ''}${file.name} · ${formatBytesCompact(file.size)}`;
        byID('exprFields').classList.remove('hidden');
        batch.classList.toggle('hidden', index + 1 >= queue.length);
        save.disabled = false;
        if (replacement) {
          const mismatch = !sound && draft.animated !== !!replacement.animated;
          save.disabled = mismatch;
          byID('exprDestination').textContent = mismatch ? 'Choose the same animation type as the original.'
            : 'Save to Vault first. Review and confirm before changing Discord.';
        } else if (add) {
          const animated = !sound && draft.animated;
          add.disabled = !hasRoom(kind, animated);
          const canSwap = saveSwap && add.disabled && capacityKnown(kind) && (sound ? data.sounds : data.emojis)
            .some(v => !v.managed && !v.isProtected && !isSwiftBotOwned(v) && (sound || !!v.animated === animated));
          if (saveSwap) {
            add.classList.toggle('hidden', !!canSwap);
            saveSwap.classList.toggle('hidden', !canSwap);
            saveSwap.disabled = !canSwap;
          }
          byID('exprDestination').textContent = !capacityKnown(kind) ? 'Server capacity unavailable. You can still save to the Vault.'
            : canSwap ? 'No available slot. Save privately or choose which live item to replace.'
            : add.disabled ? 'No available slot. Save to Vault and swap later.'
            : `Add to ${server} and keep a Vault copy, or save privately to the Vault.`;
        } else {
          byID('exprDestination').textContent = member ? 'Eligible members can preview and vote while this awaits review.'
            : revision ? 'The previous version stays in the Vault. Live sounds stay unchanged.' : pack ? 'Review each file before adding it to the collection.' : '';
        }
        refreshIcons();
      } catch (error) {
        if (current()) progress.textContent = error.name === 'EncodingError' ? 'This browser cannot decode the file. Try another format.' : error.message;
      }
    }
    function choose(list) {
      if (list.length > (multiple ? 100 : 1)) return editorFeedback(multiple ? 'Choose up to 100 files.' : 'Choose one file at a time.');
      queue = Array.from(list);
      index = 0;
      load();
    }
    if (picker) {
      picker.onchange = () => choose(picker.files);
      drop.ondragover = e => e.preventDefault();
      drop.ondrop = e => { e.preventDefault(); if (!byID('modalBody').inert) choose(e.dataTransfer.files); };
    }
    if (files) choose(files);
    if (existing) {
      const url = review ? submissionURL(guildID, review.id) : revision.mediaURL;
      progress.textContent = 'Loading saved media…';
      mediaFile(url, existing.name).then(file => { if (!closed && drop.isConnected) choose([file]); })
        .catch(error => { progress.textContent = error.message; });
    }
    skip.onclick = () => { index++; load(); };
    batch.onclick = async () => {
      const remaining = queue.slice(index);
      const defaults = sound ? 'the first 5.2 seconds of each clip' : 'a centred square crop';
      if (await confirmDialog({ title: 'Save remaining files to Vault?',
        message: `${server} · ${remaining.length} files. Save this edit and use ${defaults} for the rest. Nothing will be published. ${remaining.map(f => f.name).join(', ')}`,
        confirmLabel: 'Save to Vault' })) submit(batch, false, true);
    };
    function submit(button, publish, all = false) {
      if (discovered && !byID('exprRights').checked) return editorFeedback('Review the source licence and confirm your rights.', byID('exprRights'));
      const clean = name.value.trim();
      if (!draft || clean.length < 2 || (!sound && !/^[a-z0-9_]{2,32}$/i.test(clean))) {
        return editorFeedback(sound ? 'Enter a name of 2–32 characters.' : 'Use 2–32 letters, numbers or underscores.', name);
      }
      const next = all ? queue.length : index + 1;
      let warning = '', replacementID;
      commitEditor(button, async () => {
        do {
          if (!draft) throw new Error('Check the file preview or skip this file.');
          const payload = { action: member ? 'submit' : review ? 'approve' : 'import', guildID, kind, name: name.value.trim(),
            discoveryID: discovered?.id, rightsConfirmed: discovered ? true : undefined,
            id: review?.id || 'import', boolValue: !!publishReview, targetVaultID: revision?.id,
            collectionIDs: collection ? [collection] : undefined, ...await draft.read() };
          if (closed || !drop.isConnected) throw new Error('Closed');
          let result;
          try {
            result = await postJSON(member ? memberPath : '/api/expressions/import', payload);
          } catch (error) {
            if (discovered && !closed && drop.isConnected && error.status === 410) {
              const retry = document.createElement('button');
              retry.type = 'button';
              retry.className = 'mini-btn';
              retry.textContent = 'Discard edit and refresh Discover';
              retry.onclick = () => { hideModal(); refreshExpressions(); };
              byID('exprDestination').replaceChildren(retry);
            }
            throw error;
          }
          replacementID = result?.savedID;
          accepted++;
          dispose();
          if ((publish || result?.publish) && !closed && drop.isConnected) {
            if (!result?.savedID) warning = 'Saved in Vault. Refresh to confirm the new file before publishing.';
            else {
              try { await postJSON(actionPath, { action: 'restoreVaultItem', guildID, id: result.savedID }); }
              catch (error) { warning = 'Saved in Vault. ' + requestErrorText(error, 'Check Discord before publishing again.'); }
            }
          }
          if (closed || !drop.isConnected || index + 1 >= next) break;
          index++;
          await load();
        } while (!closed && drop.isConnected);
      }, async () => {
        if (member) {
          if (!closed) showSaveStatus('saved', 'Submitted for review');
          return refresh();
        }
        if (selectedGuildID !== guildID || currentView !== 'expressions') return;
        if (!closed && (!review || warning)) {
          stopDiscovery();
          discovery = null;
          destination = sound ? 'soundboard' : 'emojis';
          subTab = (publish && !warning) || replacement ? 'server' : 'vault';
          filterMode = 'all'; searchQuery = ''; activeCollectionID = ''; selectedIDs.clear();
        }
        await refreshExpressions();
        if ((replacement || button === saveSwap) && !closed && selectedGuildID === guildID && currentView === 'expressions' && !document.querySelector('#modalOverlay.active')) {
          reviewReplacement(kind, replacement, replacementID);
          return;
        }
        if (warning) setMessage(warning, 'error');
        else showSaveStatus('saved', review ? 'Approved' : publish ? 'Added to server' : 'Saved to Vault');
        if (!closed && next < queue.length && !document.querySelector('#modalOverlay.active') && currentView === 'expressions' && selectedGuildID === guildID) {
          openUpload(kind, { files: queue.slice(next), collection, pack: pack?.slice(next) });
        }
      });
    }
    save.onclick = () => submit(save, false);
    if (add) add.onclick = () => submit(add, true);
    if (saveSwap) saveSwap.onclick = () => submit(saveSwap, false);
  }

  function submissionURL(guild, id) {
    return memberPath + '/media?' + new URLSearchParams({ guild, id });
  }

  function submissionRows(board, rows, member, readOnly = false) {
    if (!rows.length) return '<div class="ub-empty glass"><div class="ub-empty-title">No submissions yet</div></div>';
    return `<div class="ub-list glass">${rows.map(row => {
      const id = escapeHTML(row.id);
      const url = escapeHTML(submissionURL(board.guildID, row.id));
      const pending = row.status === 'pending';
      const preview = !pending ? '' : row.kind === 'emoji'
        ? `<span class="expr-thumb"><img loading="lazy" src="${url}" alt=""></span>`
        : `<button type="button" class="icon-btn" aria-label="Play preview" data-expr-play="${id}" data-expr-url="${url}" data-expr-vol="${row.volume ?? 1}"><i class="lucide" data-lucide="play"></i></button>`;
      const vote = !row.mine && pending ? `<button type="button" class="mini-btn" data-vote="${id}" aria-pressed="${!!row.voted}">${row.voted ? 'Remove vote' : 'Vote'}</button>` : '';
      const admin = `<button type="button" class="mini-btn" data-review="${id}">Review</button>
        <button type="button" class="mini-btn is-destructive" data-reject="${id}">Reject</button>`;
      return `<div class="ub-item expr-submission">
        ${preview}<div class="ub-item-main expr-submission-meta"><strong class="ub-item-title">${escapeHTML(row.name)}</strong>
          <div class="ub-help">${row.mine ? 'You' : escapeHTML(row.author)} · ${pending ? row.votes + ' votes' : escapeHTML(row.status)}</div></div>
        ${readOnly ? '' : member ? vote : admin}</div>`;
    }).join('')}</div>`;
  }

  function openPolicy() {
    const guildID = selectedGuildID;
    const { roles = [], policy = {} } = data.community || {};
    const ids = policy.roles || [];
    const options = [...roles, ...ids.filter(id => !roles.some(r => r.id === id)).map(id => ({ id, name: id }))];
    showModal('Submission settings', editorSection('users', 'Member access',
      editorToggle('exprEnabled', policy.enabled, 'Accept submissions', 'Eligible members can preview and vote on pending files.')
      + editorRow('Allowed roles', `<select id="exprRoles" data-role-picker multiple aria-label="Allowed roles" data-empty="All server members">
          ${options.map(r => `<option value="${escapeHTML(r.id)}" ${ids.includes(r.id) ? 'selected' : ''}>${escapeHTML(r.name)}</option>`).join('')}</select>
          <p class="ub-help">Leave empty for all members of this server.</p>`)
      + input('exprLimit', 'Per member in 24 hours', 'number', `min="1" max="20" value="${policy.dailyLimit || 3}"`)
      + editorToggle('exprAuto', policy.publish, 'Publish on approval', 'Otherwise approved files go to the Vault only.')),
      cancel + '<button id="exprPolicySave" type="button" class="primary-action">Save</button>', { wide: true });
    refreshIcons();
    byID('exprPolicySave').onclick = e => {
      const policy = { enabled: byID('exprEnabled').checked, publish: byID('exprAuto').checked,
        roles: Array.from(byID('exprRoles').selectedOptions, option => option.value), dailyLimit: +byID('exprLimit').value };
      commitEditor(e.currentTarget, () => postJSON(actionPath, { action: 'policy', id: 'settings', guildID, policy }), refreshExpressions);
    };
  }

  function memberExpressions(board, root, refresh) {
    stopAudio();
    const servers = board.servers || [];
    const guild = servers.find(s => s.id === board.guildID);
    root.innerHTML = `<section class="member-hero"><div><h1>Expressions</h1>
      <p>${board.allowed ? `Submit up to ${board.dailyLimit} files per day. An admin reviews each one.` : guild ? 'Your roles do not have access to submissions.' : 'Submissions are off for your servers.'}</p></div>
      <div class="member-controls">${servers.length ? `<select class="field-select" aria-label="Server" id="exprMemberServer">
        ${servers.map(s => `<option value="${escapeHTML(s.id)}" ${s.id === board.guildID ? 'selected' : ''}>${escapeHTML(s.name)}</option>`).join('')}</select>` : ''}
      ${board.allowed ? '<button type="button" class="primary-action" data-submit="sound">Submit sound</button><button type="button" class="secondary-action" data-submit="emoji">Submit emoji</button>' : ''}
      <button type="button" class="icon-btn" id="exprReload" aria-label="Refresh"><i class="lucide" data-lucide="refresh-cw"></i></button>
      </div></section>${board.allowed ? submissionRows(board, board.submissions, true) : ''}`;
    byID('exprReload').onclick = () => refresh();
    byID('exprMemberServer')?.addEventListener('change', e => {
      const id = e.target.value;
      e.target.value = board.guildID;
      refresh(id);
    });
    root.querySelectorAll('[data-submit]').forEach(btn => btn.onclick = () => openUpload(btn.dataset.submit, { member: board, refresh }));
    root.querySelectorAll('[data-expr-play]').forEach(btn => btn.onclick = () => togglePlayAudio(btn.dataset.exprPlay, btn.dataset.exprUrl, btn.dataset.exprVol));
    root.querySelectorAll('[data-vote]').forEach(btn => btn.onclick = async () => {
      btn.disabled = true;
      try {
        await postJSON(memberPath, { guildID: board.guildID, id: btn.dataset.vote, action: 'vote', boolValue: btn.getAttribute('aria-pressed') !== 'true' });
        if (btn.isConnected) await refresh();
      } catch (error) {
        btn.disabled = false;
        if (btn.isConnected) setMessage(requestErrorText(error), 'error');
      }
    });
    refreshIcons();
  }
  window.memberExpressions = { render: memberExpressions, stop: stopAudio };

  function openVersions(item) {
    const revisions = data.revisions || {};
    const versions = data.vault.filter(v => v.kind === 'sound' && (revisions[v.id] || v.id) === (revisions[item.id] || item.id));
    showModal('Sound versions', `<p class="ub-help">Choose a previous version to add or swap back onto the server. Every version stays in the Vault.</p>
      ${versions.map((v, i) => `<div class="expr-swap-anchor">
        <button class="icon-btn" type="button" aria-label="Play preview" data-expr-play="${escapeHTML(v.id)}" data-version="${i}"><i class="lucide" data-lucide="play"></i></button>
        <div class="expr-swap-opt-text">${escapeHTML(v.name)}<span class="ub-help">${escapeHTML(new Date(v.archivedAt).toLocaleString())} · ${formatDuration(v.durationSeconds)}</span></div>
        ${!capacityKnown('sound') ? '' : v.isOnServer ? '<span class="badge">On server</span>' : `<button class="mini-btn" type="button" data-restore-version="${i}">${versions.some(x => x.isOnServer) || !hasRoom('sound') ? 'Swap in' : 'Add to server'}</button>`}</div>`).join('')}`,
      cancel + '<button type="button" class="primary-action" id="exprRevision">Edit as new version</button>');
    modalDismissHandler = () => { stopAudio(); updatePlayingUI(); };
    byID('exprRevision').onclick = () => openUpload('sound', { revision: item });
    byID('modalBody').querySelectorAll('[data-version]').forEach(btn => btn.onclick = () => {
      const v = versions[btn.dataset.version];
      togglePlayAudio(v.id, v.mediaURL, v.volume);
    });
    byID('modalBody').querySelectorAll('[data-restore-version]').forEach(btn => btn.onclick = () => {
      const v = versions[btn.dataset.restoreVersion], live = versions.find(x => x.isOnServer);
      hideModal();
      if (live || !hasRoom('sound')) {
        openSwapModal('in', 'sound', v.id);
        const target = live && data.sounds.find(s => s.vaultID === live.id);
        if (target && computeSwapCandidates(swapState).some(c => c.item.id === target.id)) {
          swapState.selectedCandidateID = target.id;
          renderSwapModal();
        }
      } else runAction({ action: 'restoreVaultItem', guildID: selectedGuildID, id: v.id }, 'Added to server');
    });
    refreshIcons();
  }

  function consolidate(item) {
    const copies = data.vault.filter(v => v.id !== item.id && v.contentHash === item.contentHash && v.kind === item.kind &&
      v.source?.provider === item.source?.provider && v.source?.itemID === item.source?.itemID &&
      v.originalID?.startsWith('import-') && (!v.currentDiscordID || v.currentDiscordID === v.originalID) && !v.isProtected && !data.revisions?.[v.id]
      && !data.schedules?.some(job => !job.result && job.items.includes(v.id)));
    if (!copies.length) return setMessage('Other copies have different credits or are protected, linked, scheduled or versioned.', 'error');
    const payload = { action: 'consolidate', guildID: selectedGuildID, id: item.id, itemIDs: copies.map(v => v.id) };
    confirmDestructive('Consolidate duplicate files?',
      `Keep <strong>${escapeHTML(item.name)}</strong> and its settings. Merge favourites and collections, then delete ${copies.length} local copies from the shared Vault. Discord stays unchanged.<br>${copies.map(v => escapeHTML(v.name)).join(', ')}`,
      'Consolidate', () => runAction(payload, 'Duplicates consolidated', true));
  }

  function openPack(col, kind) {
    const items = data.vault.filter(v => v.kind === kind && v.collectionIDs?.includes(col.id));
    const job = data.schedules?.find(j => j.collectionID === col.id);
    const guildID = selectedGuildID;
    const server = data.servers.find(s => s.id === guildID)?.name;
    const pending = capacityKnown(kind) ? items.filter(v => !v.isOnServer) : [];
    const restricted = items.some(item => item.source);
    showModal(col.name, editorSection('folder', 'Expression pack',
      `<p class="ub-help">${items.length} saved files. Back up any live-only items first. Import a SwiftBot JSON pack to this collection.</p>
      <div class="expr-bulk-actions"><button class="mini-btn" id="exprExport" type="button" ${items.length && !restricted ? '' : 'disabled'}>Export pack</button>${restricted ? '<span class="ub-help">Provider imports cannot be redistributed in packs.</span>' : ''}</div>`
      + input('exprPackFile', 'Import pack', 'file', 'accept=".json,application/json"'))
      + editorSection('calendar', 'Publish collection',
        `<p class="ub-help">Uses the selected server, ${escapeHTML(server)}. Switch servers on the Expressions page to publish elsewhere. Existing items stay in place.</p>
        <p class="ub-help">${capacityKnown(kind) ? `${pending.length} to add · ${pending.map(v => escapeHTML(v.name)).join(', ') || 'Nothing to publish'}` : 'Refresh to verify server capacity before publishing.'}</p>
        ${job ? `<p class="ub-help">${escapeHTML(new Date(job.date * 1000).toLocaleString())} · ${escapeHTML(job.result || 'Scheduled')}
          <button class="mini-btn" type="button" id="exprUnschedule">${job.result ? 'Dismiss' : 'Cancel schedule'}</button></p>` : ''}
        ${!job && pending.length ? input('exprWhen', 'Schedule once', 'datetime-local') + '<p class="ub-help">Leave blank to publish now. Scheduled packs run when this Mac is online.</p>' : ''}`),
      cancel + `<button id="exprSendPack" type="button" class="primary-action" ${pending.length && !job ? '' : 'disabled'}>Publish now</button>`, { wide: true });
    refreshIcons();
    byID('exprExport').onclick = async e => {
      const btn = e.currentTarget;
      btn.disabled = true;
      try {
        const files = [];
        for (const v of items) {
          const file = await mediaFile(v.mediaURL, v.name);
          if (!btn.isConnected || !btn.closest('#modalOverlay.active')) return;
          files.push({ name: v.name, type: file.type, volume: v.volume, emojiName: v.emojiName, bytes: await asBase64(file) });
        }
        const link = document.createElement('a');
        link.href = URL.createObjectURL(new Blob([JSON.stringify({ format: 'swiftbot-1', kind, files })], { type: 'application/json' }));
        link.download = col.name + '.json';
        link.click();
        URL.revokeObjectURL(link.href);
      } catch (error) { if (btn.isConnected) editorFeedback(error.message); }
      finally { btn.disabled = false; }
    };
    byID('exprPackFile').onchange = async e => {
      const picker = e.currentTarget, file = picker.files[0];
      if (!file) return;
      try {
        if (file.size > 72 * 1024 * 1024) throw new Error();
        const pack = JSON.parse(await file.text());
        if (pack.format !== 'swiftbot-1' || pack.kind !== kind || !Array.isArray(pack.files) || !pack.files.length || pack.files.length > 100) throw new Error();
        const files = pack.files.map(v => {
          if (typeof v.name !== 'string' || typeof v.bytes !== 'string' || v.bytes.length > 1000000) throw new Error();
          return new File([Uint8Array.from(atob(v.bytes), ch => ch.charCodeAt(0))], v.name, { type: String(v.type) });
        });
        if (picker.closest('#modalOverlay.active')) openUpload(kind, { files, collection: col.id, pack: pack.files });
      } catch { if (picker.closest('#modalOverlay.active')) editorFeedback(`Select a SwiftBot ${kind} pack with 1–100 files.`); }
    };
    byID('exprUnschedule')?.addEventListener('click', e => commitEditor(e.currentTarget, () =>
      postJSON(actionPath, { action: 'unschedule', guildID, id: job.id }), refreshExpressions));
    const when = byID('exprWhen'), send = byID('exprSendPack');
    when?.addEventListener('change', () => { send.textContent = when.value ? 'Schedule' : 'Publish now'; });
    send.onclick = async () => {
      const date = when.value ? new Date(when.value).getTime() / 1000 : null;
      if (date && date <= Date.now() / 1000) return editorFeedback('Choose a future date.', when);
      if (!await confirmDialog({ title: date ? 'Schedule collection?' : 'Publish collection?',
        message: `${server} · ${pending.length} files${date ? ' on ' + new Date(date * 1000).toLocaleString() : ''}. Add ${pending.map(v => v.name).join(', ')}. Stop at the first unavailable slot or error.`,
        confirmLabel: send.textContent })) return;
      let warning = '';
      commitEditor(send, async () => {
        if (date) return postJSON(actionPath, { action: 'schedule', guildID, id: col.id, date, itemIDs: pending.map(v => v.id) });
        for (const [i, v] of pending.entries()) {
          if (!send.closest('#modalOverlay.active')) break;
          try { await postJSON(actionPath, { action: 'restoreVaultItem', guildID, id: v.id }); }
          catch (error) {
            if (!i) throw error;
            warning = `Added ${i} of ${pending.length}. ${requestErrorText(error)}`;
            break;
          }
        }
      }, async () => { await refreshExpressions(); if (warning) setMessage(warning, 'error'); });
    };
  }

  async function openRenameSuggestionsModal() {
    const kind = destination === 'soundboard' ? 'sound' : 'emoji';
    showModal('Review suggested renames', `
      <p class="ub-help">Analysing unclear ${kind === 'emoji' ? 'emoji' : 'soundboard'} names using <strong>${escapeHTML(data?.aiProviderLabel || 'Apple Intelligence (On-Device)')}</strong>…</p>`, `
      <button class="secondary-action" type="button" data-action="hideModal">Close</button>`);
    try {
      const res = await postJSON('/api/expressions/analyze-names', { guildID: selectedGuildID, kind });
      const suggestions = res?.suggestions || [];
      if (!suggestions.length) {
        showModal('Review suggested renames', `<p class="ub-help">All ${kind === 'emoji' ? 'emoji' : 'soundboard'} names look clear. Nothing needs renaming.</p>`,
          `<button class="primary-action" type="button" data-action="hideModal">Done</button>`);
        return;
      }
      showModal('Review suggested renames', `
        <p class="ub-help">Analysed on-device via <strong>${escapeHTML(res.aiProviderLabel || 'Apple Intelligence (On-Device)')}</strong>. Nothing is renamed without your approval.</p>
        <div class="expr-rename-list">
          ${suggestions.map((s) => `
            <div class="expr-rename-card" data-sug-id="${escapeHTML(s.targetID)}" data-sug-cur="${escapeHTML(s.currentName)}">
              <div class="expr-rename-head">
                <strong>${kind === 'emoji' ? `:${escapeHTML(s.currentName)}:` : escapeHTML(s.currentName)}</strong>
                <span class="expr-usage-sub">${escapeHTML(s.reason)}</span>
              </div>
              <div class="expr-rename-chips">
                ${(s.suggestedNames || []).map((cand, idx) => `<button type="button" class="expr-rename-pick${idx === 0 ? ' is-selected' : ''}" data-pick="${escapeHTML(cand)}">${kind === 'emoji' ? `:${escapeHTML(cand)}:` : escapeHTML(cand)}</button>`).join('')}
              </div>
              <div class="expr-rename-edit">
                <input class="field-input expr-rename-custom ub-flex-fill" value="${escapeHTML(s.suggestedNames?.[0] || '')}" maxlength="32">
                <button type="button" class="secondary-action expr-rename-dismiss">Dismiss</button>
                <button type="button" class="primary-action expr-rename-apply">Rename</button>
              </div>
            </div>`).join('')}
        </div>`, `
        <button class="secondary-action" type="button" data-action="hideModal">Close</button>`);

      document.querySelectorAll('.expr-rename-card').forEach((card) => {
        const targetID = card.dataset.sugId;
        const curName = card.dataset.sugCur;
        const customInput = card.querySelector('.expr-rename-custom');
        card.querySelectorAll('.expr-rename-pick').forEach((btn) => btn.addEventListener('click', () => {
          card.querySelectorAll('.expr-rename-pick').forEach(b => b.classList.remove('is-selected'));
          btn.classList.add('is-selected');
          if (customInput) customInput.value = btn.dataset.pick;
        }));
        card.querySelector('.expr-rename-dismiss')?.addEventListener('click', async () => {
          const dismissKey = `${kind}:${targetID}:${curName.toLowerCase()}`;
          await runAction({ action: 'dismissNameSuggestion', guildID: selectedGuildID, id: dismissKey }, 'Suggestion dismissed');
          card.remove();
        });
        card.querySelector('.expr-rename-apply')?.addEventListener('click', async (e) => {
          const nextName = (customInput?.value || '').trim();
          if (!nextName) return;
          e.currentTarget.disabled = true;
          const ok = await runAction({
            action: kind === 'emoji' ? 'renameEmoji' : 'updateSound',
            guildID: selectedGuildID,
            id: targetID,
            name: nextName
          }, 'Renamed');
          if (ok) card.remove();
        });
      });
    } catch {
      showModal('Review suggested renames', `<p class="ub-help">Could not run name analysis right now. Core expression management continues to work normally.</p>`,
        `<button class="primary-action" type="button" data-action="hideModal">Close</button>`);
    }
  }

  function openInsightsModal(insights) {
    const kind = destination === 'emojis' ? 'emoji' : 'sound';
    const pick = currentUser?.role !== 'viewer' && (data.vault || []).filter(v => v.kind === kind && !v.isOnServer && !v.isProtected && v.totalUses > 0)
      .sort((a, b) => b.totalUses - a.totalUses).map(v => ({ incoming: v, outgoing: computeSwapCandidates({ kind, direction: 'in', anchorID: v.id })[0]?.item }))
      .find(pair => pair.outgoing && !pair.outgoing.isFavourite && pair.outgoing.uses30d < pair.incoming.totalUses && pair.outgoing.uses30d < 3);
    showModal('Suggestions & insights', `
      ${pick && !data.isFailoverManagedNode ? `<div class="expr-rename-card"><strong>Suggested rotation</strong>
        <p class="ub-help">${escapeHTML(pick.outgoing.name)} had ${pick.outgoing.uses30d} uses in 30 days. ${escapeHTML(pick.incoming.name)} had ${pick.incoming.totalUses} before archiving.</p>
        <button id="exprRotate" type="button" class="mini-btn">Review swap</button></div>` : ''}
      ${insights.length ? `
        <div class="expr-rename-list">
          ${insights.map(ins => `
            <div class="expr-rename-card">
              <div class="expr-insight-head">
                <div>
                  <strong class="expr-insight-title">${escapeHTML(ins.title)}</strong>
                  <div class="expr-usage-sub expr-insight-detail">${escapeHTML(ins.detail)}</div>
                </div>
                <button class="secondary-action" type="button" data-insight-action="${escapeHTML(ins.actionType)}">${escapeHTML(ins.actionLabel)}</button>
              </div>
            </div>`).join('')}
        </div>` : '<p class="ub-help is-leading">Everything looks healthy — no suggestions right now.</p>'}`, `
      <button class="primary-action" type="button" data-action="hideModal">Done</button>`);
    byID('exprRotate')?.addEventListener('click', () => openSwapModal('in', kind, pick.incoming.id));
    document.querySelectorAll('[data-insight-action]').forEach((btn) => btn.addEventListener('click', async () => {
      const act = btn.dataset.insightAction;
      hideModal();
      if (act === 'filter_unused') { changeLibrary('server', '', 'unused'); }
      else if (act === 'open_vault') { changeLibrary('vault'); }
      else if (act === 'sync_vault') { await runAction({ action: 'syncVault', guildID: selectedGuildID, id: 'all' }, 'Vault synced'); }
      else if (act === 'review_renames') { await openRenameSuggestionsModal(); }
    }));
  }

  function confirmArchiveBotEmoji(kind, item) {
    showModal(`Move SwiftBot emoji :${item.name}: to Vault?`, `
      <div class="expr-swap-warn is-separated">
        <i class="lucide" data-lucide="triangle-alert"></i>
        <div>
          <strong>Used by SwiftBot</strong>
          This emoji was added by SwiftBot (such as a Game Tracker rank badge). Removing it from Discord may cause SwiftBot posts to fall back to plain text until you reinstall rank emojis.
        </div>
      </div>
      <p class="ub-help is-flush">A backup copy will be saved in your Vault before removing it from Discord.</p>`, `
      <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
      <button id="exprArchiveBotConfirm" class="primary-action is-destructive" type="button">Move to Vault anyway</button>`);
    refreshIcons();
    document.getElementById('exprArchiveBotConfirm')?.addEventListener('click', async (e) => {
      e.currentTarget.disabled = true;
      hideModal();
      await runAction({ action: kind === 'emoji' ? 'archiveEmoji' : 'archiveSound', guildID: selectedGuildID, id: item.id, name: item.name, animated: !!item.animated }, 'Moved to Vault');
    });
  }

  function backupSource(item) {
    return data.servers?.find(server => server.id === item.guildID)?.name || item.guildID || 'Unknown source';
  }

  function confirmDelete(kind, item, isVault) {
    const label = kind === 'emoji' ? `:${item.name}:` : `"${item.name}"`;
    const warning = !isVault && isSwiftBotOwned(item)
      ? 'SwiftBot uses this emoji. Posts may fall back to plain text until you reinstall rank emojis. ' : '';
    const effect = isVault
      ? 'This permanently removes the backup from the local Vault. Live copies on Discord stay in place.'
      : 'This removes the expression from Discord. Use Move to Vault to keep a backup first.';
    const action = isVault ? 'deleteVaultItem' : (kind === 'emoji' ? 'deleteEmoji' : 'deleteSound');
    const payload = { action, guildID: selectedGuildID, id: item.id };
    const source = isVault ? `Backup from ${escapeHTML(backupSource(item))}. ` : '';
    confirmDestructive(`Delete ${label} permanently?`, source + warning + effect, 'Delete permanently',
      () => runAction(payload, 'Deleted', true));
  }

  // ---- Filtering & Sorting ----

  function getFilteredItems(list, isEmoji) {
    const q = searchQuery.trim().toLowerCase();
    return list.filter((item) => {
      if (isEmoji && !showSwiftBotManaged && isSwiftBotOwned(item)) return false;
      if (q && ![item.name, item.creatorName, item.source?.title, item.source?.provider, item.source?.author,
        ...(item.previousNames || [])].some(value => value?.toLowerCase().includes(q))) return false;
      if (filterMode === 'unused') return (item.uses30d || 0) === 0;
      if (filterMode === 'favourites') return !!item.isFavourite;
      if (filterMode === 'protected') return !!item.isProtected;
      if (filterMode === 'unbacked') return !item.isBackedUp;
      if (isEmoji && filterMode === 'static') return !item.animated;
      if (isEmoji && filterMode === 'animated') return !!item.animated;
      return true;
    }).sort((a, b) => {
      if (sortMode === 'least_used') return ((a.uses30d || 0) - (b.uses30d || 0)) || ((a.totalUses || 0) - (b.totalUses || 0)) || a.name.localeCompare(b.name);
      if (sortMode === 'recent') {
        const ta = a.lastUsedAt ? new Date(a.lastUsedAt).getTime() : 0;
        const tb = b.lastUsedAt ? new Date(b.lastUsedAt).getTime() : 0;
        return (tb - ta) || a.name.localeCompare(b.name);
      }
      if (sortMode === 'name') return a.name.localeCompare(b.name);
      return ((b.uses30d || 0) - (a.uses30d || 0)) || ((b.totalUses || 0) - (a.totalUses || 0)) || a.name.localeCompare(b.name);
    });
  }

  async function refreshExpressions() {
    const host = document.getElementById('expressionsWorkspace');
    readNotice(host, 'Expressions');
    try {
      await loadExpressions(selectedGuildID);
      readNotice(host);
      if (currentView === 'expressions') renderExpressionsView();
    } catch (error) {
      if (!error.stale) readNotice(host, 'Expressions', { stale: !!data, retry: refreshExpressions });
    }
  }

  let discovery = null;
  let discoveryTimer, discoveryController;

  function stopDiscovery() {
    if (discoveryTimer) SwiftBotLifecycle.cancelViewTimer('expressions', discoveryTimer);
    discoveryTimer = null;
    discoveryController?.abort();
    discoveryController = null;
  }

  function sourceCredit(source) {
    if (!source) return '';
    const label = [source.provider, source.author, source.license].filter(Boolean).join(' · ');
    if (!/^https:\/\//i.test(source.page)) return escapeHTML(label);
    return `<a href="${escapeHTML(source.page)}" target="_blank" rel="noopener noreferrer" title="${escapeHTML(source.title)}">${escapeHTML(label)}</a>`;
  }

  function startDiscovery(anchor = null) {
    const saved = anchor && data.vault?.find(v => v.id === anchor.vaultID);
    const previous = saved?.previousNames?.find(n => nameTokens(n).size);
    const seed = anchor?.poorNameReason ? saved?.source?.title || previous || anchor.name : anchor?.name;
    discovery = { anchor, q: (seed || '').replace(/\.[a-z0-9]{3,4}$/i, '').replace(/[_-]+/g, ' ').trim().slice(0, 80),
      provider: '', category: '', duration: 'reaction', popular: false, all: false };
    changeLibrary('discover', '');
  }

  function discoveryProviders(kind) {
    return (data.providers || []).filter(p => discovery.all || p.kind === kind);
  }

  function relatedSearches(query, sound) {
    const groups = sound ? [
      ['laugh', 'giggle', 'chuckle', 'haha'], ['applause', 'clap', 'cheer', 'crowd'],
      ['fail', 'boo', 'sad trombone', 'wah wah'], ['surprise', 'wow', 'gasp', 'shock'],
      ['drum', 'rimshot', 'drum roll'], ['bell', 'ding', 'notification']
    ] : [
      ['happy', 'smile', 'grin'], ['laugh', 'lol', 'haha'], ['heart', 'love', 'hug'],
      ['cry', 'sad', 'tears'], ['party', 'celebrate', 'hype'], ['wow', 'shock', 'surprise']
    ];
    const text = query.trim().toLowerCase();
    if (!text) return sound ? ['Oof', 'Vine boom', 'Laugh', 'Bruh'] : [];
    const words = text.split(/[^a-z]+/);
    const group = groups.find(terms => terms.some(term => text === term || words.includes(term)));
    return (group || []).filter(term => term !== text).slice(0, 3);
  }

  function discoveryMarkup(kind) {
    const d = discovery, providers = discoveryProviders(kind);
    if (!providers.length && data.providers?.length) {
      return `<div class="ub-empty"><div class="ub-empty-title">No ${kind} providers enabled</div>
        <div class="ub-empty-sub">Switch to ${kind === 'emoji' ? 'Soundboard' : 'Emojis'} or enable another provider in Settings on this Mac.</div></div>`;
    }
    if (!providers.length) return `<div class="ub-empty"><div class="ub-empty-title">No providers enabled</div>
      <div class="ub-empty-sub">Open Settings · Integrations · Expression Providers on this Mac, then refresh Expressions.</div></div>`;
    if (d.provider && !providers.some(p => p.id === d.provider)) {
      d.provider = ''; d.category = ''; d.popular = false;
    }
    const active = providers.filter(p => !d.provider || p.id === d.provider);
    const categories = [...new Set(active.flatMap(p => p.categories))].sort();
    if (!categories.includes(d.category)) d.category = '';
    if (!active.some(p => p.capabilities.includes('popular'))) d.popular = false;
    return `<div class="page-filters-stack">
      ${d.anchor ? `<div class="expr-library-head"><strong>Replacing ${escapeHTML(d.anchor.name)}</strong>
        <div class="expr-bulk-actions">
          ${d.anchor.poorNameReason ? '<button type="button" class="mini-btn" id="exprSuggest">Suggest search</button>' : ''}
          <button type="button" class="mini-btn" id="exprEndReplacement">Cancel replacement</button>
        </div></div>` : ''}
      <div class="page-filters-row">
        <label class="search-field"><i class="lucide" data-lucide="search"></i>
          <input id="exprDiscoverQuery" type="search" maxlength="80" aria-label="Search providers" placeholder="Search providers…" value="${escapeHTML(d.q)}"></label>
        ${providers.length > 1 ? `<select id="exprProvider" class="field-select" aria-label="Provider"><option value="">All providers</option>
          ${providers.map(p => `<option value="${escapeHTML(p.id)}"${p.id === d.provider ? ' selected' : ''}>${escapeHTML(p.name)}</option>`).join('')}</select>` : ''}
        ${categories.length ? `<select id="exprCategory" class="field-select" aria-label="Category"><option value="">All categories</option>
          ${categories.map(c => `<option${c === d.category ? ' selected' : ''}>${escapeHTML(c)}</option>`).join('')}</select>` : ''}
        ${active.some(p => p.capabilities.includes('duration')) ? `<select id="exprDuration" class="field-select" aria-label="Sound duration">
          <option value="quick"${d.duration === 'quick' ? ' selected' : ''}>Up to 2s</option>
          <option value="reaction"${d.duration === 'reaction' ? ' selected' : ''}>Up to 5.2s</option>
          <option value="all"${d.duration === 'all' ? ' selected' : ''}>Up to 30s · Trim</option>
        </select>` : ''}
        ${active.some(p => p.capabilities.includes('popular')) ? `<button class="filter-chip${d.popular ? ' is-active' : ''}" id="exprPopular" type="button" aria-pressed="${d.popular}">Popular</button>` : ''}
      </div>
      <div class="expr-bulk-actions hidden" id="exprRelated"></div>
    </div>
    <div id="exprDiscoverResults" class="expr-discovery" aria-live="polite"></div>`;
  }

  function bindDiscovery(kind) {
    const d = discovery, root = byID('exprDiscoverResults'), field = byID('exprDiscoverQuery');
    stopDiscovery();
    stopAudio();
    if (!root) return;
    // A category page and a site-wide search are mutually exclusive.
    const categoryBrowse = () => discoveryProviders(kind).some(p =>
      p.capabilities.includes('browseCategories') && p.categories.includes(d.category));
    const run = (delay = 0) => {
      stopDiscovery();
      stopAudio();
      root.replaceChildren();
      const controller = discoveryController = new AbortController();
      let opening;
      const current = () => !controller.signal.aborted && root.isConnected && d === discovery;
      if (categoryBrowse() && d.q.trim()) {
        d.category = '';
        byID('exprCategory').value = '';
      }
      const providers = discoveryProviders(kind).filter(p => (!d.provider || p.id === d.provider)
        && (!d.category || p.categories.includes(d.category)) && (!d.popular || p.capabilities.includes('popular')));
      const related = byID('exprRelated');
      const terms = relatedSearches(d.q, providers.some(p => p.kind === 'sound'));
      related.classList.toggle('hidden', !terms.length);
      related.innerHTML = terms.length ? `<span class="ub-help">${d.q.trim() ? 'Related' : 'Try'}</span>`
        + terms.map(term => `<button type="button" class="mini-btn">${escapeHTML(term)}</button>`).join('') : '';
      related.querySelectorAll('button').forEach(btn => btn.onclick = () => {
        field.value = d.q = btn.textContent;
        field.focus();
        run();
      });
      if (!providers.length) root.textContent = 'No providers match these filters.';
      const groups = providers.map(provider => {
        const group = document.createElement('section');
        group.className = 'expr-discovery';
        group.innerHTML = `<div class="ub-group-head"><h2>${escapeHTML(provider.name)}</h2></div>
          <div class="ub-list glass expr-discovery-list hidden"></div><div class="expr-bulk-actions ub-help"><span class="ub-help" role="status">Loading…</span></div>`;
        if (provider.kind === 'sound') group.querySelector('.expr-discovery-list').classList.add('expr-sound-results');
        root.append(group);
        return { provider, group };
      });
      async function load({ provider, group }, page) {
        const list = group.querySelector('.expr-discovery-list'), footer = group.lastElementChild;
        const supports = action => provider.capabilities.includes(action);
        const q = d.q.trim();
        if (!supports(q ? 'search' : 'browse')) { footer.textContent = q ? 'Browsing only.' : 'Enter a search term.'; return; }
        footer.textContent = 'Loading…';
        const next = label => {
          const button = document.createElement('button');
          button.type = 'button';
          button.className = 'mini-btn';
          button.textContent = label;
          footer.append(button);
          return button;
        };
        try {
          const params = new URLSearchParams({ provider: provider.id, q, category: d.category, sort: d.popular ? 'popular' : '', page });
          if (supports('duration')) params.set('duration', d.duration);
          if (d.anchor && provider.kind === 'emoji') params.set('animated', String(!!d.anchor.animated));
          const result = await SwiftBotAPI.getJSON('/api/expressions/discover?' + params, { signal: controller.signal, timeoutMs: 20000 });
          if (!current()) return;
          footer.replaceChildren();
          const emoji = provider.kind === 'emoji';
          for (const item of result.results) {
            if (d.anchor && emoji && !!item.animated !== !!d.anchor.animated) continue;
            const media = '/api/expressions/discover/media?id=' + encodeURIComponent(item.id);
            const name = item.source.title.replace(/\.[a-z0-9]{2,5}$/i, '');
            const saved = (data.vault || []).filter(v => v.kind === provider.kind && v.source?.provider === item.source.provider && v.source.itemID === item.source.itemID);
            const duplicate = saved.find(v => !v.isOnServer && (!d.anchor || !emoji || !!v.animated === !!d.anchor.animated)) || saved[0];
            const sameName = [...(emoji ? data.emojis : data.sounds), ...(data.vault || []).filter(v => v.kind === provider.kind)].some(v => v.name.toLowerCase() === name.toLowerCase());
            const detail = [emoji ? (item.animated ? 'Animated' : 'Static') : item.duration ? formatDuration(item.duration) : 'Sound clip',
              !emoji && item.duration > 5.2 ? 'Trim required' : '',
              duplicate ? (duplicate.isOnServer ? 'On server' : 'In Vault') : sameName ? 'Name in use' : ''].filter(Boolean).join(' · ');
            const row = document.createElement('div');
            row.className = 'ub-item';
            row.innerHTML = `${!supports('preview') ? '' : emoji
              ? `<span class="expr-thumb"><img loading="lazy" src="${escapeHTML(media)}" alt=""></span>`
              : `<button type="button" class="icon-btn expr-play-btn" data-expr-play="${escapeHTML(item.id)}" aria-label="Play preview"><i class="lucide" data-lucide="play"></i></button>`}
              <div class="ub-item-main expr-submission-meta">
                <div class="expr-name-line"><span class="expr-name-text" title="${escapeHTML(name)}">${escapeHTML(name)}</span></div>
                <div class="expr-sub-line">${sourceCredit(item.source)}</div>
                <span class="ub-help">${escapeHTML(detail)}</span>
              </div>
              <div class="expr-bulk-actions">
                ${duplicate ? '<button class="mini-btn" type="button" data-discover-saved>View saved</button>' : ''}
                ${supports('importing') ? `<button class="mini-btn" type="button" data-discover-import>${d.anchor ? 'Choose' : duplicate ? 'Edit copy' : 'Import'}</button>` : ''}
              </div>`;
            row.querySelector('[data-discover-saved]')?.addEventListener('click', () => {
              if (d.anchor && !duplicate.isOnServer) {
                reviewReplacement(provider.kind, d.anchor, duplicate.id);
                return;
              }
              destination = emoji ? 'emojis' : 'soundboard';
              changeLibrary('vault', '');
              searchQuery = duplicate.name;
              renderExpressionsView();
              byID('exprSearch')?.focus();
            });
            const error = expired => {
              if (!current()) return;
              const status = row.querySelector('.ub-help');
              status.textContent = expired ? 'Result expired or disabled.' : 'Preview unavailable.';
              const retry = document.createElement('button');
              retry.type = 'button';
              retry.className = 'mini-btn';
              retry.textContent = 'Refresh results';
              retry.onclick = () => refreshExpressions();
              status.append(' ', retry);
            };
            row.querySelector('img')?.addEventListener('error', () => error(false));
            row.querySelector('[data-expr-play]')?.addEventListener('click', () => togglePlayAudio(item.id, media, 1, error));
            row.querySelector('[data-discover-import]')?.addEventListener('click', async e => {
              const button = e.currentTarget;
              opening?.abort();
              const pending = opening = new AbortController();
              button.disabled = true;
              stopAudio();
              updatePlayingUI();
              try {
                const signal = AbortSignal.any([controller.signal, pending.signal]);
                const file = await mediaFile(media, item.source.title, signal);
                if (current() && !signal.aborted && !document.querySelector('#modalOverlay.active')) {
                  openUpload(provider.kind, { files: [file], discovered: item, replacement: d.anchor });
                }
              } catch (failure) { if (current() && !pending.signal.aborted) error(failure.status === 410); }
              finally { button.disabled = false; }
            });
            list.append(row);
          }
          group.querySelector('h2').textContent = `${provider.name} · ${list.childElementCount}`;
          list.classList.toggle('hidden', !list.childElementCount);
          if (!list.childElementCount) {
            footer.innerHTML = '<div class="ub-empty"><div class="ub-empty-title">No matching results</div></div>';
            if (d.q || d.category || d.popular || d.duration !== 'reaction') next('Clear search and filters').onclick = () => startDiscoveryWithDefaults(d);
          }
          if (result.more && supports('pagination')) {
            const more = next('Load more');
            let observer;
            const disconnect = () => observer?.disconnect();
            more.onclick = () => {
              disconnect();
              controller.signal.removeEventListener('abort', disconnect);
              if (current() && more.isConnected) load({ provider, group }, page + 1);
            };
            // Keep the button for keyboard navigation and browsers without observation.
            if (!emoji && supports('separateSearch') && result.results.length && 'IntersectionObserver' in window) {
              observer = new IntersectionObserver(entries => {
                if (entries.some(entry => entry.isIntersecting) && !more.matches(':focus')) more.click();
              }, { rootMargin: '0px 0px 180px' });
              controller.signal.addEventListener('abort', disconnect, { once: true });
              observer.observe(more);
            }
          }
          refreshIcons();
        } catch (error) {
          if (!current()) return;
          footer.textContent = requestErrorText(error, 'Could not load results.');
          const retry = next('Retry');
          retry.onclick = () => load({ provider, group }, page);
          const seconds = requestErrorBody(error)?.retryAfter;
          if (error.status === 429 && Number.isInteger(seconds) && seconds > 0 && seconds <= 86400) {
            footer.firstChild.textContent = provider.name + ' request limit reached. ';
            const deadline = performance.now() + seconds * 1000;
            const tick = () => {
              if (!current()) return;
              const remaining = Math.ceil((deadline - performance.now()) / 1000);
              retry.disabled = remaining > 0;
              retry.textContent = retry.disabled ? 'Retry in ' + remaining + 's' : 'Retry';
              if (retry.disabled) timer = SwiftBotLifecycle.setViewTimeout('expressions', tick, 1000);
            };
            let timer;
            controller.signal.addEventListener('abort', () => SwiftBotLifecycle.cancelViewTimer('expressions', timer), { once: true });
            tick();
          }
        }
      }
      discoveryTimer = SwiftBotLifecycle.setViewTimeout('expressions', () => {
        discoveryTimer = null;
        if (current()) groups.forEach(entry => load(entry, 1));
      }, delay);
    };
    function startDiscoveryWithDefaults(state) {
      Object.assign(state, { q: '', category: '', duration: 'reaction', popular: false });
      renderExpressionsView();
      byID('exprDiscoverQuery')?.focus();
    }
    field.oninput = e => { if (!e.isComposing) { d.q = field.value; run(kind === 'sound' ? 650 : 350); } };
    const duration = byID('exprDuration');
    if (duration) duration.onchange = () => { d.duration = duration.value; run(); };
    const provider = byID('exprProvider'), category = byID('exprCategory'), popular = byID('exprPopular');
    if (provider) provider.onchange = () => {
      d.provider = provider.value;
      d.category = ''; d.popular = false;
      renderExpressionsView();
      byID('exprProvider')?.focus();
    };
    if (category) category.onchange = () => {
      d.category = category.value;
      if (categoryBrowse()) {
        d.q = field.value = '';
      }
      run();
    };
    if (popular) popular.onclick = () => {
      d.popular = !d.popular;
      popular.setAttribute('aria-pressed', String(d.popular));
      popular.classList.toggle('is-active', d.popular);
      run();
    };
    if (d.anchor) byID('exprEndReplacement').onclick = () => changeLibrary('server', '');
    const suggest = byID('exprSuggest');
    if (suggest) suggest.onclick = async () => {
      const before = field.value;
      suggest.disabled = true;
      try {
        const result = await postJSON('/api/expressions/analyze-names', { guildID: selectedGuildID, kind, targetID: d.anchor.id });
        const name = result.suggestions.find(s => s.targetID === d.anchor.id)?.suggestedNames?.[0];
        if (!field.isConnected || before !== field.value) return;
        if (!name) throw new Error();
        d.q = field.value = name.replace(/_/g, ' ');
        run();
      } catch { suggest.textContent = 'No suggestion available'; }
      finally { suggest.disabled = false; }
    };
    run();
  }

  // ---- Main Render ----

  function renderExpressionsView() {
    const headerActions = document.getElementById('expressionsHubActions');
    const workspace = document.getElementById('expressionsWorkspace');
    if (!workspace) return;

    if (!data) {
      workspace.className = 'expr-workspace';
      workspace.replaceChildren();
      headerActions?.replaceChildren();
      refreshExpressions();
      return;
    }

    const isEmoji = destination === 'emojis';
    const kind = isEmoji ? 'emoji' : 'sound';
    const servers = data.servers || [];
    const readOnly = !!data.isFailoverManagedNode || !selectedGuildID || currentUser?.role === 'viewer';
    const currentServerName = servers.find(s => s.id === selectedGuildID)?.name || 'this server';
    const emojis = data.emojis || [];
    const sounds = data.sounds || [];
    const liveAll = isEmoji ? emojis : sounds;
    const vaultForKind = (data.vault || []).filter(v => v.kind === kind);
    const archivedVault = vaultForKind.filter(v => !v.isOnServer);
    const collections = (data.collections || []).filter(c => !c.kind || c.kind === kind);
    const board = data.community || { submissions: [] };
    const submissions = currentUser?.role === 'viewer' ? [] : board.submissions.filter(row => row.kind === kind);
    if (subTab === 'discover' && (readOnly || !discovery)) { stopDiscovery(); subTab = 'server'; discovery = null; }
    const discovering = subTab === 'discover';
    const combinedSearch = new Set(data.providers?.map(p => p.kind)).size > 1
      && !data.providers.some(p => p.capabilities.includes('separateSearch'));
    if (discovering && discovery.all && !combinedSearch) {
      discovery.all = false;
      // Stay with the surviving provider after a host configuration change.
      const remaining = data.providers?.[0];
      if (remaining && remaining.kind !== kind) {
        destination = remaining.kind === 'emoji' ? 'emojis' : 'soundboard';
        return renderExpressionsView();
      }
    }
    const allTypes = discovering && discovery.all;
    const known = capacityKnown(kind);
    const browsing = subTab === 'vault' || (subTab === 'server' && known);
    const upload = `Upload ${kind}`;
    const insights = isEmoji ? (data.emojiInsights || []) : (data.soundInsights || []);
    const unbackedTotal = emojis.filter(e => !e.managed && !e.isBackedUp).length + sounds.filter(s => !s.isBackedUp).length;

    // Header actions: Server selector, Backup all, Refresh
    if (headerActions) {
      headerActions.innerHTML = `
        ${servers.length ? `
          <select id="exprGuildSelect" class="field-select expr-guild-select" aria-label="Discord server">
            ${servers.map(s => `<option value="${escapeHTML(s.id)}"${s.id === selectedGuildID ? ' selected' : ''}>${escapeHTML(s.name)}</option>`).join('')}
          </select>` : ''}
        ${!readOnly && selectedGuildID && known ? `<button id="exprSyncVaultBtn" class="secondary-action" type="button" title="Back up all active emojis and soundboard clips to the Vault"><i class="lucide" data-lucide="cloud-download"></i> Back up all${unbackedTotal > 0 ? ` (${unbackedTotal})` : ''}</button>` : ''}
        ${readOnly || allTypes ? '' : `<button type="button" class="primary-action" id="exprUpload"><i class="lucide" data-lucide="upload"></i> ${upload}</button>`}
        <button id="exprRefreshBtn" class="icon-btn" type="button" aria-label="Refresh" data-tooltip="Refresh" data-tooltip-pos="bottom"><i class="lucide" data-lucide="refresh-cw"></i></button>`;
      headerActions.querySelector('#exprUpload')?.addEventListener('click', () => openUpload(kind));
      headerActions.querySelector('#exprGuildSelect')?.addEventListener('change', (e) => {
        selectedGuildID = e.currentTarget.value;
        data = null;
        changeLibrary('server', '');
      });
      headerActions.querySelector('#exprSyncVaultBtn')?.addEventListener('click', async (e) => {
        const button = e.currentTarget;
        button.disabled = true;
        await runAction({ action: 'syncVault', guildID: selectedGuildID, id: 'all' }, 'Vault synced');
        button.disabled = false;
      });
      headerActions.querySelector('#exprRefreshBtn')?.addEventListener('click', async (e) => {
        e.currentTarget.disabled = true;
        const refresh = e.currentTarget;
        await refreshExpressions();
        refresh.disabled = false;
      });
    }

    // Summary Card 1: Capacity (Static & Animated separated for Emojis)
    const ec = data.emojiCapacity || { staticUsed: 0, staticLimit: 50, animatedUsed: 0, animatedLimit: 50 };
    const sc = data.soundboardCapacity || { used: 0, limit: 8 };
    const capacityCard = !capacityKnown(kind) ? `<div class="expr-summary-card glass">
      <div class="expr-summary-head">Server capacity</div>
      <div class="expr-summary-sub">Unavailable. Refresh to check slots.</div></div>` : isEmoji ? (() => {
      const sPct = ec.staticLimit ? Math.min(100, Math.round((ec.staticUsed / ec.staticLimit) * 100)) : 0;
      const aPct = ec.animatedLimit ? Math.min(100, Math.round((ec.animatedUsed / ec.animatedLimit) * 100)) : 0;
      const sAvail = Math.max(0, ec.staticLimit - ec.staticUsed);
      const aAvail = Math.max(0, ec.animatedLimit - ec.animatedUsed);
      return `
        <div class="expr-summary-card glass">
          <div class="expr-summary-head"><span class="expr-summary-head-left"><i class="lucide" data-lucide="hard-drive"></i> Server capacity</span></div>
          <div class="expr-cap-bars">
            <div class="expr-cap-row">
              <div class="expr-cap-meta"><span>Static</span><strong>${ec.staticUsed} / ${ec.staticLimit}</strong></div>
              <div class="expr-bar-track"><div class="expr-bar-fill ${sPct >= 100 ? 'is-full' : sPct >= 85 ? 'is-warn' : 'is-static'}" style="width:${sPct}%"></div></div>
            </div>
            <div class="expr-cap-row">
              <div class="expr-cap-meta"><span>Animated</span><strong>${ec.animatedUsed} / ${ec.animatedLimit}</strong></div>
              <div class="expr-bar-track"><div class="expr-bar-fill ${aPct >= 100 ? 'is-full' : aPct >= 85 ? 'is-warn' : 'is-animated'}" style="width:${aPct}%"></div></div>
            </div>
          </div>
          <div class="expr-summary-sub">${sAvail} static · ${aAvail} animated available</div>
        </div>`;
    })() : (() => {
      const pct = sc.limit ? Math.min(100, Math.round((sc.used / sc.limit) * 100)) : 0;
      const avail = Math.max(0, sc.limit - sc.used);
      return `
        <div class="expr-summary-card glass">
          <div class="expr-summary-head"><span class="expr-summary-head-left"><i class="lucide" data-lucide="volume-2"></i> Server capacity</span></div>
          <div class="expr-summary-value">${sc.used} <span class="expr-summary-unit">/ ${sc.limit}</span></div>
          <div class="expr-bar-track"><div class="expr-bar-fill ${pct >= 100 ? 'is-full' : pct >= 85 ? 'is-warn' : 'is-animated'}" style="width:${pct}%"></div></div>
          <div class="expr-summary-sub">${avail} soundboard slot${avail === 1 ? '' : 's'} available</div>
        </div>`;
    })();

    // Summary Card 2: Vault library
    const vaultBytes = vaultForKind.reduce((sum, v) => sum + (v.byteCount || 0), 0);
    const vaultCard = `
      <button type="button" class="expr-summary-card glass is-clickable" id="exprCardVault">
        <span class="expr-summary-head"><span class="expr-summary-head-left"><i class="lucide" data-lucide="layers"></i> Vault</span><i class="lucide" data-lucide="chevron-right"></i></span>
        <span class="expr-summary-value">${vaultForKind.length}</span>
        <span class="expr-summary-sub">${known ? `${archivedVault.length} archived · ` : ''}${formatBytesCompact(vaultBytes)}</span>
      </button>`;

    // Summary Card 3: Suggestions & recent activity
    const uses30d = liveAll.reduce((sum, x) => sum + (x.uses30d || 0), 0);
    const insightsCard = `
      <button type="button" class="expr-summary-card glass is-clickable" id="exprCardInsights">
        <span class="expr-summary-head"><span class="expr-summary-head-left"><i class="lucide" data-lucide="sparkles"></i> ${insights.length ? 'Suggestions' : 'Activity'}</span><i class="lucide" data-lucide="chevron-right"></i></span>
        <span class="expr-summary-value">${insights.length ? insights.length : uses30d.toLocaleString()}</span>
        <span class="expr-summary-sub">${insights.length ? uses30d.toLocaleString() + ' ' : ''}${isEmoji ? 'uses' : 'plays'} in 30 days</span>
      </button>`;

    // Contextual action chips
    const unclearCount = liveAll.filter(x => x.poorNameReason).length;
    const unusedCount = liveAll.filter(x => !x.managed && !x.isProtected && !isSwiftBotOwned(x) && (x.uses30d || 0) === 0).length;
    const inCollection = item => !activeCollectionID || item.collectionIDs?.includes(activeCollectionID);
    const sourceList = (subTab === 'vault' ? (activeCollectionID ? archivedVault : vaultForKind) : liveAll).filter(inCollection);
    const swiftBotHiddenCount = isEmoji ? sourceList.filter(isSwiftBotOwned).length : 0;
    const eligible = item => !readOnly && !item.managed;
    const selected = sourceList.filter(item => eligible(item) && selectedIDs.has(item.id));
    selectedIDs = new Set(selected.map(item => item.id));
    const filtered = getFilteredItems(sourceList, isEmoji);
    if (['server', 'vault'].includes(subTab) && playingSoundID && !filtered.some(item => item.id === playingSoundID)) stopAudio();
    const visible = filtered.filter(eligible);
    const visibleSelection = visible.filter(item => selectedIDs.has(item.id));
    const hidden = selected.length - visibleSelection.length;
    const activeColObj = collections.find(c => c.id === activeCollectionID);

    // Main table or Collections content
    let contentHTML = '';
    if (discovering) {
      contentHTML = discoveryMarkup(kind);
    } else if (!known && subTab === 'server') {
      contentHTML = `<div class="ub-empty glass"><div class="ub-empty-title">${isEmoji ? 'Expressions' : 'Soundboard'} unavailable</div><div class="ub-empty-sub">${escapeHTML(data.error || 'Could not read the soundboard. Refresh to try again. Your Vault is still available.')}</div></div>`;
    } else if (subTab === 'submissions') {
      contentHTML = `<div class="expr-library-head">
        <p class="ub-help">${board.policy?.enabled ? 'Members can submit and vote. Approval ' + (board.policy.publish ? 'publishes to Discord.' : 'saves to the Vault.') : 'Member submissions are off.'}</p>
        ${readOnly || !board.policy ? '' : '<button type="button" id="exprPolicy" class="secondary-action">Submission settings</button>'}
        </div>${submissionRows(board, submissions, false, readOnly)}`;
    } else if (subTab === 'collections') {
      const colCards = collections.map(col => {
        const members = [...liveAll, ...archivedVault].filter(x => (x.collectionIDs || []).includes(col.id));
        const thumbs = members.slice(0, 5).map(m => isEmoji
          ? `<span class="expr-collection-mini"><img src="${escapeHTML(m.imageURL || m.mediaURL)}" alt=""></span>`
          : `<span class="expr-collection-mini">${escapeHTML(m.emojiName || '🔊')}</span>`).join('');
        return `
          <div class="expr-collection-card glass">
            <div class="expr-collection-top">
              <button class="tertiary-action expr-collection-name" type="button" data-open-col="${escapeHTML(col.id)}">${escapeHTML(col.name)}</button>
              ${!readOnly ? `<button class="icon-btn mesh-forget-icon" type="button" data-del-col="${escapeHTML(col.id)}" aria-label="Delete ${escapeHTML(col.name)}" title="Delete collection"><i class="lucide" data-lucide="trash-2"></i></button>` : ''}
            </div>
            ${readOnly ? '' : `<div class="expr-pack"><button class="mini-btn" type="button" data-pack="${escapeHTML(col.id)}">Manage pack</button>
              ${data.schedules?.some(j => j.collectionID === col.id) ? '<span class="badge">Schedule</span>' : ''}</div>`}
            <div class="expr-collection-thumbs">${thumbs || '<span class="expr-usage-sub">No items yet</span>'}</div>
            <div class="expr-summary-sub">${members.length} ${isEmoji ? (members.length === 1 ? 'emoji' : 'emojis') : (members.length === 1 ? 'clip' : 'clips')}</div>
          </div>`;
      }).join('');
      contentHTML = `
        <div class="expr-library-head">
          <div class="ub-group-head"><h2>Collections · ${collections.length}</h2></div>
          ${!readOnly ? '<button id="exprNewColBtn" class="secondary-action" type="button"><i class="lucide" data-lucide="folder-plus"></i> New collection</button>' : ''}
        </div>
        ${collections.length ? `<div class="expr-collections-grid">${colCards}</div>` : `<div class="ub-empty glass"><div class="ub-empty-title">No collections yet</div><div class="ub-empty-sub">Create collections like Gaming, Memes, or Seasonal to group expressions.</div></div>`}`;
    } else {
      const isVaultTab = subTab === 'vault';
      const maxUses = Math.max(1, ...filtered.map(x => x.uses30d || 0));
      const allVisibleSelected = visible.length > 0 && visible.length === visibleSelection.length;

      const bulkBar = selectedIDs.size > 0 ? `
        <div class="expr-bulk-bar">
          <span class="expr-bulk-label">${selected.length} selected · ${hidden} hidden</span>
          ${hidden ? `<button type="button" id="exprVisibleOnly" class="mini-btn">Keep visible only (${visibleSelection.length})</button>` : ''}
          <div class="expr-bulk-actions">
            ${!isVaultTab ? `<button class="secondary-action" type="button" data-bulk="backup">Back up</button><button class="secondary-action" type="button" data-bulk="archive">Move to Vault</button>` : `<button class="secondary-action is-destructive" type="button" data-bulk="deleteVault">Delete from Vault</button>`}
            ${collections.length ? `<button class="secondary-action" type="button" data-bulk="addToCollection">Add to collection</button>` : ''}
            <button class="secondary-action" type="button" id="exprBulkClear">Clear</button>
          </div>
        </div>` : '';

      const rowsHTML = !filtered.length
        ? `<div class="ub-empty expr-list-empty"><div class="ub-empty-title">No ${isEmoji ? 'emojis' : 'soundboard clips'} ${sourceList.length ? 'match' : 'yet'}</div>
          <div class="ub-empty-sub">${sourceList.length ? `${sourceList.length} hidden by your search or filters.` : activeColObj ? 'No items in this collection for this view.' : isVaultTab ? 'Back up expressions or save an upload here.' : 'None configured on this server yet.'}</div>
          ${sourceList.length || activeColObj ? '<button type="button" id="exprResetFilters" class="mini-btn">Clear search and filters</button>' : ''}
          ${!readOnly && !sourceList.length ? `<button type="button" class="secondary-action" id="exprEmptyUpload">${upload}</button>` : ''}</div>`
        : filtered.map((item) => {
            const checked = selectedIDs.has(item.id);
            const canMutate = !readOnly && !item.managed;
            const mediaURL = item.mediaURL || item.imageURL || item.audioURL || '';
            const leading = isEmoji
              ? `<span class="expr-thumb"><img src="${escapeHTML(mediaURL)}" alt=":${escapeHTML(item.name)}:" loading="lazy"></span>`
              : `<button class="icon-btn expr-play-btn${playingSoundID === item.id ? ' is-playing' : ''}" type="button" data-expr-play="${escapeHTML(item.id)}" data-expr-url="${escapeHTML(mediaURL)}" data-expr-vol="${item.volume ?? 1}" aria-label="${playingSoundID === item.id ? 'Stop preview' : 'Play preview'}" ${mediaURL ? '' : 'disabled'}><i class="lucide" data-lucide="${playingSoundID === item.id ? 'square' : 'play'}"></i></button>`;
            const typeCol = isEmoji
              ? `<span class="badge">${item.animated ? 'Animated' : 'Static'}</span>`
              : `<div class="expr-waveform-cell">${renderWaveform(item.waveformPeaks)}<span class="expr-usage-sub">${formatDuration(item.durationSeconds)} · ${Math.round(Number(item.volume ?? 1) * 100)}%</span></div>`;
            const pct = Math.round(((item.uses30d || 0) / maxUses) * 100);
            const usageCol = `
              <div class="expr-usage-cell" role="group" aria-label="Usage in 30 days">
                <span class="expr-usage-top">${(item.uses30d || 0).toLocaleString()} ${isEmoji ? 'uses' : 'plays'}</span>
                <div class="expr-bar-track"><div class="expr-bar-fill" style="width:${(item.uses30d || 0) > 0 ? Math.max(8, pct) : 0}%"></div></div>
                <span class="expr-usage-sub">${escapeHTML(formatLastUsed(item.lastUsedAt))}</span>
              </div>`;

            // Clearly distinguish Server presence vs Backup status — never conflated.
            const serverBadge = `<span class="badge">${isVaultTab && !item.isOnServer ? 'In Vault' : 'On server'}</span>`;
            const backupBadge = isVaultTab
              ? (item.isDuplicate ? '<span class="badge is-warn"><i class="lucide" data-lucide="copy"></i> Duplicate</span>' : `<span class="badge">${formatBytesCompact(item.byteCount)}</span>`)
              : (item.isBackedUp
                  ? '<span class="badge"><i class="lucide" data-lucide="cloud-check"></i> Backed up</span>'
                  : '<span class="badge is-warn"><i class="lucide" data-lucide="cloud-off"></i> Not backed up</span>');

            const quickAction = !canMutate || !capacityKnown(kind) ? '' : (isVaultTab
              ? (item.isOnServer ? '' : hasRoom(kind, item.animated)
                ? `<button class="mini-btn" type="button" data-add-live="${escapeHTML(item.id)}">Add to server</button>`
                : `<button class="mini-btn" type="button" data-quick-swap-in="${escapeHTML(item.id)}"><i class="lucide" data-lucide="arrow-left-right"></i> Swap in</button>`)
              : `<button class="mini-btn" type="button" data-quick-swap-out="${escapeHTML(item.id)}"><i class="lucide" data-lucide="arrow-left-right"></i> Swap</button>`);

            const menuHTML = `
              <div class="action-popover" popover="auto">
                ${!isVaultTab && !item.isBackedUp ? `<button class="action-popover-item" type="button" data-act="backup" data-id="${escapeHTML(item.id)}"><i class="lucide" data-lucide="cloud-download"></i> Back up</button>` : ''}
                ${!isVaultTab ? `<button class="action-popover-item" type="button" data-act="archive" data-id="${escapeHTML(item.id)}"><i class="lucide" data-lucide="archive"></i> Move to Vault</button>` : ''}
                ${isVaultTab && !isEmoji ? `<button type="button" class="action-popover-item" data-act="versions" data-id="${escapeHTML(item.id)}">Sound versions…</button>` : ''}
                ${isVaultTab && item.isDuplicate ? `<button type="button" class="action-popover-item" data-act="merge" data-id="${escapeHTML(item.id)}">Consolidate duplicates…</button>` : ''}
                ${isVaultTab && !item.isOnServer && hasRoom(kind, item.animated) ? `<button class="action-popover-item" type="button" data-act="restore" data-id="${escapeHTML(item.id)}"><i class="lucide" data-lucide="upload"></i> Add to server</button>` : ''}
                ${capacityKnown(kind) && !(isVaultTab && item.isOnServer) ? `<button class="action-popover-item" type="button" data-act="swap" data-id="${escapeHTML(item.id)}"><i class="lucide" data-lucide="arrow-left-right"></i> Swap…</button>` : ''}
                <button class="action-popover-item" type="button" data-act="rename" data-id="${escapeHTML(item.id)}"><i class="lucide" data-lucide="pencil"></i> ${isEmoji || isVaultTab ? 'Rename…' : 'Edit name &amp; volume…'}</button>
                <div class="action-popover-sep"></div>
                <button class="action-popover-item" type="button" data-act="favourite" data-id="${escapeHTML(item.id)}"><i class="lucide" data-lucide="star"></i> ${item.isFavourite ? 'Remove favourite' : 'Favourite'}</button>
                <button class="action-popover-item" type="button" data-act="protect" data-id="${escapeHTML(item.id)}"><i class="lucide" data-lucide="shield"></i> ${item.isProtected ? 'Allow rotation' : 'Protect from rotation'}</button>
                <button class="action-popover-item" type="button" data-act="collections" data-id="${escapeHTML(item.id)}"><i class="lucide" data-lucide="folder"></i> Collections…</button>
                <a class="action-popover-item" href="/api/expressions/download?kind=${kind}&id=${encodeURIComponent(item.id)}&guildId=${encodeURIComponent(selectedGuildID)}" download><i class="lucide" data-lucide="download"></i> Download original</a>
                <div class="action-popover-sep"></div>
                <button class="action-popover-item is-danger" type="button" data-act="delete" data-id="${escapeHTML(item.id)}"><i class="lucide" data-lucide="trash-2"></i> Delete permanently</button>
              </div>`;

            return `
              <div class="expr-row${checked ? ' is-selected' : ''}${playingSoundID === item.id ? ' is-playing' : ''}">
                <input type="checkbox" class="expr-row-check"${canMutate ? '' : ' disabled'} value="${escapeHTML(item.id)}"${checked ? ' checked' : ''} aria-label="Select ${escapeHTML(item.name)}">
                <div class="expr-name-cell">
                  ${leading}
                  <div class="expr-name-stack">
                    <div class="expr-name-line">
                      ${!isEmoji && item.emojiName ? `<span class="expr-sound-emoji">${escapeHTML(item.emojiName)}</span>` : ''}
                      <span class="expr-name-text">${isEmoji ? `:${escapeHTML(item.name)}:` : escapeHTML(item.name)}</span>
                      ${isSwiftBotOwned(item) ? '<span class="badge is-accent" title="Managed by SwiftBot (e.g. Game Tracker rank badge)"><i class="lucide" data-lucide="bot"></i> SwiftBot</span>' : ''}
                      ${item.isFavourite ? '<i class="lucide expr-flag-icon is-fav" data-lucide="star" title="Favourite"></i>' : ''}
                      ${item.isProtected ? '<i class="lucide expr-flag-icon is-protected" data-lucide="shield" title="Protected from rotation"></i>' : ''}
                    </div>
                    <div class="expr-sub-line">
                      ${item.poorNameReason ? `<button class="expr-rename-hint" type="button" data-open-renames="1"><i class="lucide" data-lucide="sparkles"></i> Suggest rename</button>` : ''}
                      ${sourceCredit(item.source || vaultForKind.find(v => v.id === item.vaultID)?.source)}
                      ${item.creatorName ? `<span>by ${escapeHTML(item.creatorName)}</span>` : ''}
                    </div>
                  </div>
                </div>
                <div class="expr-type-col" role="group" aria-label="Type or audio">${typeCol}</div>
                ${usageCol}
                <div class="expr-status-cell" role="group" aria-label="Location and backup">${serverBadge}${backupBadge}</div>
                <div class="expr-row-actions">
                  ${quickAction}
                  ${canMutate ? `<div class="expr-menu-wrap"><button class="icon-btn" type="button" data-menu-toggle="${escapeHTML(item.id)}" aria-label="More actions for ${escapeHTML(item.name)}" aria-expanded="false"><i class="lucide" data-lucide="ellipsis"></i></button>${menuHTML}</div>` : ''}
                </div>
              </div>`;
          }).join('');

      const backedUpLive = liveAll.filter(x => !x.managed && x.isBackedUp).length;
      const eligibleLive = liveAll.filter(x => !x.managed).length;
      const syncedNote = data.lastSyncedAt && typeof relativeTime === 'function' ? `Last synced ${relativeTime(data.lastSyncedAt)}` : 'Auto-backup enabled';

      contentHTML = `
        <div class="page-filters-row">
          <label class="ub-help"><input type="checkbox" id="exprSelectAll"${allVisibleSelected ? ' checked' : ''}${visible.length ? '' : ' disabled'}> Select all visible (${visible.length})</label>
          <span role="status" class="ub-help">${isVaultTab ? (activeColObj ? 'Archived' : 'Vault') : 'On server'} · ${filtered.length} of ${sourceList.length} shown</span>
          ${activeColObj ? `<button type="button" class="mini-btn" data-subtab="${isVaultTab ? 'server' : 'vault'}">${isVaultTab ? 'View on server' : 'View archived'} (${(isVaultTab ? liveAll : archivedVault).filter(inCollection).length})</button>` : ''}
        </div>
        ${bulkBar}
        <div class="expr-table-card glass">
          <div class="expr-table-head">
            <span></span>
            <span>Name</span>
            <span>${isEmoji ? 'Type' : 'Audio'}</span>
            <span>Usage (30 days)</span>
            <span>Status</span>
            <span class="expr-actions-heading">Actions</span>
          </div>
          ${rowsHTML}
          <div class="expr-footer-bar">
            <span class="expr-footer-left"><i class="lucide" data-lucide="check-circle-2"></i><span>${backedUpLive} of ${eligibleLive} ${isEmoji ? 'emojis' : 'soundboard clips'} backed up · ${escapeHTML(syncedNote)}</span></span>
            ${!isEmoji ? '<span>Play counts are recorded while SwiftBot is connected to voice.</span>' : ''}
          </div>
        </div>`;
    }

    // Keep the live search node, selection and composition while filtering.
    const search = workspace.querySelector('#exprSearch');
    const filtering = search && document.activeElement === search && search.value === searchQuery && browsing;
    workspace.className = 'expr-workspace';
    if (filtering) {
      workspace.querySelector('#exprResults').innerHTML = contentHTML;
    } else {
        // Keep the mounted tablists (and the focused tab) across re-renders.
        const mountedTabs = [...workspace.querySelectorAll('[role=tablist]')];
        workspace.innerHTML = `
        <div class="expr-main">
          <div class="page-toolbar">
            <div class="segmented" role="tablist" aria-label="Expression type">
              <button type="button" class="${isEmoji && !allTypes ? 'active' : ''}" data-dest="emojis" role="tab" aria-selected="${isEmoji && !allTypes}"><i class="lucide" data-lucide="smile"></i> Emojis</button>
              <button type="button" class="${!isEmoji && !allTypes ? 'active' : ''}" data-dest="soundboard" role="tab" aria-selected="${!isEmoji && !allTypes}"><i class="lucide" data-lucide="audio-waveform"></i> Soundboard</button>
              ${discovering && !discovery.anchor && combinedSearch
                ? `<button type="button" class="${allTypes ? 'active' : ''}" data-dest="all" role="tab" aria-selected="${allTypes}">All types</button>` : ''}
            </div>
          </div>

          <div id="exprKindPanel" role="tabpanel">
          ${allTypes || (discovering && !isEmoji) ? '' : `<div class="expr-summary-grid">
            ${capacityCard}
            ${vaultCard}
            ${known ? insightsCard : ''}
          </div>`}

          <div class="page-filters-stack">
            <div class="tab-strip" role="tablist" aria-label="Library scope">
              <button type="button" class="tab-strip-btn${subTab === 'server' ? ' active' : ''}" data-subtab="server" role="tab" aria-selected="${subTab === 'server'}">On server${known ? ` (${liveAll.length})` : ''}</button>
              <button type="button" class="tab-strip-btn${subTab === 'vault' ? ' active' : ''}" data-subtab="vault" role="tab" aria-selected="${subTab === 'vault'}">Vault (${vaultForKind.length})</button>
              <button type="button" class="tab-strip-btn${subTab === 'collections' ? ' active' : ''}" data-subtab="collections" role="tab" aria-selected="${subTab === 'collections'}"><i class="lucide" data-lucide="folder"></i> Collections (${collections.length})</button>
              <button type="button" class="tab-strip-btn${subTab === 'submissions' ? ' active' : ''}" data-subtab="submissions" role="tab" aria-selected="${subTab === 'submissions'}">Submissions (${submissions.length})</button>
              ${!readOnly && data.providers ? `<button type="button" class="tab-strip-btn${discovering ? ' active' : ''}" data-subtab="discover" role="tab" aria-selected="${discovering}">Discover</button>` : ''}
            </div>
            ${browsing ? `
              <div class="page-filters-row">
                <label class="search-field"><i class="lucide" data-lucide="search"></i><input id="exprSearch" type="search" value="${escapeHTML(searchQuery)}" placeholder="Search ${isEmoji ? 'emojis' : 'sounds'}…" aria-label="Search expressions"></label>
                <select id="exprSort" class="field-select" aria-label="Sort expressions">
                  <option value="most_used"${sortMode === 'most_used' ? ' selected' : ''}>Most used</option>
                  <option value="least_used"${sortMode === 'least_used' ? ' selected' : ''}>Least used</option>
                  <option value="recent"${sortMode === 'recent' ? ' selected' : ''}>Recently used</option>
                  <option value="name"${sortMode === 'name' ? ' selected' : ''}>Name (A–Z)</option>
                </select>
                ${subTab === 'server' && unclearCount > 0 ? `<button type="button" class="secondary-action" id="exprChipRenames"><i class="lucide" data-lucide="sparkles"></i> Suggest renames <span class="filter-chip-count">${unclearCount}</span></button>` : ''}
              </div>` : ''}
          ${browsing ? `
              <div class="page-filters-row">
                ${activeColObj ? `<button type="button" class="mini-btn" id="exprClearCol" aria-label="Clear collection ${escapeHTML(activeColObj.name)}"><i class="lucide" data-lucide="folder"></i> ${escapeHTML(activeColObj.name)} <i class="lucide" data-lucide="x"></i></button>` : ''}
                ${subTab === 'server' && unusedCount > 0 ? `<button type="button" class="filter-chip${filterMode === 'unused' ? ' is-active' : ''}" data-filter-chip="unused"><i class="lucide" data-lucide="search"></i> Find unused <span class="filter-chip-count">${unusedCount}</span></button>` : ''}
                <button type="button" class="filter-chip${filterMode === 'favourites' ? ' is-active' : ''}" data-filter-chip="favourites"><i class="lucide" data-lucide="star"></i> Favourites</button>
                ${isEmoji ? `
                  <button type="button" class="filter-chip${filterMode === 'static' ? ' is-active' : ''}" data-filter-chip="static">Static</button>
                  <button type="button" class="filter-chip${filterMode === 'animated' ? ' is-active' : ''}" data-filter-chip="animated">Animated</button>
                  ${swiftBotHiddenCount > 0 ? `<button type="button" class="filter-chip${showSwiftBotManaged ? ' is-active' : ''}" id="exprToggleBotManaged"><i class="lucide" data-lucide="bot"></i> ${showSwiftBotManaged ? 'Showing SwiftBot' : 'Show SwiftBot'} <span class="filter-chip-count">${swiftBotHiddenCount}</span></button>` : ''}` : ''}
              </div>` : ''}
          </div>
          <div id="exprResults" role="tabpanel">${contentHTML}</div>
          </div>
        </div>`;

      workspace.querySelectorAll('[role=tablist]').forEach(fresh => {
        const old = mountedTabs.find(group => group.getAttribute('aria-label') === fresh.getAttribute('aria-label'));
        const oldTabs = old ? [...old.querySelectorAll('[role=tab]')] : [];
        const freshTabs = [...fresh.querySelectorAll('[role=tab]')];
        if (!old || oldTabs.length !== freshTabs.length) return;
        freshTabs.forEach((tab, i) => {
          oldTabs[i].className = tab.className;
          oldTabs[i].setAttribute('aria-selected', tab.getAttribute('aria-selected'));
          if (oldTabs[i].textContent !== tab.textContent) oldTabs[i].innerHTML = tab.innerHTML;
        });
        fresh.replaceWith(old);
      });
      workspace.querySelectorAll('[role=tablist]').forEach(group => {
        const panel = workspace.querySelector(group.matches('.segmented') ? '#exprKindPanel' : '#exprResults');
        group.querySelectorAll('[role=tab]').forEach(tab => {
          tab.id = 'expr-' + (tab.dataset.dest || tab.dataset.subtab);
          tab.setAttribute('aria-controls', panel.id);
          if (tab.classList.contains('active')) panel.setAttribute('aria-labelledby', tab.id);
        });
        bindChoiceKeys(group);
      });
      workspace.querySelectorAll('.filter-chip').forEach(chip => {
        chip.setAttribute('aria-pressed', String(chip.classList.contains('is-active')));
      });
      // ---- Bind events ----
      workspace.querySelectorAll('[data-dest]').forEach(btn => {
        btn.onclick = () => {
          if (discovering && !discovery.anchor) {
            discovery.all = btn.dataset.dest === 'all';
            if (!discovery.all) destination = btn.dataset.dest;
            discovery.provider = ''; discovery.category = ''; discovery.popular = false;
            changeLibrary('discover', '');
            return;
          }
          if (destination === btn.dataset.dest) return;
          destination = btn.dataset.dest;
          changeLibrary('server', '');
        };
      });
      workspace.querySelector('#exprCardVault')?.addEventListener('click', () => { changeLibrary('vault'); });
      workspace.querySelector('#exprCardInsights')?.addEventListener('click', () => openInsightsModal(insights));
      workspace.querySelector('#exprChipRenames')?.addEventListener('click', () => openRenameSuggestionsModal());
      workspace.querySelector('#exprNewColBtn')?.addEventListener('click', () => openCreateCollectionModal());
      workspace.querySelector('#exprClearCol')?.addEventListener('click', () => { changeLibrary(subTab, ''); });
      workspace.querySelector('#exprToggleBotManaged')?.addEventListener('click', () => { showSwiftBotManaged = !showSwiftBotManaged; renderExpressionsView(); });

      workspace.querySelectorAll('[data-filter-chip]').forEach(btn => btn.addEventListener('click', () => {
        const f = btn.dataset.filterChip;
        filterMode = filterMode === f ? 'all' : f;
        renderExpressionsView();
        workspace.querySelector(`[data-filter-chip="${f}"]`)?.focus({ preventScroll: true });
      }));

      workspace.querySelector('#exprSearch')?.addEventListener('input', (e) => {
        searchQuery = e.currentTarget.value;
        renderExpressionsView();
      });
      workspace.querySelector('#exprSort')?.addEventListener('change', (e) => {
        sortMode = e.currentTarget.value;
        renderExpressionsView();
      });

    }

    workspace.querySelectorAll('[data-subtab]').forEach(btn => {
      btn.onclick = () => {
        if (btn.dataset.subtab === 'discover' && discovering) return;
        if (btn.dataset.subtab === 'discover') startDiscovery();
        else changeLibrary(btn.dataset.subtab);
        document.getElementById('expr-' + subTab)?.focus({ preventScroll: true });
      };
    });
    workspace.querySelectorAll('[data-open-renames]').forEach(btn => btn.addEventListener('click', () => openRenameSuggestionsModal()));
    // Collections cards
    workspace.querySelectorAll('[data-open-col]').forEach(card => card.addEventListener('click', (e) => {
      if (e.target.closest('[data-del-col]')) return;
      changeLibrary('server', card.dataset.openCol);
    }));
    workspace.querySelectorAll('[data-del-col]').forEach(btn => btn.addEventListener('click', () => {
      const col = collections.find(c => c.id === btn.dataset.delCol);
      const payload = { action: 'deleteCollection', guildID: selectedGuildID, id: col.id };
      confirmDestructive('Delete collection?', `Remove <strong>${escapeHTML(col.name)}</strong> and its memberships across all servers? All assets stay on the server and in the Vault.`,
        'Delete collection', () => runAction(payload, 'Collection deleted', true));
    }));

    // Bulk selection
    const selectAll = workspace.querySelector('#exprSelectAll');
    if (selectAll) selectAll.indeterminate = visibleSelection.length > 0 && visibleSelection.length < visible.length;
    workspace.querySelector('#exprSelectAll')?.addEventListener('change', (e) => {
      const checks = workspace.querySelectorAll('.expr-row-check:enabled');
      checks.forEach(cb => {
        if (e.currentTarget.checked) selectedIDs.add(cb.value);
        else selectedIDs.delete(cb.value);
      });
      renderExpressionsView();
      byID('exprSelectAll')?.focus({ preventScroll: true });
    });
    workspace.querySelectorAll('.expr-row-check').forEach(cb => cb.addEventListener('change', () => {
      if (cb.checked) selectedIDs.add(cb.value); else selectedIDs.delete(cb.value);
      renderExpressionsView();
      workspace.querySelector(`.expr-row-check[value="${CSS.escape(cb.value)}"]`)?.focus({ preventScroll: true });
    }));
    workspace.querySelector('#exprBulkClear')?.addEventListener('click', () => { selectedIDs.clear(); renderExpressionsView(); });
    workspace.querySelector('#exprVisibleOnly')?.addEventListener('click', () => {
      selectedIDs = new Set(visibleSelection.map(item => item.id));
      renderExpressionsView();
    });
    workspace.querySelectorAll('[data-bulk]').forEach(btn => btn.addEventListener('click', () => {
      const op = btn.dataset.bulk;
      if (readOnly || !selected.length || (op !== 'addToCollection' && (subTab === 'vault') !== (op === 'deleteVault'))) return;
      const payload = { action: 'bulkAction', guildID: selectedGuildID, id: op, kind, itemIDs: selected.map(item => item.id) };
      if (op === 'addToCollection') return openCollectionsModal(kind, null, payload);
      if (op === 'backup') return runAction(payload, 'Backed up');
      const deleting = op === 'deleteVault';
      const effect = deleting ? 'Permanently delete these backups? Live copies stay on Discord.' : 'Back up these items and remove the live copies from Discord?';
      const names = selected.map(item => {
        const source = deleting ? ` (${escapeHTML(backupSource(item))})` : '';
        return `${escapeHTML(item.name)}${source}`;
      }).join(', ');
      confirmDestructive(deleting ? 'Delete from Vault?' : 'Move to Vault?',
        `<strong>${escapeHTML(currentServerName)}</strong> · ${selected.length} selected (${hidden} hidden)<br>${names}<br><br>${effect}`,
        deleting ? 'Delete backups' : 'Move to Vault',
        () => runAction(payload, deleting ? 'Deleted' : 'Moved to Vault', true));
    }));

    const bind = (selector, fn) => workspace.querySelectorAll(selector).forEach(btn => btn.onclick = () => fn(btn));
    bind('#exprResetFilters', () => {
      if (!sourceList.length) activeCollectionID = '';
      if (isEmoji && sourceList.length && sourceList.every(isSwiftBotOwned)) showSwiftBotManaged = true;
      searchQuery = ''; filterMode = 'all';
      renderExpressionsView();
      byID('exprSearch')?.focus();
    });
    bind('#exprEmptyUpload', () => openUpload(kind));
    bind('#exprPolicy', openPolicy);
    bind('[data-pack]', btn => openPack(collections.find(c => c.id === btn.dataset.pack), kind));
    bind('[data-review]', btn => openUpload(kind, { review: submissions.find(r => r.id === btn.dataset.review) }));
    bind('[data-reject]', btn => {
      const row = submissions.find(r => r.id === btn.dataset.reject);
      const payload = { action: 'reject', id: row.id, guildID: selectedGuildID };
      confirmDestructive('Reject submission?', `Remove ${escapeHTML(row.name)} submitted by ${escapeHTML(row.author)} for ${escapeHTML(currentServerName)}? The pending file will be deleted.`,
        'Reject', () => runAction(payload, 'Rejected', true));
    });
    bind('[data-add-live]', async btn => {
      btn.disabled = true;
      await runAction({ action: 'restoreVaultItem', guildID: selectedGuildID, id: btn.dataset.addLive }, 'Added to server');
      btn.disabled = false;
    });
    workspace.ondragover = readOnly ? null : e => e.preventDefault();
    workspace.ondrop = readOnly ? null : e => {
      e.preventDefault();
      if (e.dataTransfer.files.length) openUpload(kind, { files: e.dataTransfer.files });
    };
    if (discovering) bindDiscovery(kind);
    // Quick swap buttons
    workspace.querySelectorAll('[data-quick-swap-out]').forEach(btn => btn.addEventListener('click', () => openSwapModal('out', kind, btn.dataset.quickSwapOut)));
    workspace.querySelectorAll('[data-quick-swap-in]').forEach(btn => btn.addEventListener('click', () => openSwapModal('in', kind, btn.dataset.quickSwapIn)));

    // Overflow menu toggle & actions
    workspace.querySelectorAll('[data-menu-toggle]').forEach(bindActionPopover);
    workspace.querySelectorAll('.action-popover-item[data-act]').forEach(btn => btn.addEventListener('click', async (e) => {
      e.stopPropagation();
      const menu = btn.closest('.action-popover');
      menu.hidePopover();
      menu.previousElementSibling.focus({ preventScroll: true });
      const act = btn.dataset.act;
      const id = btn.dataset.id;
      const isVaultTab = subTab === 'vault';
      const item = (isVaultTab ? vaultForKind : liveAll).find(x => x.id === id);
      if (!item) return;
      if (act === 'backup') {
        await runAction({ action: isEmoji ? 'backupEmoji' : 'backupSound', guildID: selectedGuildID, id: item.id, name: item.name, animated: !!item.animated, volume: item.volume, emojiID: item.emojiID, emojiName: item.emojiName }, 'Backed up');
      } else if (act === 'archive') {
        if (isSwiftBotOwned(item)) {
          confirmArchiveBotEmoji(kind, item);
        } else {
          await runAction({ action: isEmoji ? 'archiveEmoji' : 'archiveSound', guildID: selectedGuildID, id: item.id, name: item.name, animated: !!item.animated, volume: item.volume, emojiID: item.emojiID, emojiName: item.emojiName }, 'Moved to Vault');
        }
      } else if (act === 'versions') {
        openVersions(item);
      } else if (act === 'merge') {
        consolidate(item);
      } else if (act === 'restore') {
        await runAction({ action: 'restoreVaultItem', guildID: selectedGuildID, id: item.id, name: item.name }, 'Added to server');
      } else if (act === 'swap') {
        openSwapModal(isVaultTab ? 'in' : 'out', kind, item.id);
      } else if (act === 'rename') {
        openRenameModal(kind, item, isVaultTab);
      } else if (act === 'favourite') {
        await runAction({ action: 'toggleFavourite', guildID: selectedGuildID, id: item.id, kind, boolValue: !item.isFavourite }, item.isFavourite ? 'Removed favourite' : 'Favourited');
      } else if (act === 'protect') {
        await runAction({ action: 'toggleProtected', guildID: selectedGuildID, id: item.id, kind, boolValue: !item.isProtected }, item.isProtected ? 'Rotation enabled' : 'Protected from rotation');
      } else if (act === 'collections') {
        openCollectionsModal(kind, item);
      } else if (act === 'delete') {
        confirmDelete(kind, item, isVaultTab);
      }
    }));

    // Audio preview buttons
    workspace.querySelectorAll('[data-expr-play]').forEach(btn => btn.addEventListener('click', (e) => {
      e.stopPropagation();
      togglePlayAudio(btn.dataset.exprPlay, btn.dataset.exprUrl, btn.dataset.exprVol);
    }));

    refreshIcons();
  }

  window.renderExpressionsView = renderExpressionsView;
  window.setExpressionsTab = function (tab) {
    if (tab !== 'vault') destination = tab === 'soundboard' ? 'soundboard' : 'emojis';
    changeLibrary(tab === 'vault' ? 'vault' : 'server', '');
  };

  if (typeof SwiftBotLifecycle !== 'undefined') {
    SwiftBotLifecycle.registerView('expressions', {
      deactivate() {
        stopDiscovery();
        if (discovery?.anchor) { discovery = null; subTab = 'server'; }
        stopAudio();
        swapState = null;
      }
    });
  }
})();
