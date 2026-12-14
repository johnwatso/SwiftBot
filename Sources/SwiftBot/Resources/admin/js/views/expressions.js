// Expressions Library view module:
// Emojis & Soundboard destinations, each with On server | Vault | Collections,
// deterministic bidirectional Swap drawer, bulk actions, audio waveform previews,
// direct Vault audio import, and optional on-demand on-device AI naming.

(function () {
  let data = null;
  let destination = 'emojis'; // 'emojis' | 'soundboard'
  let subTab = 'server';      // 'server' | 'vault' | 'collections'
  let selectedGuildID = '';
  let searchQuery = '';
  let filterMode = 'all';     // 'all' | 'unused' | 'favourites' | 'protected' | 'static' | 'animated' | 'unbacked'
  let sortMode = 'most_used';
  let activeCollectionID = '';
  let showSwiftBotManaged = false;
  let selectedIDs = new Set();
  let openMenuID = null;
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

  function togglePlayAudio(id, url, volume) {
    if (playingSoundID === id) { stopAudio(); updatePlayingUI(); return; }
    if (!url) return;
    stopAudio();
    const audio = new Audio(url);
    audio.volume = Math.min(1, Math.max(0, Number(volume ?? 1)));
    activeAudio = audio;
    playingSoundID = id;
    updatePlayingUI();
    audio.addEventListener('ended', () => { stopAudio(); updatePlayingUI(); });
    audio.addEventListener('error', () => { stopAudio(); updatePlayingUI(); });
    audio.play().catch(() => { stopAudio(); updatePlayingUI(); });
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

  async function loadExpressions(guildID) {
    const query = guildID ? `?guildId=${encodeURIComponent(guildID)}` : '';
    const json = await SwiftBotAPI.getJSON(`/api/expressions${query}`, { channel: 'expressions' });
    if (!json) return null;
    data = json;
    if (json.selectedGuildID) selectedGuildID = json.selectedGuildID;
    return data;
  }

  async function runAction(payload, successLabel = 'Saved') {
    try {
      await postJSON('/api/expressions/action', payload);
      if (typeof showSaveStatus === 'function') showSaveStatus('saved', successLabel);
      await loadExpressions(selectedGuildID);
      renderExpressionsView();
      return true;
    } catch (err) {
      let message = 'That didn’t work.';
      try { message = JSON.parse(err.message).error || message; } catch {}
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

  function openSwapModal(direction, kind, anchorID) {
    swapState = { direction, kind, anchorID, selectedCandidateID: '', showAll: false, search: '' };
    const candidates = computeSwapCandidates(swapState);
    if (candidates.length) swapState.selectedCandidateID = candidates[0].item.id;
    openMenuID = null;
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

    const readOnly = !!data.isFailoverManagedNode;
    const currentServerName = (data.servers || []).find(s => s.id === selectedGuildID)?.name || 'this server';
    const allCandidates = computeSwapCandidates(swapState);
    const q = (swapState.search || '').trim().toLowerCase();
    const filteredCandidates = q
      ? allCandidates.filter(c => String(c.item.name || '').toLowerCase().includes(q) || String(c.reason || '').toLowerCase().includes(q))
      : allCandidates;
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

    const bodyHTML = `
      <div class="expr-swap-modal-body">
        <p class="ub-help" style="margin:0;">${swapState.direction === 'in'
          ? `Add this ${noun} to <strong>${escapeHTML(currentServerName)}</strong> by swapping with an existing one.`
          : `Replace this active ${noun} with one stored in your Vault.`}</p>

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

        <div class="expr-swap-divider"><i class="lucide" data-lucide="arrow-up-down"></i></div>

        <div>
          <div class="expr-drawer-section-label">
            <span>${q ? `Matching ${swapState.direction === 'in' ? 'active' : 'Vault'} items (${filteredCandidates.length})` : 'Suggested swaps'}</span>
            <span>${swapState.direction === 'in' ? 'Sorted by least used' : 'Sorted by best fit'}</span>
          </div>
          <input id="exprSwapSearch" class="field-input" type="search" value="${escapeHTML(swapState.search || '')}" placeholder="${swapState.direction === 'in' ? 'Search active server items…' : 'Search Vault archive…'}" aria-label="Search swap candidates" style="margin-bottom:8px;">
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
            ${hiddenCount > 0 ? `<button id="exprSwapShowAll" class="expr-rename-hint" type="button" style="margin-top:8px;">Other options (${hiddenCount} more) →</button>` : ''}
          ` : `<div class="ub-empty" style="padding:14px;"><div class="ub-empty-sub">${q ? 'No matching items found.' : `No compatible ${isEmoji ? (anchor.animated ? 'animated ' : 'static ') : ''}${noun}s available to swap.`}</div></div>`}
        </div>

        <div class="expr-swap-safe">
          <i class="lucide" data-lucide="shield-check"></i>
          <div>
            <strong>It’s safe to swap</strong>
            The removed ${noun} is backed up to your Vault automatically before it’s removed from Discord. Recreating an expression on Discord assigns a new Discord ID.
          </div>
        </div>
      </div>`;

    const footerHTML = `
      <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
      <button id="exprSwapConfirm" class="primary-action" type="button" ${readOnly || !swapState.selectedCandidateID ? 'disabled' : ''}><i class="lucide" data-lucide="arrow-left-right"></i> Swap &amp; Add</button>`;

    showModal('Swap Expression', bodyHTML, footerHTML);
    refreshIcons();

    const overlay = document.getElementById('modalOverlay');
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
      if (swapState) { swapState.selectedCandidateID = r.value; renderSwapModal(); }
    }));
    overlay?.querySelectorAll('[data-expr-play]').forEach(btn => btn.addEventListener('click', (e) => {
      e.preventDefault();
      e.stopPropagation();
      togglePlayAudio(btn.dataset.exprPlay, btn.dataset.exprUrl, btn.dataset.exprVol);
    }));
    overlay?.querySelector('#exprSwapConfirm')?.addEventListener('click', async (e) => {
      if (!swapState || !swapState.selectedCandidateID) return;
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
      <p class="ub-help" style="margin-top:0;">${isEmoji ? 'Emoji names must be 2–32 letters, numbers, or underscores.' : 'Sound names must be 2–32 characters.'}</p>
      <label class="mesh-field"><span class="field-label">Name</span>
        <input id="exprRenameInput" class="field-input" value="${escapeHTML(item.name)}" minlength="2" maxlength="32" autocomplete="off" spellcheck="false">
      </label>
      ${!isEmoji && !isVault ? `
      <label class="mesh-field" style="margin-top:12px;">
        <span class="field-label">Volume (<span id="exprVolLbl">${Math.round(Number(item.volume ?? 1) * 100)}%</span>)</span>
        <input id="exprVolInput" type="range" min="0" max="100" value="${Math.round(Number(item.volume ?? 1) * 100)}" style="width:100%;">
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

  function openCollectionsModal(kind, item) {
    const collections = (data?.collections || []).filter(c => !c.kind || c.kind === kind);
    const current = new Set(item.collectionIDs || []);
    showModal(`Collections for ${kind === 'emoji' ? `:${item.name}:` : item.name}`, `
      ${collections.length ? `
        <div class="expr-rename-list">
          ${collections.map(c => `
            <label class="expr-swap-option" style="cursor:pointer;">
              <input type="checkbox" value="${escapeHTML(c.id)}"${current.has(c.id) ? ' checked' : ''}>
              <span class="expr-swap-opt-name">${escapeHTML(c.name)}</span>
            </label>`).join('')}
        </div>` : '<p class="ub-help" style="margin-top:0;">No collections yet. Create one below.</p>'}
      <div style="display:flex;gap:8px;margin-top:12px;">
        <input id="exprNewColInline" class="field-input" placeholder="New collection name…" maxlength="40" style="flex:1;">
        <button id="exprAddColInline" class="secondary-action" type="button">Create</button>
      </div>`, `
      <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
      <button id="exprSaveCols" class="primary-action" type="button">Save</button>`);
    document.getElementById('exprAddColInline')?.addEventListener('click', async () => {
      const val = (document.getElementById('exprNewColInline')?.value || '').trim();
      if (!val) return;
      await runAction({ action: 'createCollection', guildID: selectedGuildID, id: 'new', name: val, kind }, 'Collection created');
      openCollectionsModal(kind, item);
    });
    document.getElementById('exprSaveCols')?.addEventListener('click', async (e) => {
      const checked = Array.from(document.querySelectorAll('#modalOverlay input[type="checkbox"]:checked')).map(cb => cb.value);
      e.currentTarget.disabled = true;
      hideModal();
      await runAction({ action: 'setItemCollections', guildID: selectedGuildID, id: item.id, kind, collectionIDs: checked }, 'Collections updated');
    });
  }

  function openCreateCollectionModal() {
    const kind = destination === 'soundboard' ? 'sound' : 'emoji';
    showModal('New collection', `
      <p class="ub-help" style="margin-top:0;">Group related ${destination === 'soundboard' ? 'soundboard clips' : 'emojis'} without duplicating stored assets.</p>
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

  function openImportSoundModal() {
    showModal('Import sound to Vault', `
      <p class="ub-help" style="margin-top:0;">Add an MP3 or OGG audio clip (max 512 KB) directly to your local Vault without publishing it to Discord yet.</p>
      <label class="mesh-field"><span class="field-label">Audio file (MP3 or OGG, ≤ 512 KB)</span>
        <input id="exprImportFile" class="field-input" type="file" accept="audio/mpeg,audio/ogg,.mp3,.ogg">
      </label>
      <label class="mesh-field" style="margin-top:10px;"><span class="field-label">Clip name</span>
        <input id="exprImportName" class="field-input" placeholder="e.g. Vine Boom" maxlength="32">
      </label>
      <div style="display:flex;gap:10px;margin-top:10px;">
        <label class="mesh-field" style="flex:1;"><span class="field-label">Emoji (optional)</span>
          <input id="exprImportEmoji" class="field-input" placeholder="🔊" maxlength="8">
        </label>
        <label class="mesh-field" style="flex:1;"><span class="field-label">Volume (<span id="exprImportVolLbl">100%</span>)</span>
          <input id="exprImportVol" type="range" min="0" max="100" value="100" style="width:100%;">
        </label>
      </div>`, `
      <span id="exprModalHint" class="modal-hint"></span>
      <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
      <button id="exprImportSave" class="primary-action" type="button">Import to Vault</button>`);
    const fileInput = document.getElementById('exprImportFile');
    const nameInput = document.getElementById('exprImportName');
    const volInput = document.getElementById('exprImportVol');
    volInput?.addEventListener('input', () => {
      const lbl = document.getElementById('exprImportVolLbl');
      if (lbl) lbl.textContent = `${volInput.value}%`;
    });
    fileInput?.addEventListener('change', () => {
      const file = fileInput.files?.[0];
      if (file && nameInput && !nameInput.value.trim()) {
        nameInput.value = file.name.replace(/\.[^.]+$/, '').replace(/[_-]+/g, ' ').slice(0, 32);
      }
    });
    document.getElementById('exprImportSave')?.addEventListener('click', async (e) => {
      const file = fileInput?.files?.[0];
      const name = (nameInput?.value || '').trim();
      const hint = document.getElementById('exprModalHint');
      if (!file) { hint.textContent = 'Choose an MP3 or OGG file.'; return; }
      if (file.size > 512 * 1024) { hint.textContent = 'File exceeds Discord’s 512 KB limit.'; return; }
      if (name.length < 2 || name.length > 32) { hint.textContent = 'Name must be 2–32 characters.'; return; }
      e.currentTarget.disabled = true;
      const reader = new FileReader();
      reader.onload = async () => {
        const result = String(reader.result || '');
        const base64 = result.includes(',') ? result.split(',')[1] : result;
        hideModal();
        await runAction({
          action: 'importSoundToVault',
          guildID: selectedGuildID,
          id: 'import',
          name,
          volume: Number(volInput?.value ?? 100) / 100,
          emojiName: (document.getElementById('exprImportEmoji')?.value || '').trim() || null,
          mimeType: file.type || (file.name.endsWith('.mp3') ? 'audio/mpeg' : 'audio/ogg'),
          audioBase64: base64
        }, 'Imported to Vault');
      };
      reader.readAsDataURL(file);
    });
  }

  async function openRenameSuggestionsModal() {
    const kind = destination === 'soundboard' ? 'sound' : 'emoji';
    showModal('Review suggested renames', `
      <p class="ub-help" style="margin-top:0;">Analysing unclear ${kind === 'emoji' ? 'emoji' : 'soundboard'} names using <strong>${escapeHTML(data?.aiProviderLabel || 'Apple Intelligence (On-Device)')}</strong>…</p>`, `
      <button class="secondary-action" type="button" data-action="hideModal">Close</button>`);
    try {
      const res = await postJSON('/api/expressions/analyze-names', { guildID: selectedGuildID, kind });
      const suggestions = res?.suggestions || [];
      if (!suggestions.length) {
        showModal('Review suggested renames', `<p class="ub-help" style="margin-top:0;">All ${kind === 'emoji' ? 'emoji' : 'soundboard'} names look clear. Nothing needs renaming.</p>`,
          `<button class="primary-action" type="button" data-action="hideModal">Done</button>`);
        return;
      }
      showModal('Review suggested renames', `
        <p class="ub-help" style="margin-top:0;">Analysed on-device via <strong>${escapeHTML(res.aiProviderLabel || 'Apple Intelligence (On-Device)')}</strong>. Nothing is renamed without your approval.</p>
        <div class="expr-rename-list">
          ${suggestions.map((s) => `
            <div class="expr-rename-card" data-sug-id="${escapeHTML(s.targetID)}" data-sug-cur="${escapeHTML(s.currentName)}">
              <div style="display:flex;justify-content:space-between;align-items:center;gap:8px;">
                <strong>${kind === 'emoji' ? `:${escapeHTML(s.currentName)}:` : escapeHTML(s.currentName)}</strong>
                <span class="expr-usage-sub">${escapeHTML(s.reason)}</span>
              </div>
              <div class="expr-rename-chips">
                ${(s.suggestedNames || []).map((cand, idx) => `<button type="button" class="expr-rename-pick${idx === 0 ? ' is-selected' : ''}" data-pick="${escapeHTML(cand)}">${kind === 'emoji' ? `:${escapeHTML(cand)}:` : escapeHTML(cand)}</button>`).join('')}
              </div>
              <div style="display:flex;gap:8px;align-items:center;">
                <input class="field-input expr-rename-custom" value="${escapeHTML(s.suggestedNames?.[0] || '')}" maxlength="32" style="flex:1;">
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
      showModal('Review suggested renames', `<p class="ub-help" style="margin-top:0;">Could not run name analysis right now. Core expression management continues to work normally.</p>`,
        `<button class="primary-action" type="button" data-action="hideModal">Close</button>`);
    }
  }

  function openInsightsModal(insights) {
    showModal('Suggestions & insights', `
      ${insights.length ? `
        <div class="expr-rename-list">
          ${insights.map(ins => `
            <div class="expr-rename-card">
              <div style="display:flex;justify-content:space-between;align-items:center;gap:10px;">
                <div>
                  <strong style="font-size:13.5px;">${escapeHTML(ins.title)}</strong>
                  <div class="expr-usage-sub" style="margin-top:2px;">${escapeHTML(ins.detail)}</div>
                </div>
                <button class="secondary-action" type="button" data-insight-action="${escapeHTML(ins.actionType)}">${escapeHTML(ins.actionLabel)}</button>
              </div>
            </div>`).join('')}
        </div>` : '<p class="ub-help" style="margin-top:0;">Everything looks healthy — no suggestions right now.</p>'}`, `
      <button class="primary-action" type="button" data-action="hideModal">Done</button>`);
    document.querySelectorAll('[data-insight-action]').forEach((btn) => btn.addEventListener('click', async () => {
      const act = btn.dataset.insightAction;
      hideModal();
      if (act === 'filter_unused') { subTab = 'server'; filterMode = 'unused'; renderExpressionsView(); }
      else if (act === 'open_vault') { subTab = 'vault'; filterMode = 'all'; renderExpressionsView(); }
      else if (act === 'sync_vault') { await runAction({ action: 'syncVault', guildID: selectedGuildID, id: 'all' }, 'Vault synced'); }
      else if (act === 'review_renames') { await openRenameSuggestionsModal(); }
    }));
  }

  function confirmArchiveBotEmoji(kind, item) {
    showModal(`Move SwiftBot emoji :${item.name}: to Vault?`, `
      <div class="expr-swap-warn" style="margin-bottom:10px;">
        <i class="lucide" data-lucide="triangle-alert"></i>
        <div>
          <strong>Used by SwiftBot</strong>
          This emoji was added by SwiftBot (such as a Game Tracker rank badge). Removing it from Discord may cause SwiftBot posts to fall back to plain text until you reinstall rank emojis.
        </div>
      </div>
      <p class="ub-help" style="margin:0;">A backup copy will be saved in your Vault before removing it from Discord.</p>`, `
      <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
      <button id="exprArchiveBotConfirm" class="primary-action is-destructive" type="button">Move to Vault anyway</button>`);
    refreshIcons();
    document.getElementById('exprArchiveBotConfirm')?.addEventListener('click', async (e) => {
      e.currentTarget.disabled = true;
      hideModal();
      await runAction({ action: kind === 'emoji' ? 'archiveEmoji' : 'archiveSound', guildID: selectedGuildID, id: item.id, name: item.name, animated: !!item.animated }, 'Moved to Vault');
    });
  }

  function confirmDelete(kind, item, isVault) {
    const label = kind === 'emoji' ? `:${item.name}:` : `"${item.name}"`;
    const botWarn = (!isVault && isSwiftBotOwned(item)) ? `
      <div class="expr-swap-warn" style="margin-bottom:10px;">
        <i class="lucide" data-lucide="triangle-alert"></i>
        <div>
          <strong>Used by SwiftBot</strong>
          This emoji was added by SwiftBot (such as a Game Tracker rank badge). Deleting it may cause SwiftBot posts to fall back to plain text until you reinstall rank emojis.
        </div>
      </div>` : '';
    showModal(`Delete ${label} permanently?`, `
      ${botWarn}
      <p class="ub-help" style="margin-top:0;">${isVault
        ? 'Removes this backup file permanently from your local Vault. Any live copy currently on Discord is not affected.'
        : 'Removes this expression from Discord. If you want to keep a copy first, use Move to Vault instead.'}</p>`, `
      <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
      <button id="exprDelConfirm" class="primary-action is-destructive" type="button">Delete permanently</button>`);
    refreshIcons();
    document.getElementById('exprDelConfirm')?.addEventListener('click', async (e) => {
      e.currentTarget.disabled = true;
      hideModal();
      const action = isVault ? 'deleteVaultItem' : (kind === 'emoji' ? 'deleteEmoji' : 'deleteSound');
      await runAction({ action, guildID: selectedGuildID, id: item.id }, 'Deleted');
    });
  }

  // ---- Filtering & Sorting ----

  function getFilteredItems(list, isEmoji) {
    const q = searchQuery.trim().toLowerCase();
    return list.filter((item) => {
      if (isEmoji && !showSwiftBotManaged && isSwiftBotOwned(item)) return false;
      if (activeCollectionID && !(item.collectionIDs || []).includes(activeCollectionID)) return false;
      if (q && !String(item.name || '').toLowerCase().includes(q) && !String(item.creatorName || '').toLowerCase().includes(q)) return false;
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

  // ---- Main Render ----

  function renderExpressionsView() {
    const headerActions = document.getElementById('expressionsHubActions');
    const workspace = document.getElementById('expressionsWorkspace');
    if (!workspace) return;

    if (!data) {
      workspace.className = 'expr-workspace';
      workspace.innerHTML = '<div class="placeholder">Loading Expressions…</div>';
      loadExpressions(selectedGuildID)
        .then(() => { if (currentView === 'expressions') renderExpressionsView(); })
        .catch(() => { workspace.innerHTML = '<div class="placeholder">Expressions could not be loaded right now.</div>'; });
      return;
    }

    const isEmoji = destination === 'emojis';
    const kind = isEmoji ? 'emoji' : 'sound';
    const servers = data.servers || [];
    const readOnly = !!data.isFailoverManagedNode;
    const currentServerName = servers.find(s => s.id === selectedGuildID)?.name || 'this server';
    const emojis = data.emojis || [];
    const sounds = data.sounds || [];
    const liveAll = isEmoji ? emojis : sounds;
    const vaultForKind = (data.vault || []).filter(v => v.kind === kind);
    const archivedVault = vaultForKind.filter(v => !v.isOnServer);
    const collections = (data.collections || []).filter(c => !c.kind || c.kind === kind);
    const insights = isEmoji ? (data.emojiInsights || []) : (data.soundInsights || []);
    const unbackedTotal = emojis.filter(e => !e.managed && !e.isBackedUp).length + sounds.filter(s => !s.isBackedUp).length;

    // Header actions: Server selector, Backup all, Refresh
    if (headerActions) {
      headerActions.innerHTML = `
        ${servers.length ? `
          <select id="exprGuildSelect" class="field-select expr-guild-select" aria-label="Discord server">
            ${servers.map(s => `<option value="${escapeHTML(s.id)}"${s.id === selectedGuildID ? ' selected' : ''}>${escapeHTML(s.name)}</option>`).join('')}
          </select>` : ''}
        ${!readOnly && selectedGuildID ? `<button id="exprSyncVaultBtn" class="secondary-action" type="button" title="Back up all active emojis and soundboard clips to the Vault"><i class="lucide" data-lucide="cloud-download"></i> Backup all${unbackedTotal > 0 ? ` (${unbackedTotal})` : ''}</button>` : ''}
        <button id="exprRefreshBtn" class="icon-btn" type="button" aria-label="Refresh" data-tooltip="Refresh" data-tooltip-pos="bottom"><i class="lucide" data-lucide="refresh-cw"></i></button>`;
      headerActions.querySelector('#exprGuildSelect')?.addEventListener('change', (e) => {
        selectedGuildID = e.currentTarget.value;
        selectedIDs.clear(); swapState = null; stopAudio(); data = null;
        renderExpressionsView();
      });
      headerActions.querySelector('#exprSyncVaultBtn')?.addEventListener('click', async (e) => {
        e.currentTarget.disabled = true;
        await runAction({ action: 'syncVault', guildID: selectedGuildID, id: 'all' }, 'Vault synced');
      });
      headerActions.querySelector('#exprRefreshBtn')?.addEventListener('click', async (e) => {
        e.currentTarget.disabled = true;
        await loadExpressions(selectedGuildID).catch(() => {});
        renderExpressionsView();
      });
    }

    // Summary Card 1: Capacity (Static & Animated separated for Emojis)
    const ec = data.emojiCapacity || { staticUsed: 0, staticLimit: 50, animatedUsed: 0, animatedLimit: 50 };
    const sc = data.soundboardCapacity || { used: 0, limit: 8 };
    const capacityCard = isEmoji ? (() => {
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
          <div class="expr-summary-value">${sc.used} <span style="font-size:14px;font-weight:500;color:var(--muted);">/ ${sc.limit}</span></div>
          <div class="expr-bar-track"><div class="expr-bar-fill ${pct >= 100 ? 'is-full' : pct >= 85 ? 'is-warn' : 'is-animated'}" style="width:${pct}%"></div></div>
          <div class="expr-summary-sub">${avail} soundboard slot${avail === 1 ? '' : 's'} available</div>
        </div>`;
    })();

    // Summary Card 2: Vault library
    const vaultBytes = vaultForKind.reduce((sum, v) => sum + (v.byteCount || 0), 0);
    const vaultCard = `
      <div class="expr-summary-card glass is-clickable" id="exprCardVault" role="button" tabindex="0">
        <div class="expr-summary-head"><span class="expr-summary-head-left"><i class="lucide" data-lucide="layers"></i> Vault library</span><i class="lucide" data-lucide="chevron-right" style="width:14px;height:14px;"></i></div>
        <div class="expr-summary-value">${vaultForKind.length}</div>
        <div class="expr-summary-sub">${archivedVault.length} archived off-server · ${formatBytesCompact(vaultBytes)}</div>
      </div>`;

    // Summary Card 3: Suggestions & recent activity
    const uses30d = liveAll.reduce((sum, x) => sum + (x.uses30d || 0), 0);
    const insightsCard = `
      <div class="expr-summary-card glass is-clickable" id="exprCardInsights" role="button" tabindex="0">
        <div class="expr-summary-head"><span class="expr-summary-head-left"><i class="lucide" data-lucide="sparkles"></i> Suggestions &amp; activity</span><i class="lucide" data-lucide="chevron-right" style="width:14px;height:14px;"></i></div>
        <div class="expr-summary-value">${insights.length ? `${insights.length} <span style="font-size:14px;font-weight:500;color:var(--muted);">suggestion${insights.length === 1 ? '' : 's'}</span>` : `${uses30d.toLocaleString()} <span style="font-size:14px;font-weight:500;color:var(--muted);">uses (30d)</span>`}</div>
        <div class="expr-summary-sub">${insights.length ? `${uses30d.toLocaleString()} ${isEmoji ? 'uses' : 'plays'} in 30d · Review cleanup &amp; renames` : (isEmoji ? 'Library looks tidy across all slots' : 'Tracked while SwiftBot is connected to voice')}</div>
      </div>`;

    // Contextual action chips
    const unclearCount = liveAll.filter(x => x.poorNameReason).length;
    const unusedCount = liveAll.filter(x => !x.managed && !x.isProtected && !isSwiftBotOwned(x) && (x.uses30d || 0) === 0).length;
    const swiftBotHiddenCount = isEmoji ? (subTab === 'vault' ? vaultForKind : liveAll).filter(isSwiftBotOwned).length : 0;
    const activeColObj = collections.find(c => c.id === activeCollectionID);

    // Main table or Collections content
    let contentHTML = '';
    if (data.error && subTab === 'server') {
      contentHTML = `<div class="ub-empty glass"><div class="ub-empty-title">Expressions unavailable</div><div class="ub-empty-sub">${escapeHTML(data.error)}</div></div>`;
    } else if (subTab === 'collections') {
      const colCards = collections.map(col => {
        const members = [...liveAll, ...archivedVault].filter(x => (x.collectionIDs || []).includes(col.id));
        const thumbs = members.slice(0, 5).map(m => isEmoji
          ? `<span class="expr-collection-mini"><img src="${escapeHTML(m.imageURL || m.mediaURL)}" alt=""></span>`
          : `<span class="expr-collection-mini">${escapeHTML(m.emojiName || '🔊')}</span>`).join('');
        return `
          <div class="expr-collection-card glass" data-open-col="${escapeHTML(col.id)}">
            <div class="expr-collection-top">
              <span class="expr-collection-name">${escapeHTML(col.name)}</span>
              ${!readOnly ? `<button class="icon-btn mesh-forget-icon" type="button" data-del-col="${escapeHTML(col.id)}" aria-label="Delete ${escapeHTML(col.name)}" title="Delete collection"><i class="lucide" data-lucide="trash-2"></i></button>` : ''}
            </div>
            <div class="expr-collection-thumbs">${thumbs || '<span class="expr-usage-sub">No items yet</span>'}</div>
            <div class="expr-summary-sub">${members.length} ${isEmoji ? (members.length === 1 ? 'emoji' : 'emojis') : (members.length === 1 ? 'clip' : 'clips')}</div>
          </div>`;
      }).join('');
      contentHTML = `
        <div style="display:flex;justify-content:space-between;align-items:center;">
          <div class="expr-summary-sub">Organise ${isEmoji ? 'emojis' : 'soundboard clips'} into reusable groups without duplicating stored assets.</div>
          ${!readOnly ? '<button id="exprNewColBtn" class="primary-action" type="button"><i class="lucide" data-lucide="folder-plus"></i> New collection</button>' : ''}
        </div>
        ${collections.length ? `<div class="expr-collections-grid">${colCards}</div>` : `<div class="ub-empty glass"><div class="ub-empty-title">No collections yet</div><div class="ub-empty-sub">Create collections like Gaming, Memes, or Seasonal to group expressions.</div></div>`}`;
    } else {
      const isVaultTab = subTab === 'vault';
      const sourceList = isVaultTab ? vaultForKind : liveAll;
      const filtered = getFilteredItems(sourceList, isEmoji);
      const maxUses = Math.max(1, ...filtered.map(x => x.uses30d || 0));
      const allVisibleSelected = filtered.length > 0 && filtered.every(x => selectedIDs.has(x.id));

      const bulkBar = selectedIDs.size > 0 ? `
        <div class="expr-bulk-bar">
          <span class="expr-bulk-label">${selectedIDs.size} selected</span>
          <div class="expr-bulk-actions">
            ${!isVaultTab ? `<button class="secondary-action" type="button" data-bulk="backup">Back up</button><button class="secondary-action" type="button" data-bulk="archive">Move to Vault</button>` : `<button class="secondary-action is-destructive" type="button" data-bulk="deleteVault">Delete from Vault</button>`}
            ${collections.length ? `<button class="secondary-action" type="button" data-bulk="addToCollection">Add to collection</button>` : ''}
            <button class="secondary-action" type="button" id="exprBulkClear">Clear</button>
          </div>
        </div>` : '';

      const rowsHTML = !filtered.length
        ? `<div class="ub-empty" style="padding:32px 16px;"><div class="ub-empty-title">No ${isEmoji ? 'emojis' : 'soundboard clips'} match</div><div class="ub-empty-sub">${sourceList.length ? 'Try clearing your search or filter.' : (isVaultTab ? 'Back up expressions from your server to store them here.' : 'None configured on this server yet.')}</div></div>`
        : filtered.map((item) => {
            const checked = selectedIDs.has(item.id);
            const canMutate = !readOnly && !item.managed;
            const mediaURL = item.mediaURL || item.imageURL || item.audioURL || '';
            const leading = isEmoji
              ? `<span class="expr-thumb"><img src="${escapeHTML(mediaURL)}" alt=":${escapeHTML(item.name)}:" loading="lazy"></span>`
              : `<button class="icon-btn expr-play-btn${playingSoundID === item.id ? ' is-playing' : ''}" type="button" data-expr-play="${escapeHTML(item.id)}" data-expr-url="${escapeHTML(mediaURL)}" data-expr-vol="${item.volume ?? 1}" aria-label="${playingSoundID === item.id ? 'Stop preview' : 'Play preview'}" ${mediaURL ? '' : 'disabled'}><i class="lucide" data-lucide="${playingSoundID === item.id ? 'square' : 'play'}"></i></button>`;
            const typeCol = isEmoji
              ? `<span class="badge">${item.animated ? 'Animated' : 'Static'}</span>`
              : `<div style="display:grid;gap:3px;">${renderWaveform(item.waveformPeaks)}<span class="expr-usage-sub">${formatDuration(item.durationSeconds)} · ${Math.round(Number(item.volume ?? 1) * 100)}%</span></div>`;
            const pct = Math.round(((item.uses30d || 0) / maxUses) * 100);
            const usageCol = `
              <div class="expr-usage-cell">
                <span class="expr-usage-top">${(item.uses30d || 0).toLocaleString()} ${isEmoji ? 'uses' : 'plays'}</span>
                <div class="expr-bar-track"><div class="expr-bar-fill" style="width:${(item.uses30d || 0) > 0 ? Math.max(8, pct) : 0}%"></div></div>
                <span class="expr-usage-sub">${escapeHTML(formatLastUsed(item.lastUsedAt))}</span>
              </div>`;

            // Clearly distinguish Server presence vs Backup status — never conflated.
            const serverBadge = isVaultTab
              ? (item.isOnServer ? operationalStatusBadge('healthy', 'On server') : operationalStatusBadge('disabled', 'In Vault'))
              : operationalStatusBadge('healthy', 'On server');
            const backupBadge = isVaultTab
              ? (item.isDuplicate ? '<span class="badge is-warn"><i class="lucide" data-lucide="copy"></i> Duplicate</span>' : `<span class="badge">${formatBytesCompact(item.byteCount)}</span>`)
              : (item.isBackedUp
                  ? '<span class="badge"><i class="lucide" data-lucide="cloud-check"></i> Backed up</span>'
                  : '<span class="badge is-warn"><i class="lucide" data-lucide="cloud-off"></i> Not backed up</span>');

            const quickAction = !canMutate ? '' : (isVaultTab
              ? (item.isOnServer ? '' : `<button class="mini-btn" type="button" data-quick-swap-in="${escapeHTML(item.id)}"><i class="lucide" data-lucide="arrow-left-right"></i> Swap in</button>`)
              : `<button class="mini-btn" type="button" data-quick-swap-out="${escapeHTML(item.id)}"><i class="lucide" data-lucide="arrow-left-right"></i> Swap</button>`);

            const menuOpen = openMenuID === item.id;
            const menuHTML = menuOpen ? `
              <div class="expr-menu" role="menu">
                ${!isVaultTab && !item.isBackedUp ? `<button class="expr-menu-item" type="button" data-act="backup" data-id="${escapeHTML(item.id)}"><i class="lucide" data-lucide="cloud-download"></i> Back up</button>` : ''}
                ${!isVaultTab ? `<button class="expr-menu-item" type="button" data-act="archive" data-id="${escapeHTML(item.id)}"><i class="lucide" data-lucide="archive"></i> Move to Vault</button>` : ''}
                ${isVaultTab && !item.isOnServer ? `<button class="expr-menu-item" type="button" data-act="restore" data-id="${escapeHTML(item.id)}"><i class="lucide" data-lucide="upload"></i> Add to server</button>` : ''}
                <button class="expr-menu-item" type="button" data-act="swap" data-id="${escapeHTML(item.id)}"><i class="lucide" data-lucide="arrow-left-right"></i> Swap…</button>
                <button class="expr-menu-item" type="button" data-act="rename" data-id="${escapeHTML(item.id)}"><i class="lucide" data-lucide="pencil"></i> ${isEmoji || isVaultTab ? 'Rename…' : 'Edit name &amp; volume…'}</button>
                <div class="expr-menu-sep"></div>
                <button class="expr-menu-item" type="button" data-act="favourite" data-id="${escapeHTML(item.id)}"><i class="lucide" data-lucide="star"></i> ${item.isFavourite ? 'Remove favourite' : 'Favourite'}</button>
                <button class="expr-menu-item" type="button" data-act="protect" data-id="${escapeHTML(item.id)}"><i class="lucide" data-lucide="shield"></i> ${item.isProtected ? 'Allow rotation' : 'Protect from rotation'}</button>
                <button class="expr-menu-item" type="button" data-act="collections" data-id="${escapeHTML(item.id)}"><i class="lucide" data-lucide="folder"></i> Collections…</button>
                <a class="expr-menu-item" href="/api/expressions/download?kind=${kind}&id=${encodeURIComponent(item.id)}&guildId=${encodeURIComponent(selectedGuildID)}" download><i class="lucide" data-lucide="download"></i> Download original</a>
                <div class="expr-menu-sep"></div>
                <button class="expr-menu-item is-danger" type="button" data-act="delete" data-id="${escapeHTML(item.id)}"><i class="lucide" data-lucide="trash-2"></i> Delete permanently</button>
              </div>` : '';

            return `
              <div class="expr-row${checked ? ' is-selected' : ''}${playingSoundID === item.id ? ' is-playing' : ''}">
                <input type="checkbox" class="expr-row-check" value="${escapeHTML(item.id)}"${checked ? ' checked' : ''} aria-label="Select ${escapeHTML(item.name)}">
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
                      ${item.poorNameReason ? `<button class="expr-rename-hint" type="button" data-open-renames="1"><i class="lucide" data-lucide="sparkles" style="width:11px;height:11px;"></i> Suggest rename</button>` : ''}
                      ${item.creatorName ? `<span>by ${escapeHTML(item.creatorName)}</span>` : ''}
                    </div>
                  </div>
                </div>
                <div class="expr-type-col">${typeCol}</div>
                ${usageCol}
                <div class="expr-status-cell">${serverBadge}${backupBadge}</div>
                <div class="expr-row-actions">
                  ${quickAction}
                  ${canMutate ? `<div class="expr-menu-wrap"><button class="icon-btn" type="button" data-menu-toggle="${escapeHTML(item.id)}" aria-label="More actions"><i class="lucide" data-lucide="ellipsis"></i></button>${menuHTML}</div>` : ''}
                </div>
              </div>`;
          }).join('');

      const backedUpLive = liveAll.filter(x => !x.managed && x.isBackedUp).length;
      const eligibleLive = liveAll.filter(x => !x.managed).length;
      const syncedNote = data.lastSyncedAt && typeof relativeTime === 'function' ? `Last synced ${relativeTime(data.lastSyncedAt)}` : 'Auto-backup enabled';

      contentHTML = `
        ${bulkBar}
        <div class="expr-table-card glass">
          <div class="expr-table-head">
            <input type="checkbox" id="exprSelectAll"${allVisibleSelected ? ' checked' : ''} aria-label="Select all">
            <span>Name</span>
            <span>${isEmoji ? 'Type' : 'Audio'}</span>
            <span>Usage (30 days)</span>
            <span>Status</span>
            <span style="text-align:right;">Actions</span>
          </div>
          ${rowsHTML}
          <div class="expr-footer-bar">
            <span class="expr-footer-left"><i class="lucide" data-lucide="check-circle-2"></i><span>${backedUpLive} of ${eligibleLive} ${isEmoji ? 'emojis' : 'soundboard clips'} backed up · ${escapeHTML(syncedNote)}</span></span>
            ${!isEmoji ? '<span>Play counts are recorded while SwiftBot is connected to voice.</span>' : ''}
          </div>
        </div>`;
    }

    workspace.className = 'expr-workspace';
    workspace.innerHTML = `
      <div class="expr-main">
        <div class="page-toolbar" style="margin-bottom:0">
          <div class="segmented" role="tablist" aria-label="Expression type">
            <button type="button" class="${isEmoji ? 'active' : ''}" data-dest="emojis" role="tab" aria-selected="${isEmoji}"><i class="lucide" data-lucide="smile"></i> Emojis</button>
            <button type="button" class="${!isEmoji ? 'active' : ''}" data-dest="soundboard" role="tab" aria-selected="${!isEmoji}"><i class="lucide" data-lucide="audio-waveform"></i> Soundboard</button>
          </div>
        </div>

        <div class="expr-summary-grid">
          ${capacityCard}
          ${vaultCard}
          ${insightsCard}
        </div>

        <div class="expr-subnav-row">
          <div class="tab-strip" role="tablist">
            <button type="button" class="tab-strip-btn${subTab === 'server' ? ' active' : ''}" data-subtab="server" role="tab" aria-selected="${subTab === 'server'}">On server (${liveAll.length})</button>
            <button type="button" class="tab-strip-btn${subTab === 'vault' ? ' active' : ''}" data-subtab="vault" role="tab" aria-selected="${subTab === 'vault'}">Vault (${vaultForKind.length})</button>
            <button type="button" class="tab-strip-btn${subTab === 'collections' ? ' active' : ''}" data-subtab="collections" role="tab" aria-selected="${subTab === 'collections'}"><i class="lucide" data-lucide="folder"></i> Collections (${collections.length})</button>
          </div>
          ${subTab !== 'collections' ? `
            <div class="expr-subnav-right">
              <label class="search-field expr-search-field"><i class="lucide" data-lucide="search"></i><input id="exprSearch" type="search" value="${escapeHTML(searchQuery)}" placeholder="Search ${isEmoji ? 'emojis' : 'sounds'}…" aria-label="Search expressions"></label>
              <select id="exprSort" class="field-select" aria-label="Sort expressions" style="width:auto;">
                <option value="most_used"${sortMode === 'most_used' ? ' selected' : ''}>Most used</option>
                <option value="least_used"${sortMode === 'least_used' ? ' selected' : ''}>Least used</option>
                <option value="recent"${sortMode === 'recent' ? ' selected' : ''}>Recently used</option>
                <option value="name"${sortMode === 'name' ? ' selected' : ''}>Name (A–Z)</option>
              </select>
            </div>` : ''}
        </div>

        ${subTab !== 'collections' ? `
          <div class="expr-chip-bar">
            <div class="expr-chips">
              ${activeColObj ? `<button type="button" class="filter-chip is-active" id="exprClearCol"><i class="lucide" data-lucide="folder"></i> ${escapeHTML(activeColObj.name)} <i class="lucide" data-lucide="x"></i></button>` : ''}
              ${subTab === 'server' && unclearCount > 0 ? `<button type="button" class="filter-chip" id="exprChipRenames"><i class="lucide" data-lucide="sparkles"></i> Suggest renames <span class="filter-chip-count">${unclearCount}</span></button>` : ''}
              ${subTab === 'server' && unusedCount > 0 ? `<button type="button" class="filter-chip${filterMode === 'unused' ? ' is-active' : ''}" data-filter-chip="unused"><i class="lucide" data-lucide="search"></i> Find unused <span class="filter-chip-count">${unusedCount}</span></button>` : ''}
              <button type="button" class="filter-chip${filterMode === 'favourites' ? ' is-active' : ''}" data-filter-chip="favourites"><i class="lucide" data-lucide="star"></i> Favourites</button>
              ${isEmoji ? `
                <button type="button" class="filter-chip${filterMode === 'static' ? ' is-active' : ''}" data-filter-chip="static">Static</button>
                <button type="button" class="filter-chip${filterMode === 'animated' ? ' is-active' : ''}" data-filter-chip="animated">Animated</button>
                ${swiftBotHiddenCount > 0 ? `<button type="button" class="filter-chip${showSwiftBotManaged ? ' is-active' : ''}" id="exprToggleBotManaged"><i class="lucide" data-lucide="bot"></i> ${showSwiftBotManaged ? 'Showing SwiftBot' : 'Show SwiftBot'} <span class="filter-chip-count">${swiftBotHiddenCount}</span></button>` : ''}` : ''}
              ${!isEmoji && !readOnly ? `<button type="button" class="filter-chip" id="exprImportSoundBtn"><i class="lucide" data-lucide="upload"></i> Import audio</button>` : ''}
            </div>
          </div>` : ''}

        ${contentHTML}
      </div>`;

    // ---- Bind events ----
    workspace.querySelectorAll('[data-dest]').forEach(btn => btn.addEventListener('click', () => {
      destination = btn.dataset.dest;
      subTab = 'server'; filterMode = 'all'; activeCollectionID = ''; selectedIDs.clear(); swapState = null; openMenuID = null; stopAudio();
      renderExpressionsView();
    }));
    workspace.querySelectorAll('[data-subtab]').forEach(btn => btn.addEventListener('click', () => {
      subTab = btn.dataset.subtab;
      filterMode = 'all'; selectedIDs.clear(); openMenuID = null;
      if (subTab === 'collections') activeCollectionID = '';
      renderExpressionsView();
    }));
    workspace.querySelector('#exprCardVault')?.addEventListener('click', () => { subTab = 'vault'; filterMode = 'all'; renderExpressionsView(); });
    workspace.querySelector('#exprCardInsights')?.addEventListener('click', () => openInsightsModal(insights));
    workspace.querySelector('#exprChipRenames')?.addEventListener('click', () => openRenameSuggestionsModal());
    workspace.querySelectorAll('[data-open-renames]').forEach(btn => btn.addEventListener('click', () => openRenameSuggestionsModal()));
    workspace.querySelector('#exprImportSoundBtn')?.addEventListener('click', () => openImportSoundModal());
    workspace.querySelector('#exprNewColBtn')?.addEventListener('click', () => openCreateCollectionModal());
    workspace.querySelector('#exprClearCol')?.addEventListener('click', () => { activeCollectionID = ''; renderExpressionsView(); });
    workspace.querySelector('#exprToggleBotManaged')?.addEventListener('click', () => { showSwiftBotManaged = !showSwiftBotManaged; renderExpressionsView(); });

    workspace.querySelectorAll('[data-filter-chip]').forEach(btn => btn.addEventListener('click', () => {
      const f = btn.dataset.filterChip;
      filterMode = filterMode === f ? 'all' : f;
      renderExpressionsView();
    }));

    workspace.querySelector('#exprSearch')?.addEventListener('input', (e) => {
      searchQuery = e.currentTarget.value;
      renderExpressionsView();
      const el = document.getElementById('exprSearch');
      if (el) { el.focus(); el.setSelectionRange(searchQuery.length, searchQuery.length); }
    });
    workspace.querySelector('#exprSort')?.addEventListener('change', (e) => {
      sortMode = e.currentTarget.value;
      renderExpressionsView();
    });

    // Collections cards
    workspace.querySelectorAll('[data-open-col]').forEach(card => card.addEventListener('click', (e) => {
      if (e.target.closest('[data-del-col]')) return;
      activeCollectionID = card.dataset.openCol;
      subTab = 'server';
      renderExpressionsView();
    }));
    workspace.querySelectorAll('[data-del-col]').forEach(btn => btn.addEventListener('click', async (e) => {
      e.stopPropagation();
      await runAction({ action: 'deleteCollection', guildID: selectedGuildID, id: btn.dataset.delCol }, 'Collection deleted');
    }));

    // Bulk selection
    workspace.querySelector('#exprSelectAll')?.addEventListener('change', (e) => {
      const checks = workspace.querySelectorAll('.expr-row-check');
      checks.forEach(cb => {
        if (e.currentTarget.checked) selectedIDs.add(cb.value);
        else selectedIDs.delete(cb.value);
      });
      renderExpressionsView();
    });
    workspace.querySelectorAll('.expr-row-check').forEach(cb => cb.addEventListener('change', () => {
      if (cb.checked) selectedIDs.add(cb.value); else selectedIDs.delete(cb.value);
      renderExpressionsView();
    }));
    workspace.querySelector('#exprBulkClear')?.addEventListener('click', () => { selectedIDs.clear(); renderExpressionsView(); });
    workspace.querySelectorAll('[data-bulk]').forEach(btn => btn.addEventListener('click', async () => {
      const op = btn.dataset.bulk;
      const itemIDs = Array.from(selectedIDs);
      if (!itemIDs.length) return;
      if (op === 'addToCollection') {
        const firstCol = collections[0];
        if (!firstCol) return;
        await runAction({ action: 'bulkAction', guildID: selectedGuildID, id: 'addToCollection', kind, itemIDs, collectionIDs: [firstCol.id] }, `Added to ${firstCol.name}`);
      } else {
        await runAction({ action: 'bulkAction', guildID: selectedGuildID, id: op, kind, itemIDs }, op === 'archive' ? 'Moved to Vault' : op === 'backup' ? 'Backed up' : 'Deleted');
      }
      selectedIDs.clear();
    }));

    // Quick swap buttons
    workspace.querySelectorAll('[data-quick-swap-out]').forEach(btn => btn.addEventListener('click', () => openSwapModal('out', kind, btn.dataset.quickSwapOut)));
    workspace.querySelectorAll('[data-quick-swap-in]').forEach(btn => btn.addEventListener('click', () => openSwapModal('in', kind, btn.dataset.quickSwapIn)));

    // Overflow menu toggle & actions
    workspace.querySelectorAll('[data-menu-toggle]').forEach(btn => btn.addEventListener('click', (e) => {
      e.stopPropagation();
      const id = btn.dataset.menuToggle;
      openMenuID = openMenuID === id ? null : id;
      renderExpressionsView();
    }));
    workspace.querySelectorAll('.expr-menu-item[data-act]').forEach(btn => btn.addEventListener('click', async (e) => {
      e.stopPropagation();
      const act = btn.dataset.act;
      const id = btn.dataset.id;
      const isVaultTab = subTab === 'vault';
      const item = (isVaultTab ? vaultForKind : liveAll).find(x => x.id === id);
      openMenuID = null;
      if (!item) return;
      if (act === 'backup') {
        await runAction({ action: isEmoji ? 'backupEmoji' : 'backupSound', guildID: selectedGuildID, id: item.id, name: item.name, animated: !!item.animated, volume: item.volume, emojiID: item.emojiID, emojiName: item.emojiName }, 'Backed up');
      } else if (act === 'archive') {
        if (isSwiftBotOwned(item)) {
          confirmArchiveBotEmoji(kind, item);
        } else {
          await runAction({ action: isEmoji ? 'archiveEmoji' : 'archiveSound', guildID: selectedGuildID, id: item.id, name: item.name, animated: !!item.animated, volume: item.volume, emojiID: item.emojiID, emojiName: item.emojiName }, 'Moved to Vault');
        }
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

  // Close overflow menu on outside click or Escape
  document.addEventListener('click', () => {
    if (openMenuID !== null && currentView === 'expressions') {
      openMenuID = null;
      renderExpressionsView();
    }
  });
  document.addEventListener('keydown', (e) => {
    if (e.key === 'Escape' && currentView === 'expressions') {
      if (openMenuID !== null) { openMenuID = null; renderExpressionsView(); }
    }
  });

  window.renderExpressionsView = renderExpressionsView;
  window.setExpressionsTab = function (tab) {
    if (tab === 'soundboard') { destination = 'soundboard'; subTab = 'server'; }
    else if (tab === 'vault') { subTab = 'vault'; }
    else { destination = 'emojis'; subTab = 'server'; }
    renderExpressionsView();
  };

  if (typeof SwiftBotLifecycle !== 'undefined') {
    SwiftBotLifecycle.registerView('expressions', {
      deactivate() {
        stopAudio();
        openMenuID = null;
        swapState = null;
      }
    });
  }
})();
