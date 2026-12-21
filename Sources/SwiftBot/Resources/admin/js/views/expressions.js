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
  const filters = new Set();
  let filtersOpen = false;
  let sortMode = 'most_used';
  const pageSize = 48;
  let shown = pageSize;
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
    if (!iso) return destination === 'soundboard' ? 'No plays recorded' : 'Never used';
    return typeof relativeTime === 'function' ? `Last used ${relativeTime(iso)}` : 'Recently used';
  }

  function renderWaveform(peaks) {
    if (!Array.isArray(peaks) || !peaks.length) return '<i class="lucide" data-lucide="volume-2" aria-hidden="true"></i>';
    const bars = peaks.slice(0, 18);
    return `<span class="expr-waveform" aria-hidden="true">${bars.map(p => `<span class="expr-wave-bar" style="height:${Math.max(18, Math.round(Number(p) * 100))}%"></span>`).join('')}</span>`;
  }

  function changeLibrary(tab, collection = activeCollectionID, filter = 'all') {
    stopDiscovery();
    if (tab !== 'discover') discovery = null;
    subTab = tab;
    shown = pageSize;
    activeCollectionID = tab === 'collections' ? '' : collection;
    filters.clear();
    filtersOpen = filter !== 'all' && filter !== 'archived';
    if (filter !== 'all') filters.add(filter);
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
          score += 100; reason = isEmoji ? 'Never used on this server' : 'No plays recorded';
        } else if ((item.uses30d || 0) === 0 && (item.uses60d || 0) === 0) {
          score += 85; reason = isEmoji ? 'Not used in the last 60 days' : 'No plays recorded in 60 days';
        } else if ((item.uses30d || 0) === 0) {
          score += 75; reason = isEmoji ? 'Not used in the last 30 days' : 'No plays recorded in 30 days';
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

  function renderSwapModal(updateList = false) {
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

    const swapMeta = (item, inVault) => [
      isEmoji ? (item.animated ? 'Animated' : 'Static') : item.durationSeconds ? formatDuration(item.durationSeconds) : 'Sound',
      inVault ? 'Saved in Vault' : item.isBackedUp ? 'Backed up' : 'Needs backup',
      usageLabel(item, isEmoji), formatLastUsed(item.lastUsedAt)
    ].join(' · ');
    const swapThumb = item => isEmoji
      ? `<span class="expr-thumb">${emojiArt(item)}</span>` : previewButton(item);
    const anchorMeta = swapMeta(anchor, swapState.direction === 'in');
    const summary = candidate => {
      if (!candidate) return '';
      const [original, replacement] = swapState.direction === 'in' ? [candidate, anchor] : [anchor, candidate];
      return `Replace ${original.name} with ${replacement.name}`;
    };
    const outgoing = swapState.direction === 'out' && !readOnly;
    const choices = filteredCandidates.length ? `
      <div class="expr-swap-list">
        ${visibleCandidates.map((c, idx) => {
          const picked = swapState.selectedCandidateID === c.item.id;
          return `
            <div class="expr-swap-option${picked ? ' is-picked' : ''}">
              <input type="radio" name="exprSwapChoice" id="exprChoice${idx}" value="${escapeHTML(c.item.id)}"${picked ? ' checked' : ''}>
              ${swapThumb(c.item)}
              <label class="expr-swap-opt-text" for="exprChoice${idx}">
                <span class="expr-swap-opt-name">${isEmoji ? `:${escapeHTML(c.item.name)}:` : escapeHTML(c.item.name)}</span>
                <span class="expr-swap-opt-reason">${escapeHTML(c.reason)}</span>
                <span class="expr-swap-opt-reason">${escapeHTML(swapMeta(c.item, swapState.direction === 'out'))}</span>
              </label>
            </div>`;
        }).join('')}
      </div>
      ${hiddenCount > 0 ? `<button id="exprSwapShowAll" class="expr-rename-hint" type="button">Other options (${hiddenCount} more) <i class="lucide" data-lucide="chevron-right" aria-hidden="true"></i></button>` : ''}
    ` : `<div class="ub-empty expr-swap-empty"><div class="ub-empty-sub">${q ? 'No matching items found.' : `No compatible ${isEmoji ? (anchor.animated ? 'animated ' : 'static ') : ''}${noun}s available to swap.`}</div></div>`;
    const selectedSummary = summary(visibleCandidates.find(c => c.item.id === swapState.selectedCandidateID)?.item);
    const bodyHTML = `
      <div class="expr-swap-modal-body">
        <p class="ub-help is-flush">${swapState.direction === 'in'
          ? `Choose which live ${noun} to replace. Only matching slots are shown.`
          : `Pick a replacement from the Vault or save a new ${noun} first.`}</p>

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
            ${swapThumb(anchor)}
            <div class="expr-swap-opt-text">
              <span class="expr-swap-opt-name">${isEmoji ? `:${escapeHTML(anchor.name)}:` : escapeHTML(anchor.name)}</span>
              <span class="expr-swap-opt-reason">${escapeHTML(anchorMeta)}</span>
            </div>
          </div>
        </div>

        ${outgoing ? `<div class="expr-bulk-actions">
          <button type="button" class="secondary-action" id="exprSwapUpload"><i class="lucide" data-lucide="upload"></i> Upload file</button>
          ${data.providers?.some(p => p.kind === swapState.kind) ? '<button type="button" class="secondary-action" id="exprSwapDiscover"><i class="lucide" data-lucide="compass"></i> Discover</button>' : ''}
        </div>` : ''}

        <div id="exprSwapOptions">
          <div class="expr-drawer-section-label">
            <span>${swapState.direction === 'in' ? 'Remove from Discord' : 'Add from Vault'} · <span id="exprMatchCount">${filteredCandidates.length}</span></span>
            <span>${swapState.direction === 'in' ? 'Sorted by least used' : 'Sorted by best fit'}</span>
          </div>
          <input id="exprSwapSearch" aria-label="Search compatible replacements" class="field-input" type="search" value="${escapeHTML(swapState.search || '')}" placeholder="${swapState.direction === 'in' ? 'Search active server items…' : 'Search Vault archive…'}" aria-label="Search swap candidates">
          <div id="exprSwapResults">${choices}</div>
        </div>

        <div class="expr-swap-safe">
          <i class="lucide" data-lucide="shield-check"></i>
          <div>
            <strong id="exprSwapSummary" aria-live="polite">${escapeHTML(selectedSummary)}</strong>
            SwiftBot saves the original ${noun} in the Vault before removal. The replacement takes the same slot. You can swap back, but Discord assigns a new ID each time.
          </div>
        </div>
      </div>`;

    const footerHTML = `
      <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
      <button id="exprSwapConfirm" class="primary-action" type="button" ${readOnly || !swapState.selectedCandidateID ? 'disabled' : ''}><i class="lucide" data-lucide="arrow-left-right"></i> Swap &amp; Add</button>`;

    if (updateList) {
      // Keep the query, selection range, composition and dialog scroll position.
      byID('exprMatchCount').textContent = filteredCandidates.length;
      byID('exprSwapResults').innerHTML = choices;
      byID('exprSwapSummary').textContent = selectedSummary;
      byID('exprSwapConfirm').disabled = readOnly || !swapState.selectedCandidateID;
    } else {
      showModal('Review swap', bodyHTML, footerHTML, { subtitle: currentServerName });
      modalDismissHandler = () => { stopAudio(); updatePlayingUI(); };
    }
    refreshIcons();

    const overlay = document.getElementById('modalOverlay');
    if (!updateList) {
      const swapKind = swapState.kind;
      byID('exprSwapUpload')?.addEventListener('click', () => { hideModal(); openUpload(swapKind, { replacement: anchor }); });
      byID('exprSwapDiscover')?.addEventListener('click', () => { hideModal(); startDiscovery(anchor); byID('exprDiscoverQuery')?.focus(); });
      byID('exprSwapSearch').oninput = e => {
        if (!swapState) return;
        swapState.search = e.currentTarget.value;
        renderSwapModal(true);
      };
    }
    overlay?.querySelector('#exprSwapShowAll')?.addEventListener('click', () => {
      if (!swapState) return;
      swapState.showAll = true;
      renderSwapModal(true);
      byID('exprSwapOptions').querySelector('input:checked')?.focus();
    });
    overlay?.querySelectorAll('input[name="exprSwapChoice"]').forEach(r => r.addEventListener('change', () => {
      if (!swapState || !r.checked) return;
      swapState.selectedCandidateID = r.value;
      overlay.querySelectorAll('.expr-swap-option').forEach(option => option.classList.toggle('is-picked', option.contains(r)));
      byID('exprSwapSummary').textContent = summary(visibleCandidates.find(c => c.item.id === r.value)?.item);
    }));
    overlay.querySelectorAll('[data-expr-play]').forEach(btn => {
      btn.onclick = e => {
        e.preventDefault();
        e.stopPropagation();
        togglePlayAudio(btn.dataset.exprPlay, btn.dataset.exprUrl, btn.dataset.exprVol);
      };
    });
    if (updateList) return;
    overlay?.querySelector('#exprSwapConfirm')?.addEventListener('click', async (e) => {
      if (!swapState || !swapState.selectedCandidateID || selectedGuildID !== swapGuildID) return;
      const outgoingID = swapState.direction === 'in' ? swapState.selectedCandidateID : swapState.anchorID;
      const targetVaultID = swapState.direction === 'in' ? swapState.anchorID : swapState.selectedCandidateID;
      const kind = swapState.kind;
      const payload = { action: 'swapExpressions', guildID: swapGuildID, id: 'swap', kind, outgoingID, targetVaultID };
      stopAudio();
      updatePlayingUI();
      await commitEditor(e.currentTarget, () => postJSON(actionPath, payload), () => {
        if (swapGuildID !== selectedGuildID) return;
        showSaveStatus('saved', 'Swapped');
        return refreshExpressions();
      });
    });
  }

  // ---- Modals ----

  function openRenameModal(kind, item, isVault) {
    const isEmoji = kind === 'emoji';
    showModal(`${isEmoji || isVault ? 'Rename' : 'Edit'} ${isEmoji ? `:${item.name}:` : item.name}`, `
      <div class="expr-swap-anchor">
        ${isEmoji ? `<span class="expr-thumb"><img src="${escapeHTML(item.imageURL || item.mediaURL)}" alt=""></span>` : renderWaveform(item.waveformPeaks)}
        <div class="expr-note"><strong id="exprNamePreview"></strong><span>${isVault ? 'Only the Vault copy will change.' : 'Changes appear on Discord.'}</span></div>
      </div>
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
    refreshIcons();
    const input = document.getElementById('exprRenameInput');
    const volInput = document.getElementById('exprVolInput');
    volInput?.addEventListener('input', () => {
      const lbl = document.getElementById('exprVolLbl');
      if (lbl) lbl.textContent = `${volInput.value}%`;
    });
    input.oninput = () => { byID('exprNamePreview').textContent = isEmoji ? ':' + input.value.trim() + ':' : input.value.trim(); };
    input.oninput();
    input.focus(); input.select();
    document.getElementById('exprRenameSave')?.addEventListener('click', async (e) => {
      const nextName = (input?.value || '').trim();
      if (isEmoji ? !/^[A-Za-z0-9_]{2,32}$/.test(nextName) : (nextName.length < 2 || nextName.length > 32)) {
        document.getElementById('exprModalHint').textContent = isEmoji ? 'Use 2–32 letters, numbers, or underscores.' : 'Must be 2–32 characters.';
        return;
      }
      const payload = { action: isVault ? 'renameVaultItem' : isEmoji ? 'renameEmoji' : 'updateSound',
        guildID: selectedGuildID, id: item.id, name: nextName };
      if (volInput) payload.volume = Number(volInput.value) / 100;
      await commitEditor(e.currentTarget, () => postJSON(actionPath, payload), refreshExpressions);
    });
  }

  function openCollectionsModal(kind, item, bulk = null) {
    const collections = (data?.collections || []).filter(c => !c.kind || c.kind === kind);
    const current = new Set(item?.collectionIDs || []);
    const server = data.servers.find(s => s.id === selectedGuildID)?.name || 'this server';
    const selectedNames = bulk ? (subTab === 'vault' ? data.vault : kind === 'emoji' ? data.emojis : data.sounds)
      .filter(x => bulk.itemIDs.includes(x.id)).map(x => escapeHTML(x.name)).join(', ') : '';
    showModal(bulk ? `Add ${bulk.itemIDs.length} to collections` : `Collections for ${kind === 'emoji' ? `:${item.name}:` : item.name}`, `
      ${bulk ? `<p class="ub-help">${escapeHTML(server)} · ${selectedNames}</p><p class="ub-help">Existing memberships stay in place.</p>` : ''}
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
      const checked = [...byID('modalBody').querySelectorAll('input:checked')].map(el => el.value);
      const guildID = selectedGuildID;
      const created = await runAction({ action: 'createCollection', guildID, id: 'new', name: val, kind }, 'Collection created');
      if (!created || !save.closest('#modalOverlay.active') || guildID !== selectedGuildID) return;
      const added = data.collections.find(c => !collections.some(prev => prev.id === c.id) && c.name === val);
      if (added) checked.push(added.id);
      openCollectionsModal(kind, { ...item, collectionIDs: checked });
    });
    document.getElementById('exprSaveCols')?.addEventListener('click', async (e) => {
      const checked = Array.from(document.querySelectorAll('#modalOverlay input[type="checkbox"]:checked')).map(cb => cb.value);
      if (bulk && (!checked.length || bulk.guildID !== selectedGuildID)) return;
      const payload = bulk ? { ...bulk, collectionIDs: checked } :
        { action: 'setItemCollections', guildID: selectedGuildID, id: item.id, kind, collectionIDs: checked };
      await commitEditor(e.currentTarget, () => postJSON(actionPath, payload), () => {
        if (payload.guildID !== selectedGuildID) return;
        bulk?.itemIDs.forEach(id => selectedIDs.delete(id));
        return refreshExpressions();
      });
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
      const payload = { action: 'createCollection', guildID: selectedGuildID, id: 'new', name, kind };
      await commitEditor(e.currentTarget, () => postJSON(actionPath, payload), refreshExpressions);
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

  const SOUND_EMOJIS = ['💀', '🗿', '📣', '🔊', '😂', '👏', '🔥', '🚨', '🎉', '🎺', '🥁', '💥', '😱', '🤣', '🤡', '👻', '🐱', '🐶', '🦆', '🔔', '🎵', '✨', '💯', '🫡', '🥶', '🤯', '😈', '👀', '🦗', '💩', '⚡', '🏆', '🎬', '🍿', '❤️'];

  // Match ExpressionVaultStore.soundEmoji, including multi-code-point emoji.
  function soundEmoji(raw) {
    const text = String(raw || '').trim();
    if (!text) return '';
    if (new TextEncoder().encode(text).length > 64) return null;
    const parts = new Intl.Segmenter(undefined, { granularity: 'grapheme' }).segment(text);
    return Array.from(parts).length === 1 && /\p{Emoji}/u.test(text.replace(/[\x00-\x7f]/g, '')) ? text : null;
  }

  // Deterministic local Smart Trim: trims leading/trailing silence, ignores
  // isolated transient spikes, prefers quiet boundaries, and picks the best
  // sustained window when the active span exceeds Discord's max clip duration.
  function computeSmartTrim(mono, count, sampleRate, maxSamples) {
    const minSamples = Math.min(count, Math.max(1, Math.round(0.05 * sampleRate)));
    if (count <= minSamples) return { start: 0, end: count };
    const frameSize = Math.min(count, Math.max(1, Math.round(0.02 * sampleRate))); // 20 ms
    const hop = Math.max(1, Math.round(frameSize / 2)); // 10 ms
    const numFrames = Math.max(1, Math.floor((count - frameSize) / hop) + 1);
    const rms = new Float32Array(numFrames);
    const peak = new Float32Array(numFrames);
    let maxRms = 0;
    for (let f = 0; f < numFrames; f++) {
      const offset = f * hop;
      const limit = Math.min(count, offset + frameSize);
      let sum = 0, p = 0;
      for (let i = offset; i < limit; i++) {
        const v = mono[i];
        const a = v < 0 ? -v : v;
        sum += v * v;
        if (a > p) p = a;
      }
      const r = Math.sqrt(sum / Math.max(1, limit - offset));
      rms[f] = r;
      peak[f] = p;
      if (r > maxRms) maxRms = r;
    }
    if (maxRms < 0.0015) return { start: 0, end: Math.min(count, maxSamples) };

    // Down-weight isolated single-frame clicks / transient spikes.
    const clean = new Float32Array(numFrames);
    for (let f = 0; f < numFrames; f++) {
      const prev = f > 0 ? rms[f - 1] : rms[f];
      const next = f + 1 < numFrames ? rms[f + 1] : rms[f];
      const neighbor = Math.max(prev, next);
      const isSpike = peak[f] > rms[f] * 6 && neighbor < rms[f] * 0.35;
      clean[f] = isSpike ? neighbor : rms[f];
    }

    // 5-frame (~50 ms) moving average to track sustained audio activity.
    const smooth = new Float32Array(numFrames);
    for (let f = 0; f < numFrames; f++) {
      let sum = 0, n = 0;
      for (let k = Math.max(0, f - 2); k <= Math.min(numFrames - 1, f + 2); k++) {
        sum += clean[k];
        n++;
      }
      smooth[f] = sum / n;
    }

    const sorted = Array.from(smooth).sort((a, b) => a - b);
    const floorRms = sorted[Math.floor((sorted.length - 1) * 0.15)];
    const p90Rms = sorted[Math.floor((sorted.length - 1) * 0.90)];
    let maxSmooth = 0;
    for (let f = 0; f < numFrames; f++) if (smooth[f] > maxSmooth) maxSmooth = smooth[f];
    const thresh = Math.max(0.003, Math.min(maxSmooth * 0.5, Math.max(floorRms * 2.2, maxSmooth * 0.07)));

    let activeFirst = -1, activeLast = -1;
    for (let f = 0; f < numFrames; f++) {
      if (smooth[f] >= thresh) {
        if (activeFirst < 0) activeFirst = f;
        activeLast = f;
      }
    }
    if (activeFirst < 0) return { start: 0, end: Math.min(count, maxSamples) };

    const snapToValley = (idx, dir, search) => {
      let best = Math.max(0, Math.min(numFrames - 1, idx));
      let bestVal = smooth[best];
      for (let step = 1; step <= search; step++) {
        const j = idx + dir * step;
        if (j < 0 || j >= numFrames) break;
        if (smooth[j] < bestVal) { bestVal = smooth[j]; best = j; }
      }
      return best;
    };

    const leadPad = Math.round(0.08 * sampleRate / hop);  // 80 ms
    const tailPad = Math.round(0.12 * sampleRate / hop);  // 120 ms
    let fStart = Math.max(0, activeFirst - leadPad);
    let fEnd = Math.min(numFrames - 1, activeLast + tailPad);

    const startSample = fStart * hop;
    const endSample = Math.min(count, fEnd * hop + frameSize);
    if (endSample - startSample <= maxSamples) {
      let s = snapToValley(Math.max(0, activeFirst - Math.round(leadPad * 0.6)), -1, 4) * hop;
      let e = Math.min(count, snapToValley(Math.min(numFrames - 1, activeLast + Math.round(tailPad * 0.6)), 1, 5) * hop + frameSize);
      if (e - s > maxSamples) e = s + maxSamples;
      if (e - s < minSamples) {
        const mid = Math.round((s + e) / 2);
        s = Math.max(0, mid - Math.floor(minSamples / 2));
        e = Math.min(count, s + minSamples);
      }
      return { start: s, end: e };
    }

    // Active span exceeds max clip duration: slide window for best sustained energy & quiet edges.
    const winFrames = Math.max(1, Math.floor((maxSamples - frameSize) / hop));
    const cap = Math.max(p90Rms, 0.01);
    const prefix = new Float64Array(numFrames + 1);
    for (let f = 0; f < numFrames; f++) prefix[f + 1] = prefix[f] + Math.min(smooth[f], cap);

    let bestF = activeFirst;
    let bestScore = -Infinity;
    const lastCandidate = Math.max(activeFirst, Math.min(numFrames - 1 - winFrames, activeLast - Math.floor(winFrames * 0.5)));
    for (let f = activeFirst; f <= lastCandidate; f++) {
      const endF = Math.min(numFrames - 1, f + winFrames);
      const sustained = prefix[endF + 1] - prefix[f];
      const edgePenalty = (smooth[f] + smooth[endF]) * 3.5;
      const score = sustained - edgePenalty;
      if (score > bestScore) { bestScore = score; bestF = f; }
    }

    let winEndF = Math.min(numFrames - 1, bestF + winFrames);
    // Trim dead silence inside the chosen window if present.
    while (bestF < winEndF && smooth[bestF] < thresh * 0.8) bestF++;
    while (winEndF > bestF && smooth[winEndF] < thresh * 0.8) winEndF--;
    bestF = Math.max(0, bestF - Math.round(leadPad * 0.5));
    winEndF = Math.min(numFrames - 1, winEndF + Math.round(tailPad * 0.5));

    // Snap boundaries slightly toward quiet valleys while respecting maxSamples.
    const snappedStart = snapToValley(bestF, -1, 5);
    const snappedEnd = snapToValley(winEndF, 1, 5);
    let s = snappedStart * hop;
    let e = Math.min(count, snappedEnd * hop + frameSize);
    if (e - s > maxSamples) {
      // Fallback to unexpanded window bounds before clamping hard.
      s = Math.max(0, bestF * hop);
      e = Math.min(count, s + maxSamples);
    }
    if (e - s < minSamples) e = Math.min(count, s + minSamples);
    return { start: s, end: e };
  }

  // Keep source media local. Only the selected PCM samples leave the browser.
  const SAMPLE_RATE = 48000;
  async function decodeSound(file) {
    if (file.size > 64 * 1024 * 1024) throw new Error('Choose a file under 64 MB.');
    const offline = new OfflineAudioContext(1, 1, SAMPLE_RATE);
    const buffer = await offline.decodeAudioData(await file.arrayBuffer());
    const count = buffer.length;
    if (!count) throw new Error('This file contains no audio.');
    const mono = new Float32Array(count);
    for (let ch = 0; ch < buffer.numberOfChannels; ch++) {
      const samples = buffer.getChannelData(ch);
      for (let i = 0; i < count; i++) mono[i] += samples[i] / buffer.numberOfChannels;
    }

    return mono;
  }

  function computeAppliedFadeSamples(state, len) {
    if (!state.fadeEnabled) return 0;
    return Math.min(Math.round(state.fadeMs * SAMPLE_RATE / 1000), Math.floor(len / 2));
  }

  function renderSamples(mono, state, mode) {
    const out = mono.slice(state.start, state.end);
    if (mode === 'original') return out;
    let peak = 0;
    for (let i = 0; i < out.length; i++) {
      const a = out[i] < 0 ? -out[i] : out[i];
      if (a > peak) peak = a;
    }
    // Safe peak normalisation: leave silence unchanged and cap extreme gain.
    const mult = state.normalise && peak > 0.001 ? Math.min(16, 0.9 / peak) : 1;
    const fade = computeAppliedFadeSamples(state, out.length);
    for (let i = 0; i < out.length; i++) {
      let env = 1;
      if (fade > 0) {
        if (i < fade) env = Math.sin((i / fade) * Math.PI * 0.5);
        else if (i >= out.length - fade) env = Math.sin(((out.length - 1 - i) / fade) * Math.PI * 0.5);
      }
      const v = out[i] * mult * env;
      out[i] = v > 1 ? 1 : v < -1 ? -1 : v;
    }
    return out;
  }

  function waveformPeaks(mono, barCount) {
    const count = mono.length;
    const peaks = new Float32Array(barCount);
    for (let i = 0; i < barCount; i++) {
      const lo = Math.floor(i * count / barCount);
      const hi = Math.max(lo + 1, Math.floor((i + 1) * count / barCount));
      let max = 0;
      // Stride for very long files so peak binning remains instant.
      const stride = Math.max(1, Math.floor((hi - lo) / 256));
      for (let j = lo; j < hi && j < count; j += stride) {
        const a = mono[j] < 0 ? -mono[j] : mono[j];
        if (a > max) max = a;
      }
      peaks[i] = max;
    }
    return peaks;
  }

  function waveformPalette(wave) {
    const dark = document.documentElement.dataset.theme === 'dark'
      || (!document.documentElement.dataset.theme && matchMedia('(prefers-color-scheme: dark)').matches);
    const cs = getComputedStyle(wave);
    const accent = cs.getPropertyValue('--accent').trim() || '#2f7cf6';
    const purple = cs.getPropertyValue('--feature-sparkles').trim() || '#a855f7';
    return {
      dark,
      accent,
      purple,
      barSelected: dark ? '#4aa3ff' : accent,
      barMuted: dark ? 'rgba(148, 163, 184, 0.45)' : 'rgba(60, 60, 67, 0.28)',
      surface: dark ? 'rgba(13, 17, 23, 0.56)' : 'rgba(0, 0, 0, 0.03)',
      border: dark ? 'rgba(255, 255, 255, 0.11)' : 'rgba(0, 0, 0, 0.10)',
      grid: dark ? 'rgba(255, 255, 255, 0.075)' : 'rgba(0, 0, 0, 0.07)',
      gridMinor: dark ? 'rgba(255, 255, 255, 0.035)' : 'rgba(0, 0, 0, 0.035)',
      centerLine: dark ? 'rgba(255, 255, 255, 0.06)' : 'rgba(0, 0, 0, 0.05)',
      selFill: dark ? 'rgba(47, 124, 246, 0.16)' : 'rgba(0, 122, 255, 0.11)',
      selStroke: dark ? 'rgba(74, 163, 255, 0.36)' : 'rgba(0, 122, 255, 0.32)',
      fadeFill: dark ? 'rgba(168, 85, 247, 0.16)' : 'rgba(168, 85, 247, 0.14)',
      playhead: dark ? '#ffffff' : '#1d1d1f',
      rulerText: dark ? 'rgba(235, 235, 245, 0.62)' : 'rgba(60, 60, 67, 0.68)',
      rulerTick: dark ? 'rgba(255, 255, 255, 0.20)' : 'rgba(0, 0, 0, 0.18)',
      grip: '#ffffff'
    };
  }

  function pickTickStep(durationSec, plotW) {
    const steps = [0.1, 0.2, 0.5, 1, 2, 5, 10, 15, 30, 60];
    const maxTicks = Math.max(2, Math.floor(plotW / 64));
    return steps.find(step => durationSec / step <= maxTicks) || 60;
  }

  function soundDraft(mono, host, item, meta) {
    const count = mono.length;
    const MAX_SAMPLES = 249600; // Discord allows 5.2 seconds at 48 kHz.
    const FADE_PRESETS = [25, 50, 100, 250, 500];
    const MIN_SAMPLES = Math.min(count, Math.max(1, Math.round(0.05 * SAMPLE_RATE)));
    const initialStart = 0;
    const initialEnd = Math.min(count, MAX_SAMPLES);
    const initialVolume = Math.max(0, Math.min(100, Math.round((item?.volume ?? 1) * 100)));
    const state = {
      start: initialStart,
      end: initialEnd,
      playhead: initialStart,
      loop: false,
      previewMode: 'edited',
      volume: initialVolume,
      normalise: !item,
      fadeEnabled: false,
      fadeMs: 50,
      emoji: soundEmoji(meta.initialEmoji) || '',
      name: meta.initialName
    };
    const initial = { ...state };

    const fadeOptions = FADE_PRESETS.map(ms =>
      `<option value="${ms}"${ms === state.fadeMs ? ' selected' : ''}>${ms} ms</option>`).join('');
    const emojiCells = SOUND_EMOJIS.map(em =>
      `<button type="button" class="expr-se-emoji-cell" data-pick-emoji="${em}" aria-label="Use ${em}">${em}</button>`).join('');

    host.innerHTML = `<div class="expr-se">
      <div class="expr-se-top">
        <div class="expr-se-col">
          <label class="expr-se-label" for="exprImportName">Sound name</label>
          <div class="expr-se-name-row">
            <input id="exprImportEmoji" type="hidden" value="${escapeHTML(state.emoji)}">
            <button type="button" id="exprEmojiTrigger" class="expr-se-emoji-trigger" aria-haspopup="dialog" aria-expanded="false" aria-controls="exprEmojiPopover" aria-label="Choose emoji">
              <span id="exprEmojiFace" class="expr-se-emoji-face"></span>
              <i class="lucide expr-se-emoji-chev" data-lucide="chevron-down" aria-hidden="true"></i>
            </button>
            <div id="exprEmojiPopover" class="expr-se-emoji-pop" popover="auto" role="dialog" aria-label="Sound emoji">
              <div class="expr-se-emoji-custom">
                <input id="exprEmojiCustom" class="field-input" type="text" placeholder="Paste emoji…" aria-label="Custom emoji" aria-describedby="exprEmojiError">
                <button type="button" id="exprEmojiClear" class="mini-btn">Clear</button>
              </div>
              <span class="ub-help" id="exprEmojiError" role="alert"></span>
              <div class="expr-se-emoji-grid">${emojiCells}</div>
            </div>
            <input id="exprImportName" class="field-input expr-se-name-field" type="text" maxlength="32" autocomplete="off" value="${escapeHTML(state.name)}" placeholder="Sound name">
          </div>
        </div>
        <div class="expr-se-col">
          <span class="expr-se-label" id="exprPreviewLabel">Final soundboard preview</span>
          <button type="button" id="exprBoardPreview" class="expr-se-board-card" aria-describedby="exprPreviewLabel">
            <span class="expr-se-board-emoji" id="exprPreviewEmoji"></span>
            <span class="expr-se-board-name" id="exprPreviewName"></span>
            <i class="lucide expr-se-board-speaker" data-lucide="volume-2" aria-hidden="true"></i>
          </button>
        </div>
      </div>

      <section class="expr-se-section" aria-labelledby="exprTrimHeading">
        <div class="expr-se-head">
          <h3 id="exprTrimHeading" class="expr-se-heading">Trim audio</h3>
          <div class="expr-se-head-actions">
            <button type="button" id="exprSmartTrim" class="tertiary-action"><i class="lucide" data-lucide="wand-sparkles" aria-hidden="true"></i> Smart Trim</button>
            <span class="expr-se-sep" aria-hidden="true"></span>
            <button type="button" id="exprTrimReset" class="tertiary-action"><i class="lucide" data-lucide="undo-2" aria-hidden="true"></i> Reset</button>
          </div>
        </div>
        <details class="expr-se-help">
          <summary id="exprTrimLimit">Up to 5.2 s · Controls and shortcuts</summary>
          <p class="ub-help" id="exprTrimHelp">Drag the edges to trim. Move selection shifts both ends together. Raw plays the selection without adjustments. The soundboard preview and saved clip always use Edited. On the waveform, press Space to play or pause, Left or Right to seek, and Option or Alt with an arrow to adjust the end. In Start and End, use Up or Down for 0.01 s steps or hold Shift for 0.1 s. Reset restores the initial range.</p>
        </details>
        <canvas id="exprWave" aria-describedby="exprTrimLimit exprTrimHelp" class="expr-se-wave" tabindex="0" role="application" aria-label="Sound waveform trimmer. Drag handles to trim, drag selection to move, click to seek, or press Space to play."></canvas>
        <label class="expr-se-move hidden" id="exprMoveRow">
          Move selection
          <input type="range" class="expr-se-slider" id="exprMove" min="0" step="1" value="0">
        </label>
        <div class="expr-se-transport">
          <div class="expr-se-transport-left">
            <button type="button" id="exprListen" class="expr-se-play" aria-label="Play selection"><i class="lucide" data-lucide="play" aria-hidden="true"></i></button>
            <button type="button" id="exprLoop" class="icon-btn" aria-label="Loop selection" aria-pressed="false" data-tooltip="Loop selection"><i class="lucide" data-lucide="repeat" aria-hidden="true"></i></button>
            <span class="expr-se-sep" aria-hidden="true"></span>
            <output id="exprTime" class="expr-se-clock" aria-live="off"></output>
          </div>
          <div class="segmented" id="exprPreviewMode" role="group" aria-label="Selection playback">
            <button type="button" id="exprModeOriginal" data-mode="original" aria-pressed="false" title="Play the selection without adjustments">Raw</button>
            <button type="button" id="exprModeEdited" data-mode="edited" class="active" aria-pressed="true" title="Play the selection as it will be saved">Edited</button>
          </div>
          <div class="expr-se-transport-right">
            <label class="expr-se-time-pair" for="exprStartInput"><span>Start</span><span class="expr-se-time-wrap"><input id="exprStartInput" class="field-input" type="text" inputmode="decimal" autocomplete="off" spellcheck="false" aria-describedby="exprTrimNotice" aria-label="Start time in seconds"></span></label>
            <label class="expr-se-time-pair" for="exprEndInput"><span>End</span><span class="expr-se-time-wrap"><input id="exprEndInput" class="field-input" type="text" inputmode="decimal" autocomplete="off" spellcheck="false" aria-describedby="exprTrimNotice" aria-label="End time in seconds"></span></label>
          </div>
        </div>
        <p class="ub-help" id="exprTrimNotice" role="status"></p>
      </section>

      <section class="expr-se-section expr-se-divider" aria-labelledby="exprAdjHeading">
        <div class="expr-se-head">
          <h3 id="exprAdjHeading" class="expr-se-heading">Audio adjustments</h3>
        </div>
        <div class="expr-se-adj-list">
          <div class="expr-se-adj-row">
            <span class="expr-se-adj-icon" aria-hidden="true"><i class="lucide" data-lucide="volume-2"></i></span>
            <label class="expr-se-vol-label" for="exprImportVol">Volume</label>
            <input id="exprImportVol" class="expr-se-slider" type="range" min="0" max="100" step="1" value="${state.volume}">
            <span class="expr-se-vol-wrap"><input id="exprVolText" class="field-input" type="text" inputmode="numeric" autocomplete="off" spellcheck="false" aria-label="Volume percentage" value="${state.volume}%"></span>
          </div>
          <div class="expr-se-adj-row">
            <span class="expr-se-adj-icon" aria-hidden="true"><i class="lucide" data-lucide="audio-lines"></i></span>
            ${editorToggle('exprNormal', state.normalise, 'Normalise volume', 'Balance the peak level before applying volume.', { layoutClass: 'expr-se-opt' })}
          </div>
          <div class="expr-se-fade-row">
            <span class="expr-se-adj-icon" aria-hidden="true"><i class="lucide" data-lucide="spline"></i></span>
            ${editorToggle('exprFade', state.fadeEnabled, 'Fade in and out', 'Soften the start and end of the clip.', { layoutClass: 'expr-se-fade-opt' })}
            <span class="expr-se-fade-slot"><select aria-describedby="exprFadeLimit" id="exprFadeMs" class="field-select" aria-label="Fade duration" disabled>${fadeOptions}</select></span>
            <span class="ub-help" id="exprFadeLimit" role="status"></span>
          </div>
        </div>
      </section>
    </div>`;
    refreshIcons();

    const wave = byID('exprWave');
    const ctx = wave.getContext('2d');
    const nameInput = byID('exprImportName');
    const emojiHidden = byID('exprImportEmoji');
    const emojiTrigger = byID('exprEmojiTrigger');
    const emojiFace = byID('exprEmojiFace');
    const emojiPopover = byID('exprEmojiPopover');
    const emojiCustom = byID('exprEmojiCustom');
    const emojiClear = byID('exprEmojiClear');
    const boardPreview = byID('exprBoardPreview');
    const previewEmoji = byID('exprPreviewEmoji');
    const previewName = byID('exprPreviewName');
    const playBtn = byID('exprListen');
    const loopBtn = byID('exprLoop');
    const clock = byID('exprTime');
    const startInput = byID('exprStartInput');
    const endInput = byID('exprEndInput');
    const move = byID('exprMove');
    const trimNotice = byID('exprTrimNotice');
    const smartTrimBtn = byID('exprSmartTrim');
    const resetBtn = byID('exprTrimReset');
    const modeGroup = byID('exprPreviewMode');
    const modeOrigBtn = byID('exprModeOriginal');
    const modeEditBtn = byID('exprModeEdited');
    const volSlider = byID('exprImportVol');
    const volText = byID('exprVolText');
    const normToggle = byID('exprNormal');
    const fadeToggle = byID('exprFade');
    const fadeSelect = byID('exprFadeMs');

    const padX = 8;
    const rulerH = 24;
    let cssW = 720, cssH = 164, peaks = new Float32Array(0), peaksBarCount = 0;
    let hoverZone = null; // 'start' | 'end' | 'region' | 'track' | null
    let dragMode = null;  // 'start' | 'end' | 'region' | 'seek' | null
    let dragAnchorX = 0, dragOrigStart = 0, dragOrigEnd = 0;

    let audio = null;
    let activeSource = null;
    let activeGain = null;
    let activeStartCtxTime = 0;
    let activeOffsetSec = 0;
    let activeDurationSec = 0;
    let activeMode = 'edited';
    let playing = false;
    let playingViaBoard = false;
    let rafID = 0;
    let disposed = false;

    const fmtSec = n => (n / SAMPLE_RATE).toFixed(2);
    function syncEmojiUI() {
      emojiHidden.value = state.emoji;
      emojiFace.textContent = state.emoji || '🔊';
      emojiFace.classList.toggle('is-empty', !state.emoji);
      previewEmoji.textContent = state.emoji || '';
      previewEmoji.classList.toggle('hidden', !state.emoji);
    }

    function syncPreviewCard() {
      syncEmojiUI();
      const label = state.name.trim() || 'Untitled sound';
      previewName.textContent = label;
      boardPreview.setAttribute('aria-label', `Play final edit: ${label}`);
    }

    function syncTimeInputs() {
      if (document.activeElement !== startInput) startInput.value = fmtSec(state.start);
      if (document.activeElement !== endInput) endInput.value = fmtSec(state.end);
      const span = state.end - state.start;
      byID('exprMoveRow').classList.toggle('hidden', span === count);
      move.max = String(count - span);
      move.value = String(state.start);
      move.setAttribute('aria-valuetext', `${fmtSec(state.start)} to ${fmtSec(state.end)} seconds`);
      syncFade();
      trimNotice.textContent = '';
      startInput.removeAttribute('aria-invalid');
      endInput.removeAttribute('aria-invalid');
    }

    function syncFade() {
      fadeSelect.disabled = !state.fadeEnabled;
      const ms = computeAppliedFadeSamples(state, state.end - state.start) * 1000 / SAMPLE_RATE;
      byID('exprFadeLimit').textContent = state.fadeEnabled && ms < state.fadeMs
        ? `Limited to ${Number(ms.toFixed(2))} ms per side for this selection.` : '';
    }

    function syncClock() {
      const selDur = Math.max(0, state.end - state.start);
      const rel = Math.max(0, Math.min(selDur, state.playhead - state.start));
      clock.textContent = `${fmtSec(rel)} / ${fmtSec(selDur)} s`;
    }

    function syncPlayUI() {
      const icon = playing ? 'pause' : 'play';
      playBtn.innerHTML = `<i class="lucide" data-lucide="${icon}" aria-hidden="true"></i>`;
      playBtn.setAttribute('aria-label', playing ? 'Pause preview' : 'Play selection');
      playBtn.classList.toggle('is-playing', playing);
      boardPreview.classList.toggle('is-playing', playing && playingViaBoard);
      loopBtn.setAttribute('aria-pressed', String(state.loop));
      loopBtn.classList.toggle('is-looping', state.loop);
      refreshIcons();
    }

    function syncModeUI() {
      const edited = state.previewMode === 'edited';
      modeOrigBtn.classList.toggle('active', !edited);
      modeOrigBtn.setAttribute('aria-pressed', String(!edited));
      modeEditBtn.classList.toggle('active', edited);
      modeEditBtn.setAttribute('aria-pressed', String(edited));
      bindChoiceKeys(modeGroup);
      volSlider.value = String(state.volume);
      if (document.activeElement !== volText) volText.value = `${state.volume}%`;
    }

    function rebuildPeaks() {
      const plotW = Math.max(80, cssW - padX * 2);
      const barCount = Math.max(40, Math.min(260, Math.floor(plotW / 5)));
      if (barCount === peaksBarCount && peaks.length) return;
      peaksBarCount = barCount;
      peaks = waveformPeaks(mono, barCount);
    }

    function geometry() {
      const plotW = Math.max(80, cssW - padX * 2);
      const plotTop = 1;
      const plotH = Math.max(96, cssH - rulerH - 2);
      const midY = plotTop + plotH / 2;
      const boxTop = plotTop + 14;
      const boxBot = plotTop + plotH - 10;
      const startX = padX + (state.start / count) * plotW;
      const endX = padX + (state.end / count) * plotW;
      return { plotW, plotTop, plotH, midY, boxTop, boxBot, boxH: boxBot - boxTop, startX, endX };
    }

    function draw() {
      if (disposed || !wave.isConnected) return;
      const g = geometry();
      const p = waveformPalette(wave);
      rebuildPeaks();
      const dpr = Math.min(window.devicePixelRatio || 1, 3);
      const targetW = Math.round(cssW * dpr);
      const targetH = Math.round(cssH * dpr);
      if (wave.width !== targetW || wave.height !== targetH) {
        wave.width = targetW;
        wave.height = targetH;
      }
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
      ctx.clearRect(0, 0, cssW, cssH);

      const durationSec = count / SAMPLE_RATE;
      const tickStep = pickTickStep(durationSec, g.plotW);

      // 1. Rounded waveform container + clipped grid
      ctx.save();
      ctx.beginPath();
      ctx.roundRect(padX, g.plotTop, g.plotW, g.plotH, 12);
      ctx.fillStyle = p.surface;
      ctx.fill();
      ctx.clip();

      // Subtle timeline grid lines
      ctx.lineWidth = 1;
      const minorStep = tickStep / 2;
      for (let t = minorStep; t < durationSec; t += minorStep) {
        const tx = padX + (t / durationSec) * g.plotW;
        const isMajor = Math.abs(Math.round(t / tickStep) * tickStep - t) < 0.001;
        ctx.strokeStyle = isMajor ? p.grid : p.gridMinor;
        ctx.beginPath();
        ctx.moveTo(Math.round(tx) + 0.5, g.plotTop);
        ctx.lineTo(Math.round(tx) + 0.5, g.plotTop + g.plotH);
        ctx.stroke();
      }
      // Subtle centre line
      ctx.strokeStyle = p.centerLine;
      ctx.beginPath();
      ctx.moveTo(padX, Math.round(g.midY) + 0.5);
      ctx.lineTo(padX + g.plotW, Math.round(g.midY) + 0.5);
      ctx.stroke();

      // 2. Translucent blue selection region
      const selW = Math.max(0, g.endX - g.startX);
      ctx.fillStyle = p.selFill;
      ctx.fillRect(g.startX, g.boxTop, selW, g.boxH);
      ctx.strokeStyle = p.selStroke;
      ctx.lineWidth = 1;
      ctx.beginPath();
      ctx.moveTo(g.startX, g.boxTop + 0.5);
      ctx.lineTo(g.endX, g.boxTop + 0.5);
      ctx.moveTo(g.startX, g.boxBot - 0.5);
      ctx.lineTo(g.endX, g.boxBot - 0.5);
      ctx.stroke();

      // 3. Mathematically scaled fade envelope geometry
      const appliedFade = state.previewMode === 'edited' ? computeAppliedFadeSamples(state, state.end - state.start) : 0;
      const fadePx = appliedFade > 0 ? Math.min(selW / 2, (appliedFade / count) * g.plotW) : 0;

      // 4. Rounded vertical waveform bars from real source PCM peaks
      const pitch = g.plotW / peaks.length;
      const barW = Math.max(2, Math.min(3.5, pitch * 0.6));
      const maxHalf = Math.max(8, g.boxH / 2 - 4);
      let peakScale = 0;
      for (let i = 0; i < peaks.length; i++) if (peaks[i] > peakScale) peakScale = peaks[i];
      // Visual scaling preserves quiet clip readability without faking silence.
      const visualGain = peakScale > 0.002 ? Math.min(4, 0.92 / peakScale) : 1;

      for (let i = 0; i < peaks.length; i++) {
        const bx = padX + i * pitch + (pitch - barW) / 2;
        const cx = bx + barW / 2;
        const fullH = Math.max(3, Math.min(maxHalf * 2, peaks[i] * visualGain * maxHalf * 2));
        const inside = cx >= g.startX && cx <= g.endX;
        if (!inside) {
          ctx.fillStyle = p.barMuted;
          ctx.globalAlpha = 1;
          ctx.beginPath();
          ctx.roundRect(bx, g.midY - fullH / 2, barW, fullH, barW / 2);
          ctx.fill();
          continue;
        }
        let env = 1;
        if (fadePx > 0) {
          const distStart = cx - g.startX;
          const distEnd = g.endX - cx;
          if (distStart < fadePx) env = Math.sin(Math.max(0, distStart / fadePx) * Math.PI * 0.5);
          else if (distEnd < fadePx) env = Math.sin(Math.max(0, distEnd / fadePx) * Math.PI * 0.5);
        }
        ctx.fillStyle = p.barSelected;
        if (env < 0.999) {
          ctx.globalAlpha = 0.22;
          ctx.beginPath();
          ctx.roundRect(bx, g.midY - fullH / 2, barW, fullH, barW / 2);
          ctx.fill();
          ctx.globalAlpha = 1;
          const fadedH = Math.max(2, fullH * env);
          ctx.beginPath();
          ctx.roundRect(bx, g.midY - fadedH / 2, barW, fadedH, barW / 2);
          ctx.fill();
        } else {
          ctx.globalAlpha = 1;
          ctx.beginPath();
          ctx.roundRect(bx, g.midY - fullH / 2, barW, fullH, barW / 2);
          ctx.fill();
        }
      }
      ctx.globalAlpha = 1;

      // 5. Purple quarter-sine fade envelopes (only when Fade is enabled)
      if (fadePx > 0) {
        const steps = 24;
        // Subtle corner fill between curve and top boundary
        ctx.fillStyle = p.fadeFill;
        ctx.beginPath();
        ctx.moveTo(g.startX, g.boxTop);
        ctx.lineTo(g.startX + fadePx, g.boxTop);
        for (let k = steps; k >= 0; k--) {
          const t = k / steps;
          ctx.lineTo(g.startX + t * fadePx, g.midY - (g.midY - g.boxTop) * Math.sin(t * Math.PI * 0.5));
        }
        ctx.closePath();
        ctx.fill();

        ctx.beginPath();
        ctx.moveTo(g.endX - fadePx, g.boxTop);
        ctx.lineTo(g.endX, g.boxTop);
        ctx.lineTo(g.endX, g.midY);
        for (let k = steps - 1; k >= 0; k--) {
          const t = k / steps;
          ctx.lineTo(g.endX - (1 - t) * fadePx, g.midY - (g.midY - g.boxTop) * Math.sin(t * Math.PI * 0.5));
        }
        ctx.closePath();
        ctx.fill();

        // Crisp purple fade curves
        ctx.strokeStyle = p.purple;
        ctx.lineWidth = 2;
        ctx.lineCap = 'round';
        ctx.lineJoin = 'round';
        ctx.beginPath();
        for (let k = 0; k <= steps; k++) {
          const t = k / steps;
          const px = g.startX + t * fadePx;
          const py = g.midY - (g.midY - g.boxTop) * Math.sin(t * Math.PI * 0.5);
          if (k === 0) ctx.moveTo(px, py); else ctx.lineTo(px, py);
        }
        ctx.stroke();

        ctx.beginPath();
        for (let k = 0; k <= steps; k++) {
          const t = k / steps;
          const px = g.endX - fadePx + t * fadePx;
          const py = g.midY - (g.midY - g.boxTop) * Math.sin((1 - t) * Math.PI * 0.5);
          if (k === 0) ctx.moveTo(px, py); else ctx.lineTo(px, py);
        }
        ctx.stroke();
      }

      ctx.restore();

      // Container hairline border
      ctx.strokeStyle = p.border;
      ctx.lineWidth = 1;
      ctx.beginPath();
      ctx.roundRect(padX + 0.5, g.plotTop + 0.5, g.plotW - 1, g.plotH - 1, 12);
      ctx.stroke();

      // 6. Selection boundaries & draggable pill handles with grip marks
      for (const side of ['start', 'end']) {
        const hx = side === 'start' ? g.startX : g.endX;
        const active = dragMode === side || hoverZone === side;
        ctx.strokeStyle = p.accent;
        ctx.lineWidth = active ? 3 : 2.5;
        ctx.lineCap = 'round';
        ctx.beginPath();
        ctx.moveTo(hx, g.boxTop - 3);
        ctx.lineTo(hx, g.boxBot + 3);
        ctx.stroke();

        const pw = active ? 13 : 12;
        const ph = active ? 30 : 28;
        ctx.fillStyle = p.accent;
        ctx.beginPath();
        ctx.roundRect(hx - pw / 2, g.midY - ph / 2, pw, ph, 6);
        ctx.fill();

        ctx.fillStyle = p.grip;
        ctx.globalAlpha = 0.92;
        ctx.fillRect(hx - 2.25, g.midY - 5, 1.5, 10);
        ctx.fillRect(hx + 0.75, g.midY - 5, 1.5, 10);
        ctx.globalAlpha = 1;
      }

      // 7. Playhead line + triangular marker
      const playX = Math.max(padX, Math.min(padX + g.plotW, padX + (state.playhead / count) * g.plotW));
      ctx.strokeStyle = p.playhead;
      ctx.lineWidth = 1.5;
      ctx.beginPath();
      ctx.moveTo(playX, g.plotTop + 10);
      ctx.lineTo(playX, g.plotTop + g.plotH);
      ctx.stroke();

      ctx.fillStyle = p.playhead;
      ctx.beginPath();
      ctx.moveTo(playX - 4, g.plotTop + 2);
      ctx.lineTo(playX + 6, g.plotTop + 7);
      ctx.lineTo(playX - 4, g.plotTop + 12);
      ctx.closePath();
      ctx.fill();

      // 8. Time ruler beneath the waveform container
      const rulerTop = g.plotTop + g.plotH + 1;
      ctx.font = '500 11.5px -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif';
      ctx.textBaseline = 'top';
      ctx.strokeStyle = p.rulerTick;
      ctx.fillStyle = p.rulerText;
      ctx.lineWidth = 1;

      for (let t = 0; t <= durationSec + 0.0001; t += minorStep) {
        const tx = padX + Math.min(durationSec, t) / durationSec * g.plotW;
        const isMajor = Math.abs(Math.round(t / tickStep) * tickStep - t) < 0.001;
        ctx.beginPath();
        ctx.moveTo(Math.round(tx) + 0.5, rulerTop);
        ctx.lineTo(Math.round(tx) + 0.5, rulerTop + (isMajor ? 5 : 3));
        ctx.stroke();
        if (isMajor) {
          const label = tickStep < 1 ? `${Number(t.toFixed(1))}s` : `${Math.round(t)}s`;
          ctx.textAlign = t < 0.001 ? 'left' : (durationSec - t < tickStep * 0.25 ? 'right' : 'center');
          ctx.fillText(label, tx, rulerTop + 7);
        }
      }
    }

    function stopAudioOnly(immediate = false) {
      if (rafID) { cancelAnimationFrame(rafID); rafID = 0; }
      const src = activeSource;
      const gn = activeGain;
      activeSource = null;
      activeGain = null;
      if (src) {
        src.onended = null;
        if (!immediate && gn && audio && audio.state === 'running') {
          try {
            const now = audio.currentTime;
            gn.gain.cancelScheduledValues(now);
            gn.gain.setValueAtTime(gn.gain.value, now);
            gn.gain.linearRampToValueAtTime(0, now + 0.008);
            src.stop(now + 0.01);
          } catch { try { src.stop(); } catch {} }
        } else {
          try { src.stop(); } catch {}
        }
      }
    }

    function stopPlayback() {
      stopAudioOnly();
      playing = false;
      playingViaBoard = false;
      syncPlayUI();
      syncClock();
      draw();
    }

    function tickPlayhead() {
      if (!playing || !audio || !activeSource || disposed) return;
      const elapsed = Math.max(0, audio.currentTime - activeStartCtxTime);
      let posSec = activeOffsetSec + elapsed;
      if (activeDurationSec > 0) {
        if (state.loop) posSec = posSec % activeDurationSec;
        else posSec = Math.min(activeDurationSec, posSec);
      }
      state.playhead = Math.max(state.start, Math.min(state.end, state.start + Math.round(posSec * SAMPLE_RATE)));
      syncClock();
      draw();
      rafID = requestAnimationFrame(tickPlayhead);
    }

    function startPlayback({ mode = state.previewMode, fromSample = state.playhead, viaBoard = false } = {}) {
      if (disposed) return;
      stopAudioOnly();
      audio ||= new AudioContext();
      if (audio.state === 'suspended') audio.resume().catch(() => {});
      const samples = renderSamples(mono, state, mode);
      if (!samples.length) return;
      const clip = audio.createBuffer(1, samples.length, SAMPLE_RATE);
      clip.copyToChannel(samples, 0);
      let safeSample = fromSample;
      if (safeSample < state.start || safeSample >= state.end - Math.round(0.01 * SAMPLE_RATE)) {
        safeSample = state.start;
      }
      const offsetSec = Math.max(0, Math.min(clip.duration, (safeSample - state.start) / SAMPLE_RATE));
      const src = audio.createBufferSource();
      const gn = audio.createGain();
      src.buffer = clip;
      src.loop = state.loop;
      src.loopStart = 0;
      src.loopEnd = clip.duration;
      const targetGain = mode === 'edited' ? state.volume / 100 : 1;
      const now = audio.currentTime;
      gn.gain.setValueAtTime(0, now);
      gn.gain.linearRampToValueAtTime(targetGain, now + 0.005);
      src.connect(gn).connect(audio.destination);
      src.onended = () => {
        if (activeSource !== src || disposed) return;
        if (!state.loop) {
          activeSource = null;
          activeGain = null;
          playing = false;
          playingViaBoard = false;
          state.playhead = state.end;
          if (rafID) { cancelAnimationFrame(rafID); rafID = 0; }
          syncPlayUI();
          syncClock();
          draw();
        }
      };
      activeSource = src;
      activeGain = gn;
      activeMode = mode;
      activeStartCtxTime = now;
      activeOffsetSec = offsetSec;
      activeDurationSec = clip.duration;
      state.playhead = safeSample;
      playing = true;
      playingViaBoard = viaBoard;
      src.start(now, offsetSec);
      syncPlayUI();
      syncClock();
      draw();
      rafID = requestAnimationFrame(tickPlayhead);
    }

    function restartIfPlaying() {
      if (!playing) return;
      startPlayback({ mode: playingViaBoard ? 'edited' : state.previewMode, fromSample: state.playhead, viaBoard: playingViaBoard });
    }

    function applySelection(nextStart, nextEnd, { keepPlayhead = true } = {}) {
      let s = Math.round(nextStart);
      let e = Math.round(nextEnd);
      s = Math.max(0, Math.min(count - MIN_SAMPLES, s));
      e = Math.max(s + MIN_SAMPLES, Math.min(count, Math.min(s + MAX_SAMPLES, e)));
      state.start = s;
      state.end = e;
      if (!keepPlayhead || state.playhead < s || state.playhead > e) state.playhead = s;
      syncTimeInputs();
      syncClock();
      draw();
      restartIfPlaying();
    }

    function hitZone(clientX) {
      const rect = wave.getBoundingClientRect();
      const x = clientX - rect.left;
      const g = geometry();
      const tol = window.matchMedia('(pointer: coarse)').matches ? 22 : 14;
      // Reserve the centre for moves even when the two hit areas overlap.
      if (g.endX - g.startX <= 2 * tol && x > g.startX && x < g.endX) return 'region';
      if (Math.abs(x - g.startX) <= tol && Math.abs(x - g.startX) <= Math.abs(x - g.endX)) return 'start';
      if (Math.abs(x - g.endX) <= tol) return 'end';
      if (x > g.startX && x < g.endX) return 'region';
      return 'track';
    }

    function xToSample(clientX) {
      const rect = wave.getBoundingClientRect();
      const g = geometry();
      return Math.max(0, Math.min(count, Math.round((clientX - rect.left - padX) / g.plotW * count)));
    }

    function updateCursor(zone) {
      hoverZone = zone;
      wave.style.cursor = dragMode === 'start' || dragMode === 'end' || zone === 'start' || zone === 'end' ? 'ew-resize'
        : dragMode === 'region' ? 'grabbing' : zone === 'region' ? 'grab' : 'pointer';
    }

    wave.onpointermove = e => {
      if (dragMode) {
        if (!wave.hasPointerCapture(e.pointerId)) return;
        const sample = xToSample(e.clientX);
        if (dragMode === 'start') {
          const next = Math.max(0, Math.min(state.end - MIN_SAMPLES, sample));
          if (state.end - next > MAX_SAMPLES) applySelection(next, next + MAX_SAMPLES);
          else applySelection(next, state.end);
        } else if (dragMode === 'end') {
          const next = Math.min(count, Math.max(state.start + MIN_SAMPLES, sample));
          if (next - state.start > MAX_SAMPLES) applySelection(next - MAX_SAMPLES, next);
          else applySelection(state.start, next);
        } else if (dragMode === 'region') {
          const g = geometry();
          const delta = Math.round((e.clientX - dragAnchorX) / g.plotW * count);
          const span = dragOrigEnd - dragOrigStart;
          const nextS = Math.max(0, Math.min(count - span, dragOrigStart + delta));
          applySelection(nextS, nextS + span);
        } else if (dragMode === 'seek') {
          state.playhead = Math.max(state.start, Math.min(state.end, sample));
          syncClock();
          draw();
        }
        return;
      }
      const nextZone = hitZone(e.clientX);
      if (nextZone !== hoverZone) { updateCursor(nextZone); draw(); }
    };

    wave.onpointerdown = e => {
      if (e.button !== 0 && e.pointerType === 'mouse') return;
      wave.focus({ preventScroll: true });
      const zone = hitZone(e.clientX);
      wave.setPointerCapture(e.pointerId);
      dragAnchorX = e.clientX;
      dragOrigStart = state.start;
      dragOrigEnd = state.end;
      if (zone === 'start' || zone === 'end') {
        dragMode = zone;
      } else if (zone === 'region') {
        dragMode = 'region';
      } else {
        dragMode = 'seek';
        const sample = xToSample(e.clientX);
        if (sample < state.start) state.playhead = state.start;
        else if (sample > state.end) state.playhead = state.end;
        else state.playhead = sample;
        syncClock();
        draw();
      }
      updateCursor(zone);
      draw();
    };

    const endDrag = e => {
      if (!dragMode) return;
      const mode = dragMode;
      const moved = Math.abs(e.clientX - dragAnchorX) > 3;
      dragMode = null;
      if (wave.hasPointerCapture?.(e.pointerId)) wave.releasePointerCapture(e.pointerId);
      // Treat a plain click inside the selected region as seeking the playhead.
      if (mode === 'region' && !moved) {
        const sample = xToSample(e.clientX);
        state.playhead = Math.max(state.start, Math.min(state.end, sample));
        syncClock();
        restartIfPlaying();
      } else if (mode === 'seek' && playing) {
        restartIfPlaying();
      }
      updateCursor(hitZone(e.clientX));
      draw();
    };
    wave.onpointerup = wave.onpointercancel = endDrag;
    wave.onpointerleave = () => { if (!dragMode) { hoverZone = null; draw(); } };

    // Keyboard scrubbing & trimming on the waveform canvas.
    wave.onkeydown = e => {
      const step = Math.round((e.shiftKey ? 0.25 : 0.05) * SAMPLE_RATE);
      if (e.key === 'ArrowLeft' || e.key === 'ArrowRight') {
        e.preventDefault();
        const dir = e.key === 'ArrowRight' ? 1 : -1;
        if (e.altKey) applySelection(state.start, state.end + dir * step);
        else {
          state.playhead = Math.max(state.start, Math.min(state.end, state.playhead + dir * step));
          syncClock();
          draw();
          restartIfPlaying();
        }
      } else if (e.key === 'Home') {
        e.preventDefault();
        state.playhead = state.start;
        syncClock(); draw(); restartIfPlaying();
      } else if (e.key === 'End') {
        e.preventDefault();
        state.playhead = state.end;
        syncClock(); draw(); restartIfPlaying();
      }
    };

    // Keep the full source visible. Moving never resizes the selection.
    move.oninput = () => {
      const start = Number(move.value);
      applySelection(start, start + (state.end - state.start), { keepPlayhead: false });
    };
    move.onkeydown = e => {
      if (!['ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown'].includes(e.key)) return;
      e.preventDefault();
      const direction = ['ArrowRight', 'ArrowUp'].includes(e.key) ? 1 : -1;
      move.value = String(state.start + direction * SAMPLE_RATE * (e.shiftKey ? 0.1 : 0.01));
      move.oninput();
    };

    function commitTimestamp(el) {
      const start = el === startInput;
      // A second browser change event can follow Enter. Keep the exact sample
      // boundary when the displayed hundredths already match the selection.
      if (el.value === fmtSec(start ? state.start : state.end)) {
        if (el.hasAttribute('aria-invalid')) {
          el.removeAttribute('aria-invalid');
          trimNotice.textContent = '';
        }
        return;
      }
      const value = el.value.trim().replace(',', '.');
      const target = Math.round(Number(value) * SAMPLE_RATE);
      const min = start ? 0 : state.start + MIN_SAMPLES;
      const max = start ? state.end - MIN_SAMPLES : count;
      if (!/^(?:\d+\.?\d*|\.\d+)$/.test(value) || target < min || target > max) {
        el.value = fmtSec(start ? state.start : state.end);
        el.setAttribute('aria-invalid', 'true');
        trimNotice.textContent = `${start ? 'Start' : 'End'} unchanged. Enter ${fmtSec(min)} to ${fmtSec(max)} seconds.`;
        return;
      }
      const s = start ? target : Math.max(state.start, target - MAX_SAMPLES);
      const e = start ? Math.min(state.end, target + MAX_SAMPLES) : target;
      const shifted = start ? e !== state.end : s !== state.start;
      applySelection(s, e, { keepPlayhead: false });
      el.value = fmtSec(start ? s : e);
      if (shifted) trimNotice.textContent = `${start ? 'End' : 'Start'} moved to ${fmtSec(start ? e : s)} s to keep the selection within 5.2 s.`;
    }
    for (const el of [startInput, endInput]) {
      el.oninput = () => {
        el.removeAttribute('aria-invalid');
        trimNotice.textContent = '';
      };
      el.onchange = () => commitTimestamp(el);
      el.onkeydown = e => {
        if (e.key === 'Enter') {
          e.preventDefault();
          commitTimestamp(el);
          el.select();
        } else if (e.key === 'ArrowUp' || e.key === 'ArrowDown') {
          e.preventDefault();
          const delta = (e.key === 'ArrowUp' ? 1 : -1) * (e.shiftKey ? 0.1 : 0.01);
          const cur = Number(el.value.replace(',', '.'));
          const base = Number.isFinite(cur) ? cur : Number(fmtSec(el === startInput ? state.start : state.end));
          el.value = Math.max(0, base + delta).toFixed(2);
          commitTimestamp(el);
        }
      };
    }

    // Smart Trim & Reset (Reset only restores initial trim, keeping adjustments).
    smartTrimBtn.onclick = () => {
      const next = computeSmartTrim(mono, count, SAMPLE_RATE, MAX_SAMPLES);
      applySelection(next.start, next.end, { keepPlayhead: false });
    };
    resetBtn.onclick = () => {
      applySelection(initialStart, initialEnd, { keepPlayhead: false });
    };

    // Playback controls
    playBtn.onclick = () => {
      if (playing) stopPlayback();
      else startPlayback({ mode: state.previewMode, fromSample: state.playhead, viaBoard: false });
    };
    boardPreview.onclick = () => {
      if (playing && playingViaBoard) stopPlayback();
      else {
        state.previewMode = 'edited';
        syncModeUI();
        startPlayback({ mode: 'edited', fromSample: state.start, viaBoard: true });
      }
    };
    loopBtn.onclick = () => {
      state.loop = !state.loop;
      if (activeSource) activeSource.loop = state.loop;
      syncPlayUI();
    };

    // Original / Edited preview mode toggle
    modeGroup.onclick = e => {
      const btn = e.target.closest('button[data-mode]');
      if (!btn || btn.dataset.mode === state.previewMode) return;
      state.previewMode = btn.dataset.mode;
      syncModeUI();
      draw();
      if (playing) {
        startPlayback({ mode: state.previewMode, fromSample: state.playhead, viaBoard: false });
      }
    };

    // Volume slider <-> editable percentage sync (live gain update without restart)
    const setVolume = raw => {
      const v = Math.max(0, Math.min(100, Math.round(raw)));
      state.volume = v;
      volSlider.value = String(v);
      if (document.activeElement !== volText) volText.value = `${v}%`;
      if (playing && activeGain && audio && activeMode === 'edited') {
        activeGain.gain.setTargetAtTime(v / 100, audio.currentTime, 0.015);
      }
    };
    volSlider.oninput = () => setVolume(Number(volSlider.value));
    volText.onchange = () => {
      const parsed = Number.parseFloat(volText.value.replace('%', '').trim());
      if (Number.isFinite(parsed)) setVolume(parsed);
      volText.value = `${state.volume}%`;
    };
    volText.onkeydown = e => { if (e.key === 'Enter') { e.preventDefault(); volText.blur(); } };

    // Normalise & Fade controls
    normToggle.onchange = () => {
      state.normalise = normToggle.checked;
      if (playing && activeMode === 'edited') restartIfPlaying();
    };
    fadeToggle.onchange = () => {
      state.fadeEnabled = fadeToggle.checked;
      syncFade();
      draw();
      if (playing && activeMode === 'edited') restartIfPlaying();
    };
    fadeSelect.onchange = () => {
      state.fadeMs = Number(fadeSelect.value) || 50;
      syncFade();
      draw();
      if (playing && activeMode === 'edited') restartIfPlaying();
    };

    // Name & Emoji Picker
    nameInput.oninput = () => {
      state.name = nameInput.value;
      syncPreviewCard();
    };
    const setEmoji = em => {
      state.emoji = em;
      syncPreviewCard();
    };
    emojiTrigger.onclick = () => {
      if (!emojiPopover.showPopover) return;
      if (emojiPopover.matches(':popover-open')) return emojiPopover.hidePopover();
      emojiPopover.showPopover();
      const rect = emojiTrigger.getBoundingClientRect();
      const popW = Math.min(284, window.innerWidth - 24);
      emojiPopover.style.top = `${Math.max(8, Math.min(window.innerHeight - 250, rect.bottom + 6))}px`;
      emojiPopover.style.left = `${Math.max(8, Math.min(window.innerWidth - popW - 8, rect.left))}px`;
      emojiCustom.value = state.emoji;
      emojiCustom.removeAttribute('aria-invalid');
      byID('exprEmojiError').textContent = '';
      emojiCustom.focus({ preventScroll: true });
    };
    emojiPopover.addEventListener('beforetoggle', e => {
      emojiTrigger.setAttribute('aria-expanded', String(e.newState === 'open'));
    });
    emojiPopover.querySelectorAll('[data-pick-emoji]').forEach(btn => {
      btn.onclick = () => {
        setEmoji(btn.dataset.pickEmoji);
        emojiPopover.hidePopover?.();
        emojiTrigger.focus({ preventScroll: true });
      };
    });
    emojiCustom.oninput = () => {
      const em = soundEmoji(emojiCustom.value);
      emojiCustom.setAttribute('aria-invalid', String(em === null));
      byID('exprEmojiError').textContent = em === null ? 'Choose one emoji or leave this blank.' : '';
      if (em !== null) setEmoji(em);
    };
    emojiClear.onclick = () => {
      setEmoji('');
      emojiCustom.value = '';
      emojiPopover.hidePopover?.();
      emojiTrigger.focus({ preventScroll: true });
    };

    // Spacebar toggles playback when focus is not inside a text input / button control.
    const onKeydown = e => {
      if (disposed || e.code !== 'Space' || e.metaKey || e.ctrlKey || e.altKey) return;
      if (document.getElementById('confirmOverlay')?.classList.contains('active')) return;
      if (emojiPopover.matches?.(':popover-open')) return;
      const t = e.target;
      if (t && (t.matches?.('input, textarea, select, button, [contenteditable="true"]') && t !== wave)) return;
      e.preventDefault();
      playBtn.click();
    };
    const onPopoverEscape = e => {
      if (disposed || e.key !== 'Escape' || !emojiPopover.matches?.(':popover-open')) return;
      e.preventDefault();
      e.stopPropagation();
      emojiPopover.hidePopover?.();
      emojiTrigger.focus({ preventScroll: true });
    };
    document.addEventListener('keydown', onPopoverEscape, true);
    document.addEventListener('keydown', onKeydown);

    // ResizeObserver & theme observer keep waveform crisp across resizes and Light/Dark toggles.
    const measure = () => {
      const rect = wave.getBoundingClientRect();
      if (rect.width > 0 && rect.height > 0) {
        cssW = rect.width;
        cssH = rect.height;
      }
      draw();
    };
    const ro = window.ResizeObserver ? new ResizeObserver(measure) : null;
    ro?.observe(wave);
    const themeObs = window.MutationObserver ? new MutationObserver(() => draw()) : null;
    themeObs?.observe(document.documentElement, { attributes: true, attributeFilter: ['data-theme'] });
    const schemeMQ = matchMedia('(prefers-color-scheme: dark)');
    const onScheme = () => draw();
    schemeMQ.addEventListener?.('change', onScheme);

    syncPreviewCard();
    syncTimeInputs();
    syncClock();
    syncPlayUI();
    syncModeUI();
    measure();

    return {
      isDirty: () => ['start', 'end', 'name', 'emoji', 'volume', 'normalise', 'fadeEnabled']
        .some(key => state[key] !== initial[key])
        || (state.fadeEnabled && state.fadeMs !== initial.fadeMs)
        || startInput.value !== fmtSec(state.start) || endInput.value !== fmtSec(state.end)
        || volText.value !== `${state.volume}%`,
      validate() {
        const invalid = [startInput, endInput].find(el => el.getAttribute('aria-invalid') === 'true');
        if (!invalid) return true;
        invalid.focus();
        invalid.select();
        invalid.removeAttribute('aria-invalid');
        return false;
      },
      resize: measure,
      dispose() {
        disposed = true;
        stopAudioOnly(true);
        playing = false;
        playingViaBoard = false;
        if (emojiPopover.matches?.(':popover-open')) { try { emojiPopover.hidePopover(); } catch {} }
        ro?.disconnect();
        themeObs?.disconnect();
        schemeMQ.removeEventListener?.('change', onScheme);
        document.removeEventListener('keydown', onPopoverEscape, true);
        document.removeEventListener('keydown', onKeydown);
        if (audio) { audio.close().catch(() => {}); audio = null; }
      },
      async read() {
        const samples = renderSamples(mono, state, 'edited');
        const pcm = new DataView(new ArrayBuffer(samples.length * 2));
        for (let i = 0; i < samples.length; i++) {
          pcm.setInt16(i * 2, Math.round(samples[i] * 32767), true);
        }
        return {
          volume: state.volume / 100,
          emojiName: state.emoji,
          mediaBase64: await asBase64(new Blob([pcm.buffer]))
        };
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
      `<div class="expr-image-preview">
        <canvas id="exprCrop" width="128" height="128" aria-label="Drag to position the image or use the sliders"></canvas>
        <div class="expr-note">
          <strong>Chat preview</strong>
          <div class="expr-sample-line">Nice one! <canvas id="exprTiny" width="24" height="24"></canvas></div>
          <span class="badge is-accent"><canvas id="exprReaction" width="16" height="16"></canvas> 1</span>
        </div>
      </div>
      <div class="expr-library-head">
        <span class="ub-help">Zoom in and drag to frame the emoji.${gif ? ' Preview shows the first GIF frame.' : ''}</span>
        <button class="mini-btn" type="button" id="exprCropReset">Reset crop</button>
      </div>`
      + range('exprZoom', 'Zoom', 100, 100, 500) + range('exprX', 'Horizontal', 50, 0, 100)
      + range('exprY', 'Vertical', 50, 0, 100)
      + editorToggle('exprKey', false, 'Remove solid background', 'Make colours close to the top left pixel transparent.'));
    const canvas = byID('exprCrop'), ctx = canvas.getContext('2d', { willReadFrequently: true });
    const tiny = byID('exprTiny').getContext('2d');
    const reaction = byID('exprReaction').getContext('2d');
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
      reaction.clearRect(0, 0, 16, 16);
      reaction.drawImage(canvas, 0, 0, 16, 16);
      byID('exprX').disabled = w === size;
      byID('exprY').disabled = h === size;
      byID('exprZoom').setAttribute('aria-valuetext', Math.round(zoom * 100) + '%');
    }
    canvas.onpointerdown = event => {
      const { cropX, cropY, zoom } = settings();
      const w = image.naturalWidth, h = image.naturalHeight, size = Math.min(w, h) / zoom;
      const scale = size / canvas.getBoundingClientRect().width;
      canvas.setPointerCapture(event.pointerId);
      canvas.onpointermove = move => {
        if (!canvas.hasPointerCapture(move.pointerId)) return;
        if (w > size) byID('exprX').value = 100 * (cropX - (move.clientX - event.clientX) * scale / (w - size));
        if (h > size) byID('exprY').value = 100 * (cropY - (move.clientY - event.clientY) * scale / (h - size));
        draw();
      };
    };
    byID('exprCropReset').onclick = () => {
      byID('exprZoom').value = 100;
      byID('exprX').value = byID('exprY').value = 50;
      draw();
    };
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
    const capacity = kind === 'sound' ? data.soundboardCapacity : data.emojiCapacity;
    return !data.error && !!capacity && capacity.available !== false;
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
    const title = replacement ? `Replace ${replacement.name}`
      : sound ? (review || revision ? 'Edit sound' : member ? 'Submit sound' : 'Add sound')
      : discovered ? `Import ${noun}` : review ? `Review ${noun}` : member ? `Submit ${noun}` : `Upload ${noun}`;
    const label = replacement ? 'Save and review swap'
      : review ? (publishReview ? 'Approve and publish' : 'Approve to Vault')
      : (sound && revision) ? 'Save new version'
      : member ? 'Submit for review' : 'Save to Vault';
    const direct = !member && !existing && !pack && !replacement;
    const modalOptions = sound
      ? {
          wide: true,
          icon: '<i class="lucide" data-lucide="audio-waveform"></i>',
          iconColor: 'var(--accent)',
          subtitle: revision ? 'New Vault version' : server,
          extraClass: 'expr-sound-modal'
        }
      : { wide: true, subtitle: server };
    stopAudio();
    updatePlayingUI();
    showModal(title,
      `<div id="exprDrop"${sound ? ' class="expr-se-drop"' : ''}>
        ${discovered ? editorSection('globe', 'Source',
          `<p class="ub-help">${sourceCredit(discovered.source)}</p>
          <label class="expr-se-rights"><input type="checkbox" id="exprRights"> I have permission to edit and use this ${noun} here and will provide any required credit.</label>`) : ''}
        ${existing || pack || discovered ? '' : `<div id="exprFileZone">${editorSection('upload', 'Choose or drop files',
          input('exprImportFile', sound ? 'Audio or video' : 'Image', 'file', `${multiple ? 'multiple' : ''} accept="${sound ? 'audio/*,video/*,.ogg,.m4a,.wav,.mp3' : 'image/png,image/jpeg,image/webp,image/gif,image/avif'}"`)
          + `<p class="ub-help">${sound ? 'Trim up to 5.2 seconds. Only your selection is uploaded and compressed to Ogg.' : 'Images are resized to 128 pixels. GIFs up to 740 KB are optimised to fit 256 KB.'}</p>`)}</div>`}
        <div id="exprProgressRow" class="expr-library-head"><p class="ub-help" id="exprProgress" role="status"></p>
          <button class="mini-btn hidden" id="exprBatch" type="button">Save remaining to Vault</button></div>
        <div id="exprFields" class="hidden">${sound ? '' : input('exprImportName', 'Name', 'text', 'maxlength="32" autocomplete="off"')}
          <div id="exprDraft"></div>
        </div>
        <p class="ub-help expr-se-dest" id="exprDestination" role="status"></p>
      </div>`,
      `${cancel}<button id="exprSkip" class="tertiary-action hidden" type="button">Skip</button>
       <button id="exprImportSave" class="${direct ? 'secondary-action' : 'primary-action'}" type="button" disabled>${label}</button>
       ${direct ? `<button id="exprPublish" class="primary-action" type="button" disabled>Add to server</button>` : ''}
       ${direct ? '<button id="exprSaveSwap" class="primary-action hidden" type="button" disabled>Save and swap…</button>' : ''}`,
      modalOptions);
    refreshIcons();
    if (sound && (direct || revision)) byID('modalFooter').prepend(byID('exprDestination'));
    const drop = byID('exprDrop'), picker = byID('exprImportFile'), host = byID('exprDraft'), progress = byID('exprProgress');
    const progressRow = byID('exprProgressRow'), fileZone = byID('exprFileZone');
    const save = byID('exprImportSave'), add = byID('exprPublish'), skip = byID('exprSkip');
    const batch = byID('exprBatch'), saveSwap = byID('exprSaveSwap');
    const getNameInput = () => byID('exprImportName');
    let queue = [], index = 0, generation = 0, draft, closed = false, accepted = 0, confirmingDiscard = false;
    const overlay = document.getElementById('modalOverlay');
    const requestDiscard = (onDiscard = hideModal) => {
      if (closed || confirmingDiscard || byID('confirmOverlay')?.classList.contains('active')) return true;
      if (!sound || !draft?.isDirty()) return false;
      confirmingDiscard = true;
      confirmDialog({
        title: 'Discard sound edits?',
        message: 'Your unsaved name, emoji, trim and audio adjustments will be lost.',
        confirmLabel: 'Discard',
        destructive: true
      }).then(ok => {
        confirmingDiscard = false;
        if (ok && !closed && drop.isConnected) onDiscard();
      });
      return true;
    };
    const guardKey = e => {
      if (e.key !== 'Escape' || closed || !drop.isConnected) return;
      if (e.defaultPrevented || document.querySelector(':popover-open') || document.getElementById('confirmOverlay')?.classList.contains('active')) return;
      if (requestDiscard()) { e.preventDefault(); e.stopPropagation(); }
    };
    const guardClick = e => {
      if (closed || !drop.isConnected) return;
      if (!e.target.closest?.('[data-action="hideModal"]')) return;
      if (requestDiscard()) { e.preventDefault(); e.stopPropagation(); }
    };
    const removeGuard = () => {
      document.removeEventListener('keydown', guardKey, true);
      overlay?.removeEventListener('click', guardClick, true);
    };
    if (sound) {
      document.addEventListener('keydown', guardKey, true);
      overlay?.addEventListener('click', guardClick, true);
    }
    const dispose = () => { draft?.dispose(); draft = null; };
    modalDismissHandler = () => {
      closed = true;
      removeGuard();
      dispose();
      if (accepted && !member && selectedGuildID === guildID && currentView === 'expressions') refreshExpressions();
    };
    async function load(decoded) {
      const token = ++generation;
      const current = () => token === generation && !closed && drop.isConnected;
      dispose();
      save.disabled = true;
      if (add) {
        add.disabled = true;
        add.classList.remove('hidden');
        saveSwap.disabled = true;
        saveSwap.classList.add('hidden');
      }
      byID('editorError')?.remove();
      byID('exprFields').classList.add('hidden');
      byID('exprDestination').textContent = '';
      host.replaceChildren();
      skip.classList.toggle('hidden', index + 1 >= queue.length);
      batch.classList.add('hidden');
      progressRow?.classList.remove('hidden');
      fileZone?.classList.remove('hidden');
      const file = queue[index];
      const source = existing || pack?.[index];
      if (!file) { progress.textContent = ''; return; }
      progress.textContent = 'Preparing preview…';
      try {
        if (!sound && file.size > 64 * 1024 * 1024) throw new Error('Choose a file under 64 MB.');
        const base = file.name.replace(/\.[^.]+$/, '');
        const initialName = (source?.name || (sound ? base.replace(/[_-]+/g, ' ') : base.replace(/[^a-z0-9_]+/gi, '_').toLowerCase())).slice(0, 32);
        const resolvedName = (discovered && initialName.length < 2) ? (noun + '_' + discovered.source.itemID).slice(0, 32) : initialName;
        let initialEmoji = source?.emojiName || '';
        if (sound && !source) {
          const icons = [['laugh|haha', '😂'], ['applause|clap', '👏'], ['cat|meow', '🐱'], ['alert|alarm', '🚨'], ['cheer|party', '🎉']];
          const suggestion = icons.find(([pattern]) => new RegExp(pattern, 'i').test(base));
          if (suggestion || discovered) initialEmoji = suggestion?.[1] || '🔊';
        }
        if (sound && !decoded) decoded = await decodeSound(file);
        if (!current()) return;
        const next = sound ? soundDraft(decoded, host, source, { initialName: resolvedName, initialEmoji })
          : await imageDraft(file, host, source, current);
        if (!current()) return;
        draft = next;
        const nameEl = getNameInput();
        if (!sound && nameEl) nameEl.value = resolvedName;
        progress.textContent = `${queue.length > 1 ? (index + 1) + ' of ' + queue.length + ' · ' : ''}${file.name} · ${formatBytesCompact(file.size)}`;
        if (sound) {
          fileZone?.classList.add('hidden');
          progressRow?.classList.toggle('hidden', queue.length <= 1);
        }
        byID('exprFields').classList.remove('hidden');
        draft.resize?.();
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
          const canSwap = queue.length === 1 && add.disabled && capacityKnown(kind) && (sound ? data.sounds : data.emojis)
            .some(v => !v.managed && !v.isProtected && !isSwiftBotOwned(v) && (sound || !!v.animated === animated));
          if (saveSwap) {
            add.classList.toggle('hidden', !!canSwap);
            saveSwap.classList.toggle('hidden', !canSwap);
            saveSwap.disabled = !canSwap;
          }
          byID('exprDestination').textContent = !capacityKnown(kind) ? 'Server capacity unavailable. You can still save to the Vault.'
            : canSwap ? 'All matching slots are full. Save privately or review a swap before changing Discord.'
            : add.disabled ? 'No available slot. Save to Vault and swap later.'
            : sound ? `Save privately in the Vault or publish to ${server}.`
            : `Save to Vault keeps this private. Add to server also publishes it on ${server}.`;
        } else {
          byID('exprDestination').textContent = member ? 'Eligible members can preview and vote while this awaits review.'
            : revision ? 'The previous version stays in the Vault. Live sounds stay unchanged.'
            : pack ? 'Review each file before adding it to the collection.' : '';
        }
        refreshIcons();
      } catch (error) {
        if (current()) {
          progressRow?.classList.remove('hidden');
          progress.textContent = error.name === 'EncodingError' ? 'This browser cannot decode the file. Try another format.' : error.message;
        }
      }
    }
    function choose(list) {
      if (list.length > (multiple ? 100 : 1)) return editorFeedback(multiple ? 'Choose up to 100 files.' : 'Choose one file at a time.');
      const files = Array.from(list);
      if (!files.length || confirmingDiscard) return;
      const replace = decoded => {
        queue = files;
        index = 0;
        load(decoded);
      };
      if (!sound || !draft) return replace();
      // Keep the live draft and its audio intact while checking a replacement.
      const token = ++generation;
      const current = () => token === generation && !closed && drop.isConnected && !confirmingDiscard;
      decodeSound(files[0]).then(decoded => {
        if (current() && !requestDiscard(() => replace(decoded))) replace(decoded);
      }, error => {
        if (current()) editorFeedback(error.name === 'EncodingError'
          ? 'Cannot decode the replacement. Choose another file. Your edit is unchanged.' : error.message);
      });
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
    skip.onclick = () => {
      const advance = () => { index++; load(); };
      if (!requestDiscard(advance)) advance();
    };
    batch.onclick = async () => {
      const remaining = queue.slice(index);
      const defaults = sound ? 'the first 5.2 seconds of each clip' : 'a centred square crop';
      if (await confirmDialog({ title: 'Save remaining files to Vault?',
        message: `${server} · ${remaining.length} files. Save this edit and use ${defaults} for the rest. Nothing will be published. ${remaining.map(f => f.name).join(', ')}`,
        confirmLabel: 'Save to Vault' })) submit(batch, false, true);
    };
    function submit(button, publish, all = false) {
      if (discovered && !byID('exprRights').checked) return editorFeedback('Review the source licence and confirm your rights.', byID('exprRights'));
      if (draft?.validate && !draft.validate()) return;
      const nameEl = getNameInput();
      const clean = (nameEl?.value || '').trim();
      if (!draft || clean.length < 2 || (!sound && !/^[a-z0-9_]{2,32}$/i.test(clean))) {
        return editorFeedback(sound ? 'Enter a name of 2–32 characters.' : 'Use 2–32 letters, numbers or underscores.', nameEl);
      }
      generation++; // Ignore pending replacement decodes once a save starts.
      const next = all ? queue.length : index + 1;
      let warning = '', replacementID;
      commitEditor(button, async () => {
        do {
          if (!draft) throw new Error('Check the file preview or skip this file.');
          const curName = (getNameInput()?.value || '').trim();
          const payload = { action: member ? 'submit' : review ? 'approve' : 'import', guildID, kind, name: curName,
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
          if (index + 1 >= next) removeGuard();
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
          filters.clear(); filtersOpen = false; searchQuery = ''; activeCollectionID = ''; selectedIDs.clear();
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
    if (!rows.length) return `<div class="ub-empty glass"><div class="ub-empty-title">No submissions yet</div>
      <div class="ub-empty-sub">${member ? 'Submitted files and their review status will appear here.' : board.policy?.enabled ? 'New emoji and sounds from members appear here for review.' : 'Enable submissions to let members suggest and vote on files.'}</div></div>`;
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
        ${readOnly ? '' : member ? vote : pending ? admin : ''}</div>`;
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

  async function openRenameSuggestionsModal(targetID) {
    const kind = destination === 'soundboard' ? 'sound' : 'emoji';
    const guildID = selectedGuildID;
    showModal('Review suggested renames', `
      <p class="ub-help">Checking ${kind === 'emoji' ? 'emoji' : 'soundboard'} names on this Mac…</p>`, `
      <button class="secondary-action" type="button" data-action="hideModal">Close</button>`);
    const loading = byID('modalBody').firstElementChild;
    try {
      const res = await postJSON('/api/expressions/analyze-names', { guildID, kind, targetID });
      if (!loading.closest('#modalOverlay.active') || selectedGuildID !== guildID) return;
      const suggestions = (res?.suggestions || []).filter(s => !targetID || s.targetID === targetID);
      if (!suggestions.length) {
        showModal('Review suggested renames', `<p class="ub-help">No name suggestions are available right now.</p>`,
          `<button class="primary-action" type="button" data-action="hideModal">Done</button>`);
        return;
      }
      showModal('Review suggested renames', `
        <p class="ub-help">${suggestions.some(s => s.source === 'apple_intelligence') ? 'Includes suggestions from Apple Intelligence.' : 'Suggestions generated on this Mac.'} Choose a suggestion or edit the name before applying it.</p>
        <div class="expr-rename-list">
          ${suggestions.map((s) => `
            <div class="expr-rename-card" data-sug-id="${escapeHTML(s.targetID)}" data-sug-cur="${escapeHTML(s.currentName)}">
              <div class="expr-rename-head">
                <strong>${kind === 'emoji' ? `:${escapeHTML(s.currentName)}:` : escapeHTML(s.currentName)}</strong>
                <span class="expr-usage-sub">${escapeHTML(s.reason)}</span>
              </div>
              <div class="expr-rename-chips">
                ${(s.suggestedNames || []).map(cand => `<button type="button" class="mini-btn" data-pick="${escapeHTML(cand)}">${kind === 'emoji' ? `:${escapeHTML(cand)}:` : escapeHTML(cand)}</button>`).join('')}
              </div>
              <div class="expr-rename-edit">
                <input class="field-input expr-rename-custom ub-flex-fill" aria-label="New name for ${escapeHTML(s.currentName)}" value="${escapeHTML(s.suggestedNames?.[0] || '')}" maxlength="32">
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
        card.querySelectorAll('[data-pick]').forEach((btn) => btn.addEventListener('click', () => {
          if (customInput) customInput.value = btn.dataset.pick;
        }));
        card.querySelector('.expr-rename-dismiss')?.addEventListener('click', async e => {
          const button = e.currentTarget;
          button.disabled = true;
          const dismissKey = `${kind}:${targetID}:${curName.toLowerCase()}`;
          const ok = await runAction({ action: 'dismissNameSuggestion', guildID: selectedGuildID, id: dismissKey }, 'Suggestion dismissed');
          if (ok && card.closest('#modalOverlay.active')) {
            card.remove();
            if (!byID('modalBody').querySelector('[data-sug-id]')) hideModal();
          } else button.disabled = false;
        });
        card.querySelector('.expr-rename-apply')?.addEventListener('click', async (e) => {
          const nextName = (customInput?.value || '').trim();
          if (!nextName) return;
          if (selectedGuildID !== guildID) return;
          // The sound edit endpoint updates both fields and defaults missing volume to 100%.
          const volume = kind === 'sound' ? data.sounds.find(item => item.id === targetID)?.volume : undefined;
          if (kind === 'sound' && !Number.isFinite(volume)) {
            customInput.setCustomValidity('Refresh the soundboard to check the current volume before renaming.');
            customInput.reportValidity();
            return;
          }
          const button = e.currentTarget;
          button.disabled = true;
          const ok = await runAction({
            action: kind === 'emoji' ? 'renameEmoji' : 'updateSound',
            guildID, id: targetID, name: nextName, volume
          }, 'Renamed');
          if (ok && card.closest('#modalOverlay.active')) {
            card.remove();
            if (!byID('modalBody').querySelector('[data-sug-id]')) hideModal();
          } else button.disabled = false;
        });
      });
    } catch {
      if (!loading.closest('#modalOverlay.active')) return;
      showModal('Review suggested renames', `<p class="ub-help">Could not run name analysis right now. Core expression management continues to work normally.</p>`,
        `<button class="primary-action" type="button" data-action="hideModal">Close</button>`);
    }
  }

  // Derive individual actions from the same inventory and constraints used by
  // the library. Opening the panel does not request AI or contact Discord.
  function recommendations(kind, items, archived, insights, readOnly) {
    const emoji = kind === 'emoji';
    const prefix = selectedGuildID + '/' + kind + '/';
    const dismissed = new Set(userPrefs.dismissedExpressions || []);
    const rows = [];
    let hidden = 0;
    function add(action, item, title, reason, label, replacement) {
      const context = action === 'names' ? item.name : action === 'backup' ? '' : item?.uses30d;
      const key = prefix + [action, item?.id, context, replacement?.id].join('/');
      if (dismissed.has(key)) { hidden++; return; }
      rows.push({ key, action, item, title, reason, label, replacement });
    }
    const live = items.filter(item => !item.managed && item.available !== false);
    const quiet = live.filter(item => !item.isProtected && !item.isFavourite && !isSwiftBotOwned(item)
      && Number.isFinite(item.uses30d) && item.uses30d <= 2)
      .sort((a, b) => a.uses30d - b.uses30d || a.totalUses - b.totalUses);
    const capacity = insights.find(i => i.kind === 'capacity');
    const popular = archived.filter(item => !item.isProtected && item.totalUses > 0)
      .sort((a, b) => b.totalUses - a.totalUses);
    const bySlot = new Map();
    for (const saved of popular) {
      const slot = emoji && !!saved.animated;
      if (!bySlot.has(slot)) bySlot.set(slot, saved);
    }
    const outgoing = quiet.find(asset => (bySlot.get(emoji && !!asset.animated)?.totalUses ?? 0) > asset.uses30d);
    const incoming = outgoing && bySlot.get(emoji && !!outgoing.animated);
    if (incoming && !readOnly) {
      add('swap', outgoing, 'Consider a swap',
        `${usageLabel(outgoing, emoji)}. ${incoming.name} had ${incoming.totalUses} recorded ${emoji ? 'uses' : 'plays'} before archiving. The swap uses the same slot.`,
        'Review swap', incoming);
    }
    if (!readOnly) {
      for (const item of live.filter(i => i.poorNameReason)) {
        add('names', item, 'Clarify the name', item.poorNameReason, 'Suggest names');
      }
      for (const item of quiet) {
        const full = !hasRoom(kind, item.animated);
        add('archive', item, full ? 'Reclaim a slot' : 'Review low activity',
          `${usageLabel(item, emoji)}. ${full ? 'This slot type is full. ' : ''}Moving this ${kind} to the Vault frees one server slot and keeps a copy.`, 'Review move');
      }
      for (const item of live.filter(i => !i.isBackedUp)) {
        add('backup', item, 'Save a backup', 'This item is only on Discord. Save a copy on this Mac without changing the server.', 'Back up');
      }
    } else if (quiet.length) {
      add('quiet', null, 'Review low activity', `${quiet.length} with two or fewer recorded ${emoji ? 'uses' : 'plays'} in 30 days.`, 'Sort by usage');
    }
    if (capacity && (readOnly || !quiet.length)) add('capacity', null, capacity.title, capacity.detail, 'Review usage');
    for (const insight of insights.filter(i => i.actionType === 'open_vault')) {
      add(insight.id, null, insight.title, insight.detail, 'Open Vault');
    }
    return { rows, hidden, prefix };
  }

  function openRecommendations(model, activity, kind) {
    const { rows, hidden, prefix } = model;
    const asset = item => `<div class="expr-recommended-asset">
      ${kind === 'emoji' ? emojiArt(item) : '<i class="lucide" data-lucide="audio-waveform"></i>'}
      <strong>${escapeHTML(item.name)}</strong>
    </div>`;
    showModal('Recommendations', `
      <p class="ub-help is-flush">${activity == null ? 'Usage totals are unavailable.' : activity + (kind === 'emoji' ? ' uses across server emojis in 30 days, including SwiftBot items.' : ' recorded plays in 30 days. Only plays in SwiftBot’s voice channel count.')}</p>
      <div class="expr-rename-list">
        ${rows.map(({ item, title, reason, label, replacement, action }, index) => `
          <div class="expr-rename-card" data-recommendation="${escapeHTML(action)}">
            <strong>${escapeHTML(title)}</strong>
            ${item ? `<div class="expr-comparison">${asset(item)}${replacement ? `<i class="lucide" data-lucide="arrow-right" aria-label="Replace with"></i>${asset(replacement)}` : ''}</div>` : ''}
            <span class="ub-help is-flush">${escapeHTML(reason)}</span>
            <div class="expr-bulk-actions">
              <button type="button" class="secondary-action" data-review-recommendation="${index}">${escapeHTML(label)}</button>
              <button type="button" class="tertiary-action" data-dismiss-recommendation="${index}">Dismiss</button>
            </div>
          </div>`).join('') || '<div class="ub-empty">No pending recommendations.</div>'}
      </div>`, `
      ${hidden ? `<button type="button" class="secondary-action" id="exprRestoreIdeas">Show dismissed (${hidden})</button>` : ''}
      <button class="primary-action" type="button" data-action="hideModal">Done</button>`);
    function updateDismissals(keys, index) {
      userPrefs.dismissedExpressions = keys.slice(-200);
      saveUserPrefs();
      const scroll = byID('modalBody').querySelector('.expr-rename-list').scrollTop;
      renderExpressionsView({ resultsOnly: true });
      byID('exprCardInsights').click();
      const list = byID('modalBody').querySelector('.expr-rename-list');
      list.scrollTop = scroll;
      const buttons = list.querySelectorAll('[data-dismiss-recommendation]');
      (buttons[Math.min(index, buttons.length - 1)] || byID('exprRestoreIdeas'))?.focus({ preventScroll: true });
    }
    refreshIcons();
    byID('exprRestoreIdeas')?.addEventListener('click', () =>
      updateDismissals(userPrefs.dismissedExpressions.filter(key => !key.startsWith(prefix)), 0));
    byID('modalBody').querySelectorAll('[data-dismiss-recommendation]').forEach(button => {
      button.onclick = () => {
        const index = Number(button.dataset.dismissRecommendation);
        updateDismissals([...(userPrefs.dismissedExpressions || []), rows[index].key], index);
      };
    });
    byID('modalBody').querySelectorAll('[data-review-recommendation]').forEach(button => {
      button.onclick = async () => {
        const { action, item, replacement } = rows[Number(button.dataset.reviewRecommendation)];
        if (action === 'backup') {
          await commitEditor(button, () => postJSON(actionPath, backupRequest(item, kind)), refreshExpressions);
          return;
        }
        hideModal();
        if (action === 'swap') reviewReplacement(kind, item, replacement.id);
        else if (action === 'names') openRenameSuggestionsModal(item.id);
        else if (action === 'archive') reviewArchive(item, kind);
        else if (action === 'quiet' || action === 'capacity') {
          sortMode = 'least_used';
          changeLibrary('server', '');
        } else changeLibrary('vault', '', action === 'restore_popular' ? 'archived' : 'all');
      };
    });
  }

  function reviewArchive(item, kind) {
    const server = data.servers.find(s => s.id === selectedGuildID)?.name || 'this server';
    const payload = { action: kind === 'emoji' ? 'archiveEmoji' : 'archiveSound', guildID: selectedGuildID,
      id: item.id, name: item.name, animated: !!item.animated, volume: item.volume, emojiID: item.emojiID, emojiName: item.emojiName };
    const warning = isSwiftBotOwned(item) ? ' SwiftBot posts may fall back to plain text until you reinstall the emoji.' : '';
    confirmDestructive('Move to Vault?', `Save <strong>${escapeHTML(item.name)}</strong> in the Vault, then remove it from <strong>${escapeHTML(server)}</strong> on Discord?${warning}`,
      'Move to Vault', () => runAction(payload, 'Moved to Vault', true));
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
    const server = data.servers.find(s => s.id === selectedGuildID)?.name || 'this server';
    const source = isVault ? `Backup from ${escapeHTML(backupSource(item))}. ` : `On ${escapeHTML(server)}. `;
    confirmDestructive(`Delete ${label} permanently?`, source + warning + effect, 'Delete permanently',
      () => runAction(payload, 'Deleted', true));
  }

  // ---- Filtering & Sorting ----

  function getFilteredItems(list, isEmoji) {
    const query = searchQuery.trim().toLowerCase();
    const q = isEmoji ? query.replace(/^:|:$/g, '') : query;
    return list.filter((item) => {
      if (isEmoji && !showSwiftBotManaged && isSwiftBotOwned(item)) return false;
      if (q && ![item.name, item.creatorName, item.source?.title, item.source?.provider, item.source?.author,
        ...(item.previousNames || [])].some(value => value?.toLowerCase().includes(q))) return false;
      if (filters.has('unused') && item.uses30d !== 0) return false;
      if (filters.has('favourites') && !item.isFavourite) return false;
      if (filters.has('protected') && !item.isProtected) return false;
      if (filters.has('unbacked') && (item.managed || item.isBackedUp)) return false;
      if (filters.has('archived') && item.isOnServer) return false;
      if (filters.has('static') && item.animated) return false;
      if (filters.has('animated') && !item.animated) return false;
      return true;
    }).sort((a, b) => {
      if (sortMode === 'least_used') return ((a.uses30d || 0) - (b.uses30d || 0)) || ((a.totalUses || 0) - (b.totalUses || 0)) || a.name.localeCompare(b.name);
      if (sortMode === 'recent') {
        const ta = a.lastUsedAt ? new Date(a.lastUsedAt).getTime() : 0;
        const tb = b.lastUsedAt ? new Date(b.lastUsedAt).getTime() : 0;
        return (tb - ta) || a.name.localeCompare(b.name);
      }
      if (sortMode === 'backup') {
        const saved = item => subTab === 'vault' ? item.isOnServer : item.isBackedUp || item.managed;
        return Number(!!saved(a)) - Number(!!saved(b)) || a.name.localeCompare(b.name);
      }
      if (sortMode === 'type') {
        const type = item => isEmoji ? Number(!!item.animated) : item.durationSeconds ?? Infinity;
        return type(a) - type(b) || a.name.localeCompare(b.name);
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
      <div class="expr-note">
        <strong>Browse ${escapeHTML(active.map(p => p.name).join(' and '))}</strong>
        <span>Search terms go to the provider. Preview here, then choose Import to edit before saving.</span>
      </div>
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
              ? `<img class="expr-discover-art" loading="lazy" src="${escapeHTML(media)}" alt="">`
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

  function reviewBackup() {
    const guildID = selectedGuildID;
    const server = data.servers.find(s => s.id === guildID)?.name || 'this server';
    const items = [...(data.emojis || []), ...(data.sounds || [])].filter(item => !item.managed && item.available !== false);
    showModal('Back up all to the Vault?', `
      <p class="ub-help">Check ${items.length} available emojis and sounds on <strong>${escapeHTML(server)}</strong> and save missing copies on this Mac. Nothing will be removed from Discord.</p>
      <div class="expr-rename-list">${items.map(x => `<div class="expr-library-head"><strong>${escapeHTML(x.name)}</strong>
        <span class="expr-summary-sub">${x.isBackedUp ? 'Already saved' : 'Needs backup'}</span></div>`).join('')}</div>`,
      cancel + '<button type="button" id="exprBackupConfirm" class="primary-action">Back up all</button>');
    byID('exprBackupConfirm').onclick = e => commitEditor(e.currentTarget,
      () => postJSON(actionPath, { action: 'syncVault', guildID, id: 'all' }), refreshExpressions);
  }

  // Keep the same sample sentence while comparing the visible results. Nothing is sent.
  function tryInChat(items, id) {
    let index = items.findIndex(item => item.id === id);
    if (index < 0) return;
    showModal('Try in chat', `
      <div class="expr-trial">
        <div class="expr-library-head">
          ${items.length > 1 ? '<button type="button" class="icon-btn" id="exprPrev" aria-label="Previous emoji"><i class="lucide" data-lucide="chevron-left"></i></button>' : ''}
          <div id="exprSample" aria-live="polite"></div>
          ${items.length > 1 ? '<button type="button" class="icon-btn" id="exprNext" aria-label="Next emoji"><i class="lucide" data-lucide="chevron-right"></i></button>' : ''}
        </div>
        <div class="expr-chat">
          <strong>You</strong>
          <div><span id="exprSentence"></span> <img alt="" width="24" height="24"></div>
          <span class="badge is-accent"><img alt="" width="16" height="16"> 1</span>
        </div>
        ${input('exprSampleText', 'Sample message', 'text', 'maxlength="180" value="That was close!"')}
      </div>`, '<button type="button" class="primary-action" data-action="hideModal">Done</button>',
      { subtitle: 'Local preview only. Nothing is sent to Discord.' });
    function show(offset) {
      index = (index + offset + items.length) % items.length;
      const item = items[index], url = item.imageURL || item.mediaURL;
      byID('exprSample').innerHTML = `<img class="expr-art" alt="" src="${escapeHTML(url)}">
        <strong>:${escapeHTML(item.name)}:</strong>
        <span class="expr-summary-sub">${index + 1} of ${items.length} · ${escapeHTML(formatLastUsed(item.lastUsedAt))}</span>`;
      byID('modalBody').querySelectorAll('.expr-chat img').forEach(image => { image.src = url; });
    }
    const field = byID('exprSampleText');
    field.oninput = () => { byID('exprSentence').textContent = field.value; };
    field.oninput();
    if (items.length > 1) {
      byID('exprPrev').onclick = () => show(-1);
      byID('exprNext').onclick = () => show(1);
    }
    show(0);
    refreshIcons();
  }

  // ---- Main Render ----

  // Only poll local counts for the visible soundboard. The full inventory read
  // calls Discord and replaces the entire library, including editor metadata.
  let tracking = null;

  function stopTracking() {
    if (!tracking) return;
    SwiftBotLifecycle.cancelViewTimer('expressions', tracking.timer);
    tracking.controller.abort();
    tracking = null;
  }

  function watchSoundUsage(enabled) {
    if (!enabled || tracking?.library !== data) stopTracking();
    if (!enabled || tracking) return;
    const watch = { library: data, controller: new AbortController(), message: 'Checking voice connection…' };
    tracking = watch;
    const guild = selectedGuildID;
    const sounds = data.sounds || [];
    const ids = sounds.map(item => item.id).join(',');
    const url = `/api/expressions/sound-usage?guildId=${encodeURIComponent(guild)}&ids=${encodeURIComponent(ids)}`;
    const active = () => tracking === watch && data === watch.library && currentView === 'expressions' && selectedGuildID === guild;
    async function update() {
      if (!active() || document.hidden || watch.busy) return;
      watch.busy = true;
      try {
        const usage = await SwiftBotAPI.getJSON(url, { signal: watch.controller.signal, timeoutMs: 8000 });
        if (!active() || usage.guildID !== guild) return;
        watch.message = !usage.online ? 'Tracking paused. SwiftBot is offline on this Mac.'
          : usage.channelName ? `Counting plays in ${usage.channelName} only. Previews don’t count.`
          : 'Tracking paused. SwiftBot must be in the same voice channel as the person playing a sound.';
        // Leave an open menu or review dialog intact until the next check.
        if (document.querySelector('#modalOverlay.active, #expressionsWorkspace :popover-open')) return;
        let changed = false;
        for (const item of sounds) {
          const counts = usage.sounds[item.id];
          if (!counts) continue;
          const { totalUses, uses30d, uses60d, uses90d, lastUsedAt = null } = counts;
          const next = { totalUses, uses30d, uses60d, uses90d, lastUsedAt };
          if (!Object.keys(next).some(key => (item[key] ?? null) !== next[key])) continue;
          Object.assign(item, next);
          const copy = item.vaultID && data.vault?.find(v => v.kind === 'sound' && v.id === item.vaultID);
          if (copy) Object.assign(copy, next);
          changed = true;
        }
        if (changed) {
          // Usage sorting can move the focused card or remove it from a filter.
          const results = byID('exprResults');
          const focused = document.activeElement;
          const row = focused.closest('.expr-row');
          const controls = 'button, input, a';
          const index = row ? [...row.querySelectorAll(controls)].indexOf(focused) : -1;
          const id = row?.querySelector('[data-expr-play]')?.dataset.exprPlay;
          const restore = results.contains(focused);
          renderExpressionsView({ resultsOnly: true });
          if (restore) {
            const nextRow = id && results.querySelector(`[data-expr-play="${CSS.escape(id)}"]`)?.closest('.expr-row');
            const target = nextRow?.querySelectorAll(controls)[index] || (focused.id && byID(focused.id));
            (target || byID('exprSearch'))?.focus({ preventScroll: true });
          }
        }
      } catch {
        if (active()) watch.message = 'Couldn’t update play counts. Showing the last available counts.';
      } finally {
        watch.busy = false;
        const note = byID('exprTracking');
        if (active() && note && note.textContent !== watch.message) note.textContent = watch.message;
      }
    }
    watch.timer = SwiftBotLifecycle.setViewInterval('expressions', update, 5000);
    update();
  }

  function previewButton(item) {
    const url = item.mediaURL || item.audioURL || '';
    const playing = playingSoundID === item.id;
    return `<button type="button" class="icon-btn expr-play-btn${playing ? ' is-playing' : ''}"
      data-expr-play="${escapeHTML(item.id)}" data-expr-url="${escapeHTML(url)}" data-expr-vol="${Number(item.volume ?? 1)}"
      aria-label="${playing ? 'Stop preview' : 'Play preview'}" aria-description="${escapeHTML(item.name)}" ${url ? '' : 'disabled'}>
      <i class="lucide" data-lucide="${playing ? 'square' : 'play'}"></i></button>`;
  }

  function emojiArt(item) {
    const url = item.mediaURL || item.imageURL;
    return url ? `<img class="expr-art" src="${escapeHTML(url)}" alt=":${escapeHTML(item.name)}:" loading="lazy">`
      : '<i class="lucide" data-lucide="image-off" aria-label="Preview unavailable"></i>';
  }

  function usageLabel(item, isEmoji) {
    if (!Number.isFinite(item.uses30d)) return 'Usage unknown';
    return `${item.uses30d.toLocaleString()} ${isEmoji ? 'use' : 'play'}${item.uses30d === 1 ? '' : 's'} in 30 days`;
  }

  function backupRequest(item, kind) {
    return { action: kind === 'emoji' ? 'backupEmoji' : 'backupSound', guildID: selectedGuildID,
      id: item.id, name: item.name, animated: !!item.animated, volume: item.volume,
      emojiID: item.emojiID, emojiName: item.emojiName };
  }

  async function backUpOne(item, kind, button) {
    button.disabled = true;
    try {
      return await runAction(backupRequest(item, kind), 'Backed up');
    } finally {
      button.disabled = false;
    }
  }

  function expressionRow(item, { kind, isVaultTab, known, readOnly, listMode, vaultByID }) {
    const isEmoji = kind === 'emoji';
    const checked = selectedIDs.has(item.id);
    const canMutate = !readOnly && !item.managed;
    const id = escapeHTML(item.id);
    const name = escapeHTML(item.name);
    const credit = item.creatorName ? 'by ' + item.creatorName : isVaultTab ? formatBytesCompact(item.byteCount) : '';
    const uses = usageLabel(item, isEmoji);
    const type = isEmoji ? (item.animated ? 'Animated' : 'Static') : item.durationSeconds ? formatDuration(item.durationSeconds) : 'Sound';
    const media = isEmoji
      ? emojiArt(item)
      : `<div class="expr-audio">
          ${previewButton(item)}
          ${listMode ? '' : renderWaveform(item.waveformPeaks)}
          <span>${Math.round(Number(item.volume ?? 1) * 100)}%</span>
        </div>`;
    const status = isVaultTab
      ? (!known ? 'Saved in Vault' : item.isOnServer ? 'On server' : 'Off server')
      : item.managed ? 'Managed by Discord' : item.isBackedUp ? 'Backed up' : 'No backup';
    const source = item.source || vaultByID.get(item.vaultID)?.source;
    const quickAction = !canMutate || !capacityKnown(kind) ? '' : (isVaultTab
      ? (item.isOnServer ? '' : hasRoom(kind, item.animated)
        ? `<button class="mini-btn" type="button" data-add-live="${escapeHTML(item.id)}">Add to server</button>`
        : `<button class="mini-btn" type="button" data-quick-swap-in="${escapeHTML(item.id)}">Swap in</button>`)
      : `<button class="mini-btn" type="button" data-quick-swap-out="${escapeHTML(item.id)}">Swap</button>`);

    const menuHTML = `
      <div class="action-popover" popover="auto">
        ${!isVaultTab && !item.isBackedUp ? `<button class="action-popover-item" type="button" data-act="backup" data-id="${escapeHTML(item.id)}"><i class="lucide" data-lucide="cloud-download"></i> Back up</button>` : ''}
        ${isVaultTab && !isEmoji ? `<button type="button" class="action-popover-item" data-act="versions" data-id="${escapeHTML(item.id)}"><i class="lucide" data-lucide="history"></i> Sound versions…</button>` : ''}
        ${isVaultTab && item.isDuplicate ? `<button type="button" class="action-popover-item" data-act="merge" data-id="${escapeHTML(item.id)}"><i class="lucide" data-lucide="copy"></i> Consolidate duplicates…</button>` : ''}
        ${isVaultTab && !item.isOnServer && hasRoom(kind, item.animated) ? `<button class="action-popover-item" type="button" data-act="swap" data-id="${escapeHTML(item.id)}"><i class="lucide" data-lucide="arrow-left-right"></i> Swap…</button>` : ''}
        <button class="action-popover-item" type="button" data-act="rename" data-id="${escapeHTML(item.id)}"><i class="lucide" data-lucide="pencil"></i> ${isEmoji || isVaultTab ? 'Rename…' : 'Edit name &amp; volume…'}</button>
        <div class="action-popover-sep"></div>
        <button class="action-popover-item" type="button" data-act="favourite" data-id="${escapeHTML(item.id)}"><i class="lucide" data-lucide="star"></i> ${item.isFavourite ? 'Remove favourite' : 'Favourite'}</button>
        <button class="action-popover-item" type="button" data-act="protect" data-id="${escapeHTML(item.id)}"><i class="lucide" data-lucide="shield"></i> ${item.isProtected ? 'Allow rotation' : 'Protect from rotation'}</button>
        <button class="action-popover-item" type="button" data-act="collections" data-id="${escapeHTML(item.id)}"><i class="lucide" data-lucide="folder"></i> Collections…</button>
        <a class="action-popover-item" href="/api/expressions/download?kind=${kind}&id=${encodeURIComponent(item.id)}&guildId=${encodeURIComponent(selectedGuildID)}" download><i class="lucide" data-lucide="download"></i> Download original</a>
        <div class="action-popover-sep"></div>
        ${!isVaultTab ? `<button class="action-popover-item" type="button" data-act="archive" data-id="${id}"><i class="lucide" data-lucide="archive"></i> Move to Vault…</button>` : ''}
        <button class="action-popover-item is-danger" type="button" data-act="delete" data-id="${escapeHTML(item.id)}"><i class="lucide" data-lucide="trash-2"></i> Delete from ${isVaultTab ? 'Vault' : 'server'}…</button>
      </div>`;

    return `
      <article role="listitem" class="expr-row${listMode ? '' : ' glass'}${checked ? ' is-selected' : ''}${playingSoundID === item.id ? ' is-playing' : ''}">
        <div class="expr-stage">
          ${readOnly ? '' : `<input type="checkbox" class="expr-row-check"${canMutate ? '' : ' disabled'} value="${id}"${checked ? ' checked' : ''} aria-label="Select ${name}">`}
          <span class="expr-summary-sub expr-type">${type}</span>
          <div class="expr-media">${media}</div>
          <div class="expr-options">
            ${item.poorNameReason && canMutate ? `<button type="button" class="icon-btn" data-open-renames="${id}" aria-label="Suggest names for ${name}" data-tooltip="Suggest names"><i class="lucide" data-lucide="sparkles"></i></button>` : ''}
            ${canMutate ? `<div class="expr-menu-wrap"><button class="icon-btn" type="button" data-menu-toggle="${id}" aria-label="More actions for ${name}" aria-expanded="false"><i class="lucide" data-lucide="ellipsis"></i></button>${menuHTML}</div>` : ''}
          </div>
        </div>
        <div class="expr-caption">
          <div class="expr-name-line">
            ${!isEmoji && item.emojiName ? `<span class="expr-sound-emoji">${escapeHTML(item.emojiName)}</span>` : ''}
            <strong class="expr-name-text" title="${name}">${isEmoji ? ':' + name + ':' : name}</strong>
            ${item.isFavourite ? '<span class="expr-flag" title="Favourite"><i class="lucide expr-flag-icon is-fav" data-lucide="star"></i><span class="visually-hidden">Favourite</span></span>' : ''}
            ${item.isProtected ? '<span class="expr-flag" title="Protected from rotation"><i class="lucide expr-flag-icon is-protected" data-lucide="shield"></i><span class="visually-hidden">Protected from rotation</span></span>' : ''}
          </div>
          ${credit ? `<span class="expr-summary-sub expr-credit" title="${escapeHTML(credit)}">${escapeHTML(credit)}</span>` : ''}
          ${source ? `<div class="expr-sub-line">${sourceCredit(source)}</div>` : ''}
        </div>
        <div class="expr-activity expr-summary-sub">
          <span>${uses}</span>
          <span>${escapeHTML(formatLastUsed(item.lastUsedAt))}</span>
        </div>
        <div class="expr-location">
          ${!isVaultTab && !item.isBackedUp && canMutate && item.available !== false
            ? `<button class="mini-btn" type="button" data-backup-one="${id}" aria-label="Back up ${name}">Back up</button>`
            : `<i class="lucide" data-lucide="${isVaultTab ? 'archive' : item.isBackedUp ? 'circle-check' : 'cloud-off'}"></i>${status}`}
          ${item.isDuplicate ? '<span class="badge is-danger">Duplicate</span>' : ''}
        </div>
        <div class="expr-actions">
          ${isEmoji ? `<button type="button" class="mini-btn" data-try="${id}">Try in chat</button>` : canMutate ? `<button type="button" class="mini-btn" data-edit-sound="${id}">${isVaultTab ? 'Versions' : 'Name &amp; volume'}</button>` : ''}
          ${quickAction}
        </div></article>`;
  }

  function renderLibraryHeader(headerActions, servers, kind, upload, canUpload) {
    headerActions.innerHTML = `
      ${servers.length ? `
        <select id="exprGuildSelect" class="field-select expr-guild-select" aria-label="Discord server">
          ${servers.map(s => `<option value="${escapeHTML(s.id)}"${s.id === selectedGuildID ? ' selected' : ''}>${escapeHTML(s.name)}</option>`).join('')}
        </select>` : ''}
      ${!canUpload ? '' : `<button type="button" class="primary-action" id="exprUpload" aria-label="${upload}"><i class="lucide" data-lucide="upload"></i><span>Upload<span class="expr-upload-type"> ${kind}</span></span></button>`}
      <button id="exprRefreshBtn" class="icon-btn" type="button" aria-label="Refresh" data-tooltip="Refresh" data-tooltip-pos="bottom"><i class="lucide" data-lucide="refresh-cw"></i></button>`;
    headerActions.querySelector('#exprUpload')?.addEventListener('click', () => openUpload(kind));
    headerActions.querySelector('#exprGuildSelect')?.addEventListener('change', (e) => {
      selectedGuildID = e.currentTarget.value;
      data = null;
      changeLibrary('server', '');
    });
    headerActions.querySelector('#exprRefreshBtn')?.addEventListener('click', async (e) => {
      e.currentTarget.disabled = true;
      const refresh = e.currentTarget;
      await refreshExpressions();
      refresh.disabled = false;
    });
  }

  function librarySummary({ known, isEmoji, onServer, vaultForKind, archivedVault, needsBackup, readOnly }) {
    const slots = (label, used, limit, tone) => {
      const free = Math.max(0, limit - used);
      const pct = limit ? Math.min(100, Math.round(used / limit * 100)) : 100;
      return `<div class="expr-cap-row" title="${used} of ${limit} slots used">
        <div class="expr-cap-meta"><span>${label}</span><strong>${free ? free + ' free' : 'Full'}</strong></div>
        <div class="expr-used">${used} of ${limit} used</div>
        <div class="expr-bar-track" role="meter" aria-label="${label} slots used" aria-valuemin="0" aria-valuemax="${limit}" aria-valuenow="${used}">
          <div class="expr-bar-fill is-${!free ? 'full' : pct >= 85 ? 'warn' : tone}" data-percent="${pct}"></div>
        </div></div>`;
    };
    const ec = data.emojiCapacity, sc = data.soundboardCapacity;
    const capacity = !known ? '<span class="ub-help">Refresh to check available slots.</span>' : isEmoji
      ? slots('Static', ec.staticUsed, ec.staticLimit, 'static') + slots('Animated', ec.animatedUsed, ec.animatedLimit, 'animated')
      : slots('Soundboard', sc.used, sc.limit, 'animated');
    const vaultBytes = vaultForKind.reduce((sum, v) => sum + (v.byteCount || 0), 0);
    return `<div class="page-summary glass expr-overview">
      <div class="expr-cap-bars">${capacity}</div>
      <div class="expr-library-head">
        ${onServer ? `<div class="expr-note">
          <strong>${needsBackup.length ? needsBackup.length + (needsBackup.length === 1 ? ' needs backup' : ' need backup') : 'Backups up to date'}</strong>
          <span class="expr-totals">${data.lastSyncedAt ? 'Last synced ' + escapeHTML(relativeTime(data.lastSyncedAt)) + ' · ' : ''}Originals stay on Discord.</span></div>
          <div class="expr-bulk-actions">
            ${readOnly ? '' : '<button class="mini-btn" type="button" id="exprSyncVaultBtn">Back up all</button>'}
            <button type="button" class="mini-btn" id="exprCardVault">${archivedVault.length ? `Archived (${archivedVault.length})` : 'Vault'}</button>
          </div>` : `<div class="expr-note">
            <strong>Private Vault · ${formatBytesCompact(vaultBytes)}</strong>
            <span>Saved on this Mac across servers. Archived items are off this server.</span></div>
            ${known && archivedVault.length && !activeCollectionID ? `<button class="filter-chip${filters.has('archived') ? ' is-active' : ''}" type="button" data-filter-chip="archived">Archived <span class="filter-chip-count">${archivedVault.length}</span></button>` : ''}`}
      </div>
      ${tracking ? `<span class="expr-summary-sub expr-guidance" id="exprTracking" role="status">${escapeHTML(tracking.message)}</span>`
        : isEmoji && known ? '<span class="expr-summary-sub expr-guidance">Static and animated emojis use separate slots.</span>' : ''}
    </div>`;
  }

  function selectionToolbar({ selected, hidden, visible, visibleSelection, allVisibleSelected, matching, isVaultTab, hasCollections }) {
    return selected.length ? `
      <div class="expr-bulk-bar" role="group" aria-label="Selection actions">
        <span role="status" class="expr-bulk-label">${selected.length} selected${hidden ? ' · ' + hidden + ' hidden' : ''}</span>
        <button class="mini-btn" type="button" id="exprBulkClear">Clear</button>
        ${!hidden && allVisibleSelected && matching.length > visible.length ? `<button type="button" id="exprSelectMatching" class="mini-btn">Select all ${matching.length} matches</button>` : ''}
        ${hidden ? `<button type="button" id="exprVisibleOnly" class="mini-btn">Keep visible only (${visibleSelection.length})</button>` : ''}
        ${hidden ? '<span class="ub-help">Keep only visible items or clear the filters to continue.</span>' : ''}
        <div class="expr-bulk-actions">
          ${!isVaultTab ? `<button class="mini-btn" type="button"${hidden ? ' disabled' : ''} data-bulk="backup">Back up</button><button class="mini-btn" type="button"${hidden ? ' disabled' : ''} data-bulk="archive">Move to Vault</button>` : `<button class="mini-btn is-destructive" type="button"${hidden ? ' disabled' : ''} data-bulk="deleteVault">Delete from Vault</button>`}
          ${hasCollections ? `<button class="mini-btn" type="button"${hidden ? ' disabled' : ''} data-bulk="addToCollection">Add to collection</button>` : ''}
        </div>
      </div>` : '';
  }

  function renderExpressionsView({ resultsOnly = false } = {}) {
    const headerActions = document.getElementById('expressionsHubActions');
    const workspace = document.getElementById('expressionsWorkspace');
    if (!workspace) return;

    if (!data) {
      stopTracking();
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
    const pendingCount = submissions.filter(row => row.status === 'pending').length;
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
    if (!known || !archivedVault.length || activeCollectionID) filters.delete('archived');
    const browsing = subTab === 'vault' || (subTab === 'server' && known);
    watchSoundUsage(!isEmoji && browsing && known && !!selectedGuildID && currentView === 'expressions');
    const upload = `Upload ${kind}`;
    const insights = (isEmoji ? data.emojiInsights : data.soundInsights)?.filter(i =>
      !readOnly || ['open_vault', 'filter_unused'].includes(i.actionType)) || [];
    const advice = browsing && known ? recommendations(kind, liveAll, archivedVault, insights, readOnly) : null;
    const onServer = subTab === 'server';
    const noun = isEmoji ? 'emojis' : 'sounds';
    const needsBackup = liveAll.filter(item => !item.managed && item.available !== false && !item.isBackedUp);
    const activity = liveAll.every(x => Number.isFinite(x.uses30d))
      ? liveAll.reduce((sum, x) => sum + x.uses30d, 0).toLocaleString() : null;
    const activityLabel = activity == null ? 'Usage unavailable' : `${activity} ${isEmoji ? 'uses' : 'plays'} in 30 days`;
    const count = advice?.rows.length || 0;

    if (headerActions && !resultsOnly) {
      renderLibraryHeader(headerActions, servers, kind, upload, !readOnly && !allTypes);
    }
    const summary = browsing
      ? librarySummary({ known, isEmoji, onServer, vaultForKind, archivedVault, needsBackup, readOnly }) : '';

    const inCollection = item => !activeCollectionID || item.collectionIDs?.includes(activeCollectionID);
    const sourceList = (subTab === 'vault' ? (activeCollectionID ? archivedVault : vaultForKind) : liveAll).filter(inCollection);
    const swiftBotHiddenCount = isEmoji ? sourceList.filter(isSwiftBotOwned).length : 0;
    const eligible = item => !readOnly && !item.managed;
    const selected = sourceList.filter(item => eligible(item) && selectedIDs.has(item.id));
    selectedIDs = new Set(selected.map(item => item.id));
    const matches = getFilteredItems(sourceList, isEmoji);
    const filtered = matches.slice(0, shown);
    const listMode = userPrefs.expressionView === 'list';
    if (['server', 'vault'].includes(subTab) && playingSoundID && !filtered.some(item => item.id === playingSoundID)) stopAudio();
    const visible = filtered.filter(eligible);
    const visibleSelection = visible.filter(item => selectedIDs.has(item.id));
    const hidden = selected.length - visibleSelection.length;
    const activeColObj = collections.find(c => c.id === activeCollectionID);

    // The active library owns its own context, filters and results.
    let contentHTML = '';
    if (discovering) {
      contentHTML = discoveryMarkup(kind);
    } else if (!known && subTab === 'server') {
      contentHTML = `<div class="ub-empty glass"><div class="ub-empty-title">${isEmoji ? 'Expressions' : 'Soundboard'} unavailable</div><div class="ub-empty-sub">${escapeHTML(data.error || 'Could not read the soundboard. Refresh to try again. Your Vault is still available.')}</div></div>`;
    } else if (subTab === 'submissions') {
      contentHTML = `<div class="expr-library-head">
        <div class="expr-note"><strong>Member submissions · ${submissions.length}</strong>
        <span>${board.policy?.enabled ? 'Members can submit and vote. Approval ' + (board.policy.publish ? 'publishes to Discord.' : 'saves to the Vault.') : 'Member submissions are off.'}</span></div>
        ${readOnly || !board.policy ? '' : '<button type="button" id="exprPolicy" class="secondary-action">Submission settings</button>'}
        </div>${submissionRows(board, submissions, false, readOnly)}`;
    } else if (subTab === 'collections') {
      const colCards = collections.map(col => {
        const members = [...liveAll, ...archivedVault].filter(x => (x.collectionIDs || []).includes(col.id));
        const liveCount = liveAll.filter(x => x.collectionIDs?.includes(col.id)).length;
        const thumbs = members.slice(0, 5).map(m => isEmoji
          ? `<span class="expr-collection-mini"><img src="${escapeHTML(m.imageURL || m.mediaURL)}" alt=""></span>`
          : `<span class="expr-collection-mini">${escapeHTML(m.emojiName || '🔊')}</span>`).join('');
        return `
          <div class="expr-collection-card glass">
            <div class="expr-collection-top">
              <strong class="expr-collection-title">${escapeHTML(col.name)}</strong>
              ${!readOnly ? `<button class="icon-btn mesh-forget-icon" type="button" data-del-col="${escapeHTML(col.id)}" aria-label="Delete ${escapeHTML(col.name)}" title="Delete collection"><i class="lucide" data-lucide="trash-2"></i></button>` : ''}
            </div>
            <div class="expr-collection-thumbs">${thumbs || '<span class="expr-summary-sub">Choose Collections from an item’s menu to add it here.</span>'}</div>
            <span class="expr-summary-sub">${known ? `${liveCount} on server · ${members.length - liveCount} archived` : members.length + ' saved'}</span>
            <div class="expr-bulk-actions">
              <button class="mini-btn expr-collection-name" type="button" data-open-col="${escapeHTML(col.id)}">Open<span class="visually-hidden"> ${escapeHTML(col.name)}</span></button>
              ${readOnly ? '' : `<div class="expr-pack"><button class="mini-btn" type="button" data-pack="${escapeHTML(col.id)}">Manage pack<span class="visually-hidden"> for ${escapeHTML(col.name)}</span></button></div>`}
            </div>
            ${data.schedules?.some(j => j.collectionID === col.id) ? '<span class="expr-summary-sub">Includes scheduled changes</span>' : ''}
          </div>`;
      }).join('');
      contentHTML = `
        <div class="expr-library-head">
          <div class="expr-note"><div class="ub-group-head"><h2>Collections · ${collections.length}</h2></div>
          <span>Group ${noun} without copying them. Manage a pack to import, export or schedule a release.</span></div>
          ${!readOnly ? '<button id="exprNewColBtn" class="secondary-action" type="button"><i class="lucide" data-lucide="folder-plus"></i> New collection</button>' : ''}
        </div>
        ${collections.length ? `<div class="expr-collections-grid">${colCards}</div>` : `<div class="ub-empty glass"><div class="ub-empty-title">No collections yet</div><div class="ub-empty-sub">Create collections like Gaming, Memes, or Seasonal to group expressions.</div></div>`}`;
    } else {
      const isVaultTab = subTab === 'vault';
      const place = activeColObj?.name || (isEmoji ? 'Emojis' : 'Sounds');
      const allVisibleSelected = visible.length > 0 && visible.length === visibleSelection.length;
      const matching = matches.filter(eligible);

      const bulkBar = selectionToolbar({ selected, hidden, visible, visibleSelection, allVisibleSelected,
        matching, isVaultTab, hasCollections: collections.length > 0 });

      const vaultByID = new Map(vaultForKind.map(item => [item.id, item]));
      const rowsHTML = !filtered.length
        ? `<div class="ub-empty glass expr-list-empty"><div class="ub-empty-title">No ${isEmoji ? 'emojis' : 'soundboard clips'} ${sourceList.length ? 'match' : 'yet'}</div>
          <div class="ub-empty-sub">${sourceList.length ? `${sourceList.length} hidden by your search or filters.` : activeColObj ? 'No items in this collection for this view.' : isVaultTab ? 'Back up expressions or save an upload here.' : 'None configured on this server yet.'}</div>
          ${sourceList.length || activeColObj ? '<button type="button" id="exprResetFilters" class="mini-btn">Clear search and filters</button>' : ''}
          ${!readOnly && !sourceList.length ? `<button type="button" class="secondary-action" id="exprEmptyUpload">${upload}</button>` : ''}</div>`
        : filtered.map(item => expressionRow(item, { kind, isVaultTab, known, readOnly, listMode, vaultByID })).join('');

      contentHTML = `
        <div class="expr-library-head expr-result-heading">
          <div class="ub-group-head" role="status"><h2>${escapeHTML(place)} · ${filtered.length}${matches.length > filtered.length ? ' of ' + matches.length + ' matches' : filtered.length !== sourceList.length ? ' of ' + sourceList.length : ''}</h2></div>
          <div class="expr-bulk-actions">
            ${activeColObj ? `<button type="button" class="mini-btn" data-subtab="${isVaultTab ? 'server' : 'vault'}">${isVaultTab ? 'View on server' : 'View archived'} (${(isVaultTab ? liveAll : archivedVault).filter(inCollection).length})</button>
              <button type="button" class="mini-btn" id="exprClearCol">Exit collection</button>` : ''}
            ${swiftBotHiddenCount ? `<button type="button" class="filter-chip${showSwiftBotManaged ? ' is-active' : ''}" aria-pressed="${showSwiftBotManaged}" id="exprToggleBotManaged" title="SwiftBot expressions" aria-label="${showSwiftBotManaged ? 'Hide' : 'Show'} SwiftBot (${swiftBotHiddenCount})"><i class="lucide" data-lucide="bot"></i><span><span class="expr-asset-count">${showSwiftBotManaged ? 'Hide' : 'Show'} </span><span class="expr-bot-label">SwiftBot </span>(${swiftBotHiddenCount})</span></button>` : ''}
            ${!readOnly && visible.length ? `<label class="expr-selection"><input type="checkbox" id="exprSelectAll"${allVisibleSelected ? ' checked' : ''}> <span>Select ${matches.length > filtered.length ? 'visible' : 'all'}<span class="expr-selection-count"> (${visible.length})</span></span></label>` : ''}
          </div>
        </div>
        ${bulkBar}
        ${filtered.length ? `<div class="expr-gallery${listMode ? ' is-list glass' : ''}" role="list" aria-label="${escapeHTML(place)}">
          ${rowsHTML}</div>` : rowsHTML}
        ${matches.length > filtered.length ? `<div><button class="secondary-action" id="exprMore" type="button">Show ${Math.min(pageSize, matches.length - filtered.length)} more</button></div>` : ''}`;
    }

    // Keep the live search node, selection and composition while filtering.
    const search = workspace.querySelector('#exprSearch');
    const filtering = search && document.activeElement === search && search.value === searchQuery && browsing;
    workspace.className = 'expr-workspace';
    if (filtering || resultsOnly) {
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
            ${browsing && known ? `<div class="expr-bulk-actions">
              <span class="expr-summary-sub expr-totals" id="exprActivity">${activityLabel}</span>
              <button class="mini-btn" id="exprCardInsights" type="button" title="Recommendations">
                <i class="lucide" data-lucide="sparkles"></i><span class="expr-recommend-text">Recommendations</span><span class="expr-short-label">Review</span><span id="exprIdeasLabel">${count}</span><span class="expr-short-label"><span class="visually-hidden">recommendations</span></span></button>
            </div>` : ''}
          </div>

          <div id="exprKindPanel" role="tabpanel">
          ${summary}
          <div class="page-filters-stack">
            <div class="expr-scopes">
            <div class="expr-destinations"><div class="tab-strip" role="tablist" aria-label="Library scope">
              <button type="button" class="tab-strip-btn${subTab === 'server' ? ' active' : ''}" data-subtab="server" role="tab" aria-selected="${subTab === 'server'}"><i class="lucide" data-lucide="radio"></i> <span>On server${known ? `<span class="expr-scope-count"> (${liveAll.length})</span>` : ''}</span></button>
              <button type="button" class="tab-strip-btn${subTab === 'vault' ? ' active' : ''}" data-subtab="vault" role="tab" aria-selected="${subTab === 'vault'}"><i class="lucide" data-lucide="archive"></i> <span>Vault<span class="expr-scope-count"> (${vaultForKind.length})</span></span></button>
              <button type="button" class="tab-strip-btn${subTab === 'collections' ? ' active' : ''}" data-subtab="collections" role="tab" aria-selected="${subTab === 'collections'}"><i class="lucide" data-lucide="folder"></i> Collections (${collections.length})</button>
              <button type="button" class="tab-strip-btn${subTab === 'submissions' ? ' active' : ''}" data-subtab="submissions" role="tab" aria-selected="${subTab === 'submissions'}"><i class="lucide" data-lucide="inbox"></i> Submissions${submissions.length ? ` (${submissions.length})` : ''}</button>
              ${!readOnly && data.providers ? `<button type="button" class="tab-strip-btn${discovering ? ' active' : ''}" data-subtab="discover" role="tab" aria-selected="${discovering}"><i class="lucide" data-lucide="compass"></i> Discover</button>` : ''}
            </div></div>
            <div class="expr-scope-jump">
              <select class="field-select" id="exprScopeJump" aria-label="More library destinations${pendingCount ? `, ${pendingCount} pending submissions` : ''}">
                <option value="" disabled selected>${pendingCount ? `${pendingCount} pending` : 'More'}</option>
              </select>
            </div>
            </div>
            ${browsing ? `
              <div class="page-filters-row expr-tools">
                <label class="search-field"><i class="lucide" data-lucide="search"></i><input id="exprSearch" type="search" value="${escapeHTML(searchQuery)}" placeholder="Search ${onServer ? 'server' : 'Vault'} ${noun}…" aria-label="Search expressions"></label>
                <select id="exprSort" class="field-select" aria-label="Sort expressions">
                  <option value="most_used"${sortMode === 'most_used' ? ' selected' : ''}>Most used</option>
                  <option value="least_used"${sortMode === 'least_used' ? ' selected' : ''}>Least used</option>
                  <option value="recent"${sortMode === 'recent' ? ' selected' : ''}>Recently used</option>
                  <option value="name"${sortMode === 'name' ? ' selected' : ''}>Name (A–Z)</option>
                  <option value="type"${sortMode === 'type' ? ' selected' : ''}>${isEmoji ? 'Type' : 'Duration'}</option>
                  <option value="backup"${sortMode === 'backup' ? ' selected' : ''}>${onServer ? 'Backup status' : 'Off server first'}</option>
                </select>
                <button class="secondary-action" id="exprFiltersToggle" type="button" aria-controls="exprFilters" aria-label="Filters${filters.size ? ' (' + filters.size + ')' : ''}" aria-expanded="${filtersOpen}" title="Filters"><i class="lucide" data-lucide="sliders-horizontal"></i><span class="expr-filters-text">Filters</span>${filters.size ? ' (' + filters.size + ')' : ''}</button>
                <div class="segmented" id="exprLayout" role="radiogroup" aria-label="Library layout">
                  ${[['Grid', 'layout-grid'], ['List', 'list']].map(([label, icon]) => {
                    const checked = listMode === (label === 'List');
                    return `<button class="${checked ? 'active' : ''}" type="button" id="expr${label}" role="radio" aria-checked="${checked}" aria-label="${label} view" title="${label} view"><i class="lucide" data-lucide="${icon}"></i></button>`;
                  }).join('')}
                </div>
              </div>
              <div id="exprFilters" class="page-filters-row${filtersOpen ? '' : ' hidden'}">
                ${filters.size ? '<button type="button" id="exprClearFilters" class="tertiary-action">Clear filters</button>' : ''}
                ${[['favourites', 'Favourites'], ['protected', 'Protected'], ['unused', isEmoji ? 'Unused in 30 days' : 'No plays recorded in 30 days'],
                  ...(onServer ? [['unbacked', 'No backup']] : []),
                  ...(isEmoji ? [['static', 'Static'], ['animated', 'Animated']] : [])
                ].map(([key, label]) => `<button type="button" class="filter-chip${filters.has(key) ? ' is-active' : ''}" data-filter-chip="${key}">${label}</button>`).join('')}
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
      const jump = byID('exprScopeJump');
      workspace.querySelectorAll('.expr-destinations [data-subtab]').forEach(tab => {
        jump.add(new Option(tab.textContent.trim(), tab.dataset.subtab));
      });
      jump.onchange = () => {
        const tab = byID('expr-' + jump.value);
        jump.value = '';
        tab?.click();
        if (tab?.isConnected) tab.focus({ preventScroll: true });
      };
      workspace.querySelectorAll('[role=tablist]').forEach(group => {
        const panel = workspace.querySelector(group.matches('.segmented') ? '#exprKindPanel' : '#exprResults');
        group.querySelectorAll('[role=tab]').forEach(tab => {
          tab.id = 'expr-' + (tab.dataset.dest || tab.dataset.subtab);
          tab.setAttribute('aria-controls', panel.id);
          if (tab.classList.contains('active')) panel.setAttribute('aria-labelledby', tab.id);
        });
        bindChoiceKeys(group);
        if (group.matches('.tab-strip')) {
          const tab = group.querySelector('[aria-selected=true]');
          const strip = group.parentElement;
          if (tab && strip.scrollWidth > strip.clientWidth) {
            const left = tab.offsetLeft - group.offsetLeft;
            strip.scrollLeft = left + tab.offsetWidth <= strip.clientWidth + 1
              ? 0 : left - (strip.clientWidth - tab.offsetWidth) / 2;
          }
        }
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
            btn.focus({ preventScroll: true });
            return;
          }
          if (destination === btn.dataset.dest) return;
          destination = btn.dataset.dest;
          changeLibrary('server', '');
          btn.focus({ preventScroll: true });
        };
      });
      byID('exprCardVault')?.addEventListener('click', () => {
        changeLibrary('vault', '', archivedVault.length ? 'archived' : 'all');
        byID('expr-vault')?.focus({ preventScroll: true });
      });
      byID('exprSyncVaultBtn')?.addEventListener('click', () => reviewBackup());
      if (byID('exprLayout')) bindRadioChoices(byID('exprLayout'), choice => {
        userPrefs.expressionView = choice.id === 'exprList' ? 'list' : 'grid';
        saveUserPrefs();
        renderExpressionsView();
        byID(choice.id).focus({ preventScroll: true });
      });
      byID('exprFiltersToggle')?.addEventListener('click', e => {
        filtersOpen = !filtersOpen;
        byID('exprFilters').classList.toggle('hidden', !filtersOpen);
        e.currentTarget.setAttribute('aria-expanded', String(filtersOpen));
      });
      byID('exprClearFilters')?.addEventListener('click', () => {
        filters.clear();
        renderExpressionsView();
        byID('exprFiltersToggle')?.focus();
      });
      workspace.querySelector('#exprNewColBtn')?.addEventListener('click', () => openCreateCollectionModal());
      workspace.querySelectorAll('[data-filter-chip]').forEach(btn => btn.addEventListener('click', () => {
        const f = btn.dataset.filterChip;
        if (f === 'animated') filters.delete('static');
        if (f === 'static') filters.delete('animated');
        if (filters.has(f)) filters.delete(f); else filters.add(f);
        renderExpressionsView();
        workspace.querySelector(`[data-filter-chip="${f}"]`)?.focus({ preventScroll: true });
      }));

      workspace.querySelector('#exprSearch')?.addEventListener('input', (e) => {
        shown = pageSize;
        searchQuery = e.currentTarget.value;
        renderExpressionsView();
      });
      workspace.querySelector('#exprSort')?.addEventListener('change', (e) => {
        sortMode = e.currentTarget.value;
        renderExpressionsView();
        byID('exprSort')?.focus({ preventScroll: true });
      });

    }

    const ideas = byID('exprCardInsights');
    if (ideas) {
      ideas.onclick = () => openRecommendations(advice, activity, kind);
      if (resultsOnly) {
        byID('exprActivity').textContent = activityLabel;
        byID('exprIdeasLabel').textContent = count;
      }
    }
    workspace.querySelectorAll('[data-subtab]').forEach(btn => {
      btn.onclick = () => {
        if (btn.dataset.subtab === 'discover' && discovering) return;
        if (btn.dataset.subtab === 'discover') startDiscovery();
        else changeLibrary(btn.dataset.subtab, btn.dataset.subtab === 'submissions' ? '' : activeCollectionID);
        byID('expr-' + subTab)?.focus({ preventScroll: true });
      };
    });
    workspace.querySelectorAll('[data-percent]').forEach(bar => { bar.style.width = bar.dataset.percent + '%'; });
    byID('exprClearCol')?.addEventListener('click', () => changeLibrary(subTab, ''));
    byID('exprToggleBotManaged')?.addEventListener('click', () => {
      showSwiftBotManaged = !showSwiftBotManaged;
      renderExpressionsView();
      byID('exprToggleBotManaged')?.focus({ preventScroll: true });
    });
    // Collections cards
    workspace.querySelectorAll('[data-open-col]').forEach(card => card.addEventListener('click', (e) => {
      if (e.target.closest('[data-del-col]')) return;
      const hasLive = liveAll.some(x => x.collectionIDs?.includes(card.dataset.openCol));
      const hasSaved = archivedVault.some(x => x.collectionIDs?.includes(card.dataset.openCol));
      changeLibrary(!hasLive && hasSaved ? 'vault' : 'server', card.dataset.openCol);
    }));
    workspace.querySelectorAll('[data-del-col]').forEach(btn => btn.addEventListener('click', () => {
      const col = collections.find(c => c.id === btn.dataset.delCol);
      const payload = { action: 'deleteCollection', guildID: selectedGuildID, id: col.id };
      confirmDestructive('Delete collection?', `Remove <strong>${escapeHTML(col.name)}</strong> and its memberships across all servers? All assets stay on the server and in the Vault.`,
        'Delete collection', () => runAction(payload, 'Collection deleted', true));
    }));

    // Expanding results keeps every ID about to be acted on inspectable.
    byID('exprMore')?.addEventListener('click', () => {
      const previous = shown;
      shown += pageSize;
      renderExpressionsView();
      const firstNew = workspace.querySelectorAll('.expr-row')[previous];
      firstNew?.querySelector('input:enabled, button:enabled')?.focus();
    });
    byID('exprSelectMatching')?.addEventListener('click', () => {
      shown = matches.length;
      selectedIDs = new Set(matches.filter(eligible).map(item => item.id));
      renderExpressionsView();
      byID('exprBulkClear')?.focus({ preventScroll: true });
    });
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
    byID('exprBulkClear')?.addEventListener('click', () => {
      selectedIDs.clear();
      renderExpressionsView();
      (byID('exprSelectAll') || byID('exprSearch'))?.focus();
    });
    workspace.querySelector('#exprVisibleOnly')?.addEventListener('click', () => {
      selectedIDs = new Set(visibleSelection.map(item => item.id));
      renderExpressionsView();
      (byID('exprBulkClear') || byID('exprSearch'))?.focus();
    });
    workspace.querySelectorAll('[data-bulk]').forEach(btn => btn.addEventListener('click', () => {
      const op = btn.dataset.bulk;
      if (readOnly || hidden || !selected.length || (op !== 'addToCollection' && (subTab === 'vault') !== (op === 'deleteVault'))) return;
      const payload = { action: 'bulkAction', guildID: selectedGuildID, id: op, kind, itemIDs: selected.map(item => item.id) };
      if (op === 'addToCollection') return openCollectionsModal(kind, null, payload);
      if (op === 'backup') {
        showModal('Back up selected items?', `<p class="ub-help"><strong>${escapeHTML(currentServerName)}</strong> · ${selected.length} selected</p>
          <p class="ub-help">${selected.map(x => escapeHTML(x.name)).join(', ')}</p>
          <p class="ub-help">Save copies in the Vault. The originals stay on Discord.</p>`,
          cancel + '<button type="button" id="exprBackupConfirm" class="primary-action">Back up</button>');
        byID('exprBackupConfirm').onclick = e => commitEditor(e.currentTarget,
          () => postJSON(actionPath, payload), () => {
            if (payload.guildID !== selectedGuildID) return;
            payload.itemIDs.forEach(id => selectedIDs.delete(id));
            return refreshExpressions();
          });
        return;
      }
      const deleting = op === 'deleteVault';
      const effect = deleting ? 'Permanently delete these backups? Live copies stay on Discord.' :
        'Back up these items and remove the live copies from Discord?' +
        (selected.some(isSwiftBotOwned) ? ' SwiftBot posts may fall back to plain text until you reinstall the emoji.' : '');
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
      searchQuery = ''; filters.clear(); filtersOpen = false;
      renderExpressionsView();
      byID('exprSearch')?.focus();
    });
    bind('[data-open-renames]', btn => openRenameSuggestionsModal(btn.dataset.openRenames));
    bind('[data-backup-one]', btn => {
      const item = liveAll.find(asset => asset.id === btn.dataset.backupOne);
      if (item && !readOnly && !item.managed) backUpOne(item, kind, btn);
    });
    bind('[data-try]', btn => tryInChat(filtered, btn.dataset.try));
    bind('[data-edit-sound]', btn => {
      const item = filtered.find(x => x.id === btn.dataset.editSound);
      if (subTab === 'vault') openVersions(item); else openRenameModal(kind, item, false);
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
    workspace.ondragover = readOnly ? null : e => {
      e.preventDefault();
      if (!allTypes && e.dataTransfer.types.includes('Files')) workspace.classList.add('is-dragging');
    };
    workspace.ondragleave = e => {
      if (!workspace.contains(e.relatedTarget)) workspace.classList.remove('is-dragging');
    };
    workspace.ondrop = readOnly ? null : e => {
      e.preventDefault();
      workspace.classList.remove('is-dragging');
      if (!e.dataTransfer.files.length) return;
      if (allTypes) return setMessage('Choose Emojis or Soundboard before dropping files.', 'error');
      openUpload(kind, { files: e.dataTransfer.files });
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
        await backUpOne(item, kind, btn);
      } else if (act === 'archive') {
        reviewArchive(item, kind);
      } else if (act === 'versions') {
        openVersions(item);
      } else if (act === 'merge') {
        consolidate(item);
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
        stopTracking();
        stopDiscovery();
        if (discovery?.anchor) { discovery = null; subTab = 'server'; }
        stopAudio();
        swapState = null;
      }
    });
  }
})();
