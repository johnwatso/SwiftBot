    let announcerData = null;
    let announcerPreview = null;

    function stopAnnouncerPreview() {
      announcerPreview?.stop();
    }

    // Keep a single status read in flight. Changing pages or starting a write
    // invalidates the old read, even if it has already received its headers.
    let announcerWatch = null;

    SwiftBotLifecycle.registerView('announcer', {
      activate() {
        announcerWatch = { pending: null, read: null, timer: null };
        scheduleAnnouncerStatus(5000);
      },
      deactivate() {
        stopAnnouncerPreview();
        announcerWatch?.read?.abort();
        announcerWatch = null;
        document.getElementById('announcerLiveStateReadNotice')?.remove();
      }
    });

    function scheduleAnnouncerStatus(delay) {
      const watch = announcerWatch;
      if (!watch) return;
      SwiftBotLifecycle.cancelViewTimer('announcer', watch.timer);
      watch.timer = SwiftBotLifecycle.setViewTimeout('announcer', refreshAnnouncerStatus, delay);
    }

    async function refreshAnnouncerStatus() {
      const watch = announcerWatch;
      if (!watch || watch.read || watch.pending?.writing) return;
      if (!announcerData || document.hidden) return scheduleAnnouncerStatus(5000);
      const read = watch.read = new AbortController();
      const host = document.getElementById('announcerLiveState');
      try {
        const state = await SwiftBotAPI.getJSON('/api/announcer/live', { signal: read.signal, timeoutMs: 5000 });
        if (read.signal.aborted || watch !== announcerWatch) return;
        if (typeof state?.isConnected !== 'boolean') throw new Error('Missing announcer status');
        readNotice(host);
        const previous = announcerData.liveState;
        const pending = watch.pending;
        if (pending) {
          const settled = !state.isTransitioning && !state.hasFailed && state.isConnected === pending.connect;
          if (settled || state.hasFailed) {
            watch.pending = null;
            if (settled) setMessage(pending.connect ? 'Announcer connected.' : 'Announcer disconnected. Automatic joins paused for one hour.', 'success');
            else setMessage('The voice connection failed. Check Activity for details.', 'error');
          }
        }
        announcerData.liveState = state;
        // Swift encodes keys in no particular order. Leave focused controls
        // in place when the only changes are queue or channel details.
        const changed = !previous || Object.keys({ ...previous, ...state }).some(key => previous[key] !== state[key]);
        if (pending !== watch.pending || changed) {
          renderAnnouncerLiveState();
          updateSidebarAlerts();
        }
      } catch (error) {
        if (read.signal.aborted || watch !== announcerWatch) return;
        if (!document.getElementById('announcerLiveStateReadNotice')) {
          readNotice(host, 'announcer status', { stale: true, retry: () => {
            readNotice(host);
            refreshAnnouncerStatus();
          } });
        }
      } finally {
        if (watch === announcerWatch && watch.read === read) {
          watch.read = null;
          if (watch.pending && performance.now() - watch.pending.started >= 30000) {
            watch.pending = null;
            renderAnnouncerLiveState();
            setMessage('Still waiting for Discord. Announcer status will keep updating.', 'error');
          }
          scheduleAnnouncerStatus(watch.pending ? 750 : 5000);
        }
      }
    }

    async function changeAnnouncerConnection(button, connect) {
      const watch = announcerWatch;
      if (!watch || watch.pending) return;
      if (!connect && !(await confirmDialog({ title: 'Disconnect the announcer?', message: 'Automatic joins and recovery pause for one hour.', confirmLabel: 'Disconnect', destructive: true }))) return;
      if (watch !== announcerWatch || !button.isConnected || watch.pending) return;
      watch.read?.abort();
      watch.read = null;
      SwiftBotLifecycle.cancelViewTimer('announcer', watch.timer);
      const label = connect ? (announcerData.liveState.isConnected ? 'Reconnecting…' : 'Connecting…') : 'Disconnecting…';
      watch.pending = { connect, writing: true, label };
      renderAnnouncerLiveState();
      try {
        const path = connect ? '/api/announcer/reconnect' : '/api/announcer/disconnect';
        await SwiftBotAPI.postJSON(path, {}, { csrfToken, signal: AbortSignal.timeout(15000) });
      } catch (error) {
        if (watch !== announcerWatch) return;
        watch.pending = null;
        renderAnnouncerLiveState();
        const fallback = connect ? 'Couldn’t connect the announcer.' : 'Couldn’t disconnect the announcer.';
        setMessage(error.name === 'TimeoutError' ? 'No reply from SwiftBot. Checking announcer status…' : hostErrorMessage(error, fallback), 'error');
        scheduleAnnouncerStatus(1000);
        return;
      }
      if (watch !== announcerWatch) return;
      watch.pending.writing = false;
      watch.pending.started = performance.now();
      scheduleAnnouncerStatus(150);
    }

    // Start Web Audio from the click so mobile browsers can unlock playback
    // immediately, even when the Mac needs a few seconds to render the voice.
    async function previewAnnouncerVoice(button, voiceID, input, status, scope) {
      if (announcerPreview) { stopAnnouncerPreview(); return; }
      const text = input.value.trim();
      const abort = new AbortController();
      let context, source, timer;
      const preview = {
        stop(message = '') {
          if (announcerPreview !== preview) return;
          announcerPreview = null;
          SwiftBotLifecycle.cancelViewTimer('announcer', timer);
          abort.abort();
          if (source) { source.onended = null; source.stop(); source.disconnect(); }
          context?.close().catch(() => {});
          button.textContent = 'Preview';
          status.textContent = message;
        }
      };
      announcerPreview = preview;
      button.textContent = 'Stop';
      status.textContent = 'Preparing voice…';
      timer = SwiftBotLifecycle.setViewTimeout('announcer', () => preview.stop('Preview timed out. Try again.'), 32000);
      try {
        context = new AudioContext();
        const [response] = await Promise.all([
          SwiftBotAPI.request('/api/announcer/voice-preview', {
            method: 'POST', signal: abort.signal, cache: 'no-store',
            headers: { 'Content-Type': 'application/json', 'X-Admin-CSRF': csrfToken || '', Accept: 'audio/wav' },
            body: JSON.stringify({ voiceID, text: text || undefined, scope })
          }),
          context.resume()
        ]);
        if (!response.ok) {
          const reason = response.status === 429 ? 'Another preview is being prepared. Try again shortly.'
            : response.status === 413 ? 'This preview exceeds 15 seconds. Try a shorter phrase.'
            : response.status === 400 ? 'Enter a single line of up to 120 characters.'
            : response.status === 422 ? 'This voice is unavailable. Choose another voice.'
              : 'Couldn’t prepare this preview. Try again.';
          preview.stop(reason);
          return;
        }
        const samples = await context.decodeAudioData(await response.arrayBuffer());
        if (announcerPreview !== preview) return;
        if (!button.isConnected || !button.closest('#modalOverlay.active')) { preview.stop(); return; }
        source = context.createBufferSource();
        source.buffer = samples;
        source.connect(context.destination);
        source.onended = () => preview.stop();
        source.start();
        status.textContent = 'Playing…';
      } catch {
        preview.stop('Couldn’t play this preview. Check browser audio and try again.');
      }
    }

    async function loadAnnouncer() {
      return readWithNotice('announcerConfigsList', 'Announcer configurations', async () => {
        announcerData = await SwiftBotAPI.getJSON('/api/announcer', { channel: 'announcer' });
        return announcerData;
      }, { hasData: () => !!announcerData, rerender: () => { if (currentView === 'announcer') renderAnnouncerView(); } });
    }

    function renderAnnouncerView() {
      if (!announcerData) return;
      const listNode = document.getElementById('announcerConfigsList');
      const newBtn = document.getElementById('announcerNewConfig');
      if (!listNode || !newBtn) return;

      renderAnnouncerLiveState();

      const configs = announcerData.configs || [];
      if (!configs.length) {
        listNode.innerHTML = `
          <div class="ub-empty glass">
            <div class="ub-empty-title">No voice channels yet</div>
            <div class="ub-empty-sub">Use <strong>Add Voice Channel</strong> to choose where the announcer joins and which text channels it reads.</div>
          </div>`;
      } else {
        const active = configs.filter(c => c.enabled).length;
        listNode.innerHTML = `
          <section class="ub-group">
            <div class="ub-group-head"><h2>Voice channels · ${active} of ${configs.length} on</h2></div>
            <div class="ub-list glass">
              ${configs.map(config => {
                const tintColor = getTintHex(config.tint);
                const behaviour = [
                  config.autoJoin ? 'auto-join' : '',
                  config.introduceOnManualJoin ? 'intro' : '',
                  config.connectionMode === 'fixed' ? `${config.connectionMinutes} min` : 'until empty'
                ].filter(Boolean).join(' · ');
                const feeds = (config.textChannels || []).map(ch => `#${ch}`).join(', ') || 'No text channels';
                return `
                  <div class="ub-item${config.enabled ? '' : ' is-off'}" data-config-id="${escapeHTML(config.id)}">
                    <button class="ub-item-main" type="button" data-config-edit>
                      <span class="ub-item-icon" style="--brand:${tintColor};"><i class="lucide" data-lucide="${announcerSymbolLucide(config.symbol)}"></i></span>
                      <span class="ub-item-text">
                        <span class="ub-item-title">${escapeHTML(config.name)}</span>
                        <span class="ub-item-sub">${escapeHTML(config.voiceChannelName || 'No voice channel')} · ${escapeHTML(feeds)} · ${escapeHTML(behaviour)}</span>
                      </span>
                      <i class="lucide ub-item-chevron" data-lucide="chevron-right"></i>
                    </button>
                    <label class="switch" title="${config.enabled ? 'On' : 'Off'}">
                      <input class="announcer-config-toggle" type="checkbox" ${config.enabled ? 'checked' : ''} aria-label="Voice channel on">
                      <span class="switch-track"><span class="switch-knob"></span></span>
                    </label>
                  </div>`;
              }).join('')}
            </div>
          </section>`;

        listNode.querySelectorAll('[data-config-id]').forEach(el => {
          const configId = el.dataset.configId;
          el.querySelector('.announcer-config-toggle').addEventListener('change', async (e) => {
            await postJSON('/api/announcer/config/toggle', { id: configId, enabled: e.target.checked });
            await loadAnnouncer();
          });
          el.querySelector('[data-config-edit]').onclick = () => openAnnouncerConfigEditor(configId);
        });
      }

      document.getElementById('announcerDefaultVoice').onclick = openAnnouncerVoice;
      newBtn.onclick = () => openAnnouncerConfigEditor(null);
      refreshIcons();
    }

    function renderAnnouncerLiveState() {
      const node = document.getElementById('announcerLiveState');
      if (!node || !announcerData) return;

      const state = announcerData.liveState;
      if (!state) {
        node.innerHTML = '<div class="placeholder">Live announcer state is unavailable.</div>';
        return;
      }

      const pending = announcerWatch?.pending;
      const title = pending && (pending.writing || !state.isTransitioning) ? pending.label : state.connectionLabel;
      const statusIcon = state.isConnected ? 'circle-check' : 'circle-pause';

      const row = (icon, label, value) => `
        <div class="ac-state-row">
          <i class="lucide" data-lucide="${icon}"></i>
          <span class="ac-state-label">${escapeHTML(label)}</span>
          <span class="ac-state-value">${escapeHTML(value)}</span>
        </div>
      `;

      const rows = [
        row('volume-2', 'Listening', state.listening),
        row('message-square', 'Monitored feeds', state.monitoredFeeds),
        row(state.queueDepth === 0 ? 'circle-check' : 'clock', 'Next announcement', state.queueLabel)
      ];
      if (state.manualHold) rows.push(row('pause-circle', 'Manual hold', state.manualHold));
      if (state.recovery) rows.push(row('shield', 'Recovery', state.recovery));

      const titleNode = node.querySelector('.ac-state-title');
      if (titleNode && node.dataset.connected === String(state.isConnected) && node.dataset.pending === String(!!pending)) {
        if (titleNode.textContent !== title) titleNode.textContent = title;
        node.querySelector('.ac-state-phase').textContent = state.phaseLabel;
        node.querySelector('.ac-state-rows').innerHTML = rows.join('');
        refreshIcons();
        return;
      }
      node.dataset.connected = String(state.isConnected);
      node.dataset.pending = String(!!pending);
      node.innerHTML = `
        <div class="ac-state-head">
          <div class="ac-state-icon${state.isConnected ? ' is-online' : ''}">
            <i class="lucide" data-lucide="${statusIcon}"></i>
          </div>
          <div class="ub-shrink">
            <div class="ac-state-title" role="status">${escapeHTML(title)}</div>
            <div class="ac-state-phase">${escapeHTML(state.phaseLabel)}</div>
          </div>
          <span class="ub-flex-fill"></span>
          <div class="section-actions">
            ${state.isConnected ? '<button id="announcerTest" class="secondary-action" type="button" title="Reads a short test line aloud in the voice channel"><i class="lucide" data-lucide="volume-2"></i> Test</button>' : ''}
            <button id="announcerReconnect" class="secondary-action" type="button"><i class="lucide" data-lucide="rotate-cw"></i> ${state.isConnected ? 'Reconnect' : 'Connect'}</button>
            ${state.isConnected ? '<button id="announcerDisconnect" class="secondary-action is-destructive" type="button"><i class="lucide" data-lucide="phone-off"></i> Disconnect</button>' : ''}
          </div>
        </div>
        <div class="ac-state-rows">${rows.join('')}</div>
      `;

      if (pending) node.querySelectorAll('button').forEach(button => { button.disabled = true; });
      document.getElementById('announcerTest')?.addEventListener('click', async (e) => {
        const button = e.currentTarget;
        button.disabled = true;
        try {
          await postJSON('/api/announcer/test', {});
          if (!button.isConnected || currentView !== 'announcer') return;
          setMessage('Test announcement queued.', 'success');
        } catch (error) {
          if (button.isConnected && currentView === 'announcer') setMessage(hostErrorMessage(error, 'Couldn’t send a test announcement.'), 'error');
        } finally {
          button.disabled = false;
        }
      });
      document.getElementById('announcerReconnect')?.addEventListener('click', e => changeAnnouncerConnection(e.currentTarget, true));
      document.getElementById('announcerDisconnect')?.addEventListener('click', e => changeAnnouncerConnection(e.currentTarget, false));

      refreshIcons();
    }

    // Icon options for an announcer config.
    //
    // `config.symbol` is shared with the native macOS Announcer sheet, which
    // renders it with `Image(systemName:)`, so the stored value must be an SF
    // Symbol name. Lucide is only the web rendering of that same value.
    const ANNOUNCER_SYMBOLS = [
      { sf: 'speaker.wave.2.bubble.fill', lucide: 'volume-2', label: 'Speaker (Default)' },
      { sf: 'mic.fill', lucide: 'mic', label: 'Microphone' },
      { sf: 'message.fill', lucide: 'message-square', label: 'Chat Square' },
      { sf: 'bubble.left.fill', lucide: 'message-circle', label: 'Chat Circle' },
      { sf: 'bell.fill', lucide: 'bell', label: 'Bell Notification' },
      { sf: 'antenna.radiowaves.left.and.right', lucide: 'radio', label: 'Radio Broadcast' },
      { sf: 'hifispeaker.fill', lucide: 'speaker', label: 'Classic Speaker' }
    ];

    // Normalises to the SF Symbol name, tolerating configs saved by older
    // builds of this page that stored the Lucide name instead.
    function announcerSymbolSF(symbol) {
      const match = ANNOUNCER_SYMBOLS.find(s => s.sf === symbol || s.lucide === symbol);
      return match ? match.sf : ANNOUNCER_SYMBOLS[0].sf;
    }

    function announcerSymbolLucide(symbol) {
      const match = ANNOUNCER_SYMBOLS.find(s => s.sf === symbol || s.lucide === symbol);
      return match ? match.lucide : ANNOUNCER_SYMBOLS[0].lucide;
    }

    const ANNOUNCER_CONNECTION_MINUTES = [5, 10, 15, 20, 30, 45, 60, 90, 120];
    const ANNOUNCER_GRACE_SECONDS = [5, 15, 30, 60, 120];

    function announcerMinutesLabel(minutes) {
      if (minutes < 60) return `${minutes} min`;
      const hours = minutes / 60;
      return `${hours % 1 === 0 ? hours : hours.toFixed(1)} hr${hours > 1 ? 's' : ''}`;
    }

    function openAnnouncerConfigEditor(configId) {
      let isNew = !configId;
      // Defaults mirror AnnouncerVoiceChannelConfig's Swift defaults.
      let config = isNew ? {
        id: autoNewID(),
        name: 'New Voice Channel',
        voiceChannelID: '',
        voiceChannelName: '—',
        symbol: 'speaker.wave.2.bubble.fill',
        tint: 'purple',
        autoJoin: false,
        introduceOnManualJoin: false,
        autoJoinOnStream: false,
        introduceOnStreamJoin: false,
        readVoiceChannelChat: true,
        ignoreWebhooks: false,
        skipBots: false,
        ignoreLinks: true,
        summariseLong: false,
        keepShort: false,
        smartShortenWithAppleIntelligence: false,
        ignoreEmojiSpam: false,
        suppressRepeatedSpeakerNames: true,
        connectionMode: 'fixed',
        connectionMinutes: 20,
        emptyChannelGraceSeconds: 30,
        textChannels: [],
        enabled: true
      } : JSON.parse(JSON.stringify(announcerData.configs.find(c => c.id === configId)));

      const title = isNew ? 'New announcer' : `Edit ${config.name || 'announcer'}`;
      showModal(title, '<div id="announcerEditorBody"></div>', `
        ${isNew ? '' : '<div class="modal-footer-start"><button id="announcerEditorDelete" class="secondary-action is-destructive" type="button"><i class="lucide" data-lucide="trash-2"></i> Delete</button></div>'}
        <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
        <button id="announcerEditorSave" class="primary-action" type="button">Save</button>
      `, { wide: true });

      // Older responses can contain per-channel or per-author choices.
      // Channel edits never change the Announcer voice.
      delete config.preferredVoiceIdentifier;
      delete config.memberVoices;
      bindEditorDelete('announcerEditorDelete', { title: `Delete “${config.name || 'this voice channel'}”?`, message: 'This can’t be undone.' },
        () => postJSON('/api/announcer/config/delete', { id: config.id }), () => {
          announcerData.configs = announcerData.configs.filter(item => item.id !== config.id);
          if (currentView === 'announcer') renderAnnouncerView();
          return loadAnnouncer();
        });

      renderAnnouncerEditor(config);

      document.getElementById('announcerEditorSave').onclick = e => {
        readAnnouncerEditorInto(config);
        if (!config.name) config.name = 'Voice Channel';
        commitEditor(e.currentTarget, () => postJSON('/api/announcer/config/upsert', { config }), loadAnnouncer);
      };
    }

    // Pulls persisted fields currently in the DOM back into `config`. Rows that are
    // conditionally hidden (stream intro, duration vs grace) are simply absent,
    // so their existing value is left untouched.
    function readAnnouncerEditorInto(config) {
      const value = (id) => document.getElementById(id);
      const checkbox = (id, key) => { const el = value(id); if (el) config[key] = el.checked; };

      const nameEl = value('acName');
      if (nameEl) config.name = nameEl.value.trim();

      const vcSelect = value('acVoiceChannel');
      if (vcSelect) {
        config.voiceChannelID = vcSelect.value;
        const picked = vcSelect.options[vcSelect.selectedIndex];
        config.voiceChannelName = vcSelect.value
          ? (picked?.dataset.channelName || picked?.text || '—')
          : '—';
      }

      const symbolEl = value('acSymbol');
      if (symbolEl) config.symbol = symbolEl.value;
      const tintEl = value('acTint');
      if (tintEl) config.tint = tintEl.value;

      checkbox('acEnabled', 'enabled');
      checkbox('acAutoJoin', 'autoJoin');
      checkbox('acIntroduceOnManualJoin', 'introduceOnManualJoin');
      checkbox('acAutoJoinOnStream', 'autoJoinOnStream');
      checkbox('acIntroduceOnStreamJoin', 'introduceOnStreamJoin');
      checkbox('acReadVoiceChat', 'readVoiceChannelChat');
      checkbox('acIgnoreWebhooks', 'ignoreWebhooks');
      checkbox('acSummariseLong', 'summariseLong');
      checkbox('acIgnoreLinks', 'ignoreLinks');
      checkbox('acSkipBots', 'skipBots');
      checkbox('acIgnoreEmojiSpam', 'ignoreEmojiSpam');
      checkbox('acKeepShort', 'keepShort');
      checkbox('acSuppressRepeatedNames', 'suppressRepeatedSpeakerNames');
      checkbox('acSmartShorten', 'smartShortenWithAppleIntelligence');

      const modeEl = value('acConnectionMode');
      if (modeEl) config.connectionMode = modeEl.value;
      const minutesEl = value('acConnectionMinutes');
      if (minutesEl) config.connectionMinutes = parseInt(minutesEl.value, 10) || 20;
      const graceEl = value('acEmptyGrace');
      if (graceEl) config.emptyChannelGraceSeconds = parseInt(graceEl.value, 10) || 30;

      return config;
    }

    // The Announcer stores channel names, so its options use the name as the value. Names
    // that are configured but no longer listed stay selected rather than being dropped.
    function mountAnnouncerChannelPicker(config, serverId) {
      const root = document.getElementById('acChannelPicker');
      if (!root) return;

      const available = serverId ? (announcerData.textChannelsByServer[serverId] || []) : [];
      if (!serverId || available.length === 0) {
        root.innerHTML = `<div class="ac-note">${serverId ? 'No text channels found for this server.' : 'Select a voice channel first to load text channels.'}</div>`;
        return;
      }

      const listed = new Set(available.map(ch => ch.name));
      const names = [...config.textChannels.filter(name => !listed.has(name)), ...available.map(ch => ch.name)];
      root.innerHTML = `
        <select id="acTextChannels" multiple data-channel-picker aria-label="Text channels"
                data-empty="No channels yet — the announcer will only read voice channel chat.">
          ${names.map(name => `<option value="${escapeHTML(name)}" ${config.textChannels.includes(name) ? 'selected' : ''}>#${escapeHTML(name)}</option>`).join('')}
        </select>`;
      root.querySelector('select').addEventListener('change', event => {
        const chosen = Array.from(event.target.selectedOptions, option => option.value);
        // Keep the stored order for channels that stay; new ones go on the end.
        config.textChannels = [...config.textChannels.filter(name => chosen.includes(name)), ...chosen.filter(name => !config.textChannels.includes(name))];
      });
    }

    // Channel and role type-ahead (enhanceDiscordSelect) is provided by /js/components/discord-picker.js.

    // Same compact IDs as KokoroVoice. Keep unknown IDs intact on Macs without the pack.
    function announcerVoiceParts(id) {
      const match = /^kokoro:([ab][fm]_[a-z]+)(?:\+([ab][fm]_[a-z]+)@(\d+))?(?:~(\d+))?$/.exec(id);
      if (!match) return { primary: id, secondary: '', weight: 50, speed: 100 };
      return { primary: 'kokoro:' + match[1], secondary: match[2] ? 'kokoro:' + match[2] : '',
        weight: Number(match[3] || 50), speed: Number(match[4] || 100) };
    }

    function openAnnouncerVoice() {
      const draft = { preferredVoiceIdentifier: announcerData.preferredVoiceIdentifier || '' };
      showModal('Announcer voice', editorSection('volume-2', 'Speech', announcerVoiceFields()), `
        <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
        <button id="acSaveDefault" class="primary-action" type="button">Use voice</button>
      `, { subtitle: 'One voice for announcements and messages from all channels and members.' });
      const body = document.getElementById('modalBody');
      const input = body.querySelector('#acPreviewText');
      bindAnnouncerVoices(body, draft);
      refreshIcons();
      modalDismissHandler = () => {
        stopAnnouncerPreview();
        input.value = '';
      };
      document.getElementById('acSaveDefault').onclick = event => {
        stopAnnouncerPreview();
        const preferredVoiceIdentifier = draft.preferredVoiceIdentifier;
        const name = announcerData.customVoices?.[preferredVoiceIdentifier];
        const voiceLinks = name ? { [preferredVoiceIdentifier]: name } : undefined;
        commitEditor(event.currentTarget, () => postJSON('/api/announcer/settings', { preferredVoiceIdentifier, voiceLinks }), () => {
          input.value = '';
          announcerData.preferredVoiceIdentifier = preferredVoiceIdentifier;
          return loadAnnouncer();
        });
      };
    }

    function announcerVoiceFields() {
      const voiceRow = (label, id, description = 'acVoiceNote') => editorRow(label, `<select class="field-select" id="${id}" aria-describedby="${description}"></select>`, id);
      return voiceRow('Reading voice', 'acPreferredVoice') +
        `<details id="acVoiceAdvanced" class="wiki-advanced">
          <summary><i class="lucide" data-lucide="chevron-right"></i><span>Advanced voice settings<span id="acMixSummary"></span></span></summary>
          ${voiceRow('First voice', 'acBlendPrimary', 'acCustomHelp')}
          ${voiceRow('Blend with', 'acBlendVoice')}
          ${editorRow('Blend', `
            <div class="ac-blend-labels ub-help" aria-hidden="true"><span id="acBlendFirst"></span><span id="acBlendSecond"></span></div>
            <input class="expr-volume" type="range" id="acBlendWeight" min="10" max="90" step="10" value="50" aria-describedby="acVoiceNote">`, 'acBlendWeight')}
          ${voiceRow('Speaking speed', 'acVoiceSpeed')}
          ${editorRow('Custom voice', `
            <div class="ac-custom-voice">
              <input id="acCustomName" class="field-input" placeholder="Name this blend" maxlength="48" autocomplete="off" aria-describedby="acCustomHelp acCustomFeedback">
              <div class="section-actions">
                <button type="button" class="secondary-action hidden" id="acCustomUpdate">Update voice</button>
                <button type="button" class="secondary-action" id="acCustomSave">Save voice</button>
                <button type="button" class="icon-btn is-destructive hidden" id="acCustomRemove" aria-label="Remove custom voice" data-tooltip="Remove custom voice"><i class="lucide" data-lucide="trash-2"></i></button>
              </div>
            </div>
            <div class="ub-help" id="acCustomHelp"></div>
            <div class="ub-help" id="acCustomFeedback" role="status"></div>`, 'acCustomName')}
        </details>` +
        editorRow('Preview text', '<div class="ac-voice-picker">' +
          '<input class="field-input" id="acPreviewText" maxlength="120" autocomplete="off" spellcheck="false" placeholder="Leave blank for a sample" aria-describedby="acPreviewHelp acPreviewStatus">' +
          '<button type="button" class="secondary-action" id="acPreviewVoice" title="Preview this voice in your browser only">Preview</button></div>' +
          '<div id="acPreviewHelp" class="ub-help">Up to 120 characters or 15 seconds. This text isn’t saved.</div>' +
          '<div id="acPreviewStatus" class="ub-help" role="status"></div>', 'acPreviewText') +
        '<div class="ac-note" id="acVoiceNote" aria-live="polite"></div>';
    }

    function bindAnnouncerVoices(root, config) {
      const field = id => root.querySelector('#' + id);
      const primary = field('acPreferredVoice');
      const firstVoice = field('acBlendPrimary');
      const secondary = field('acBlendVoice');
      const weight = field('acBlendWeight');
      const speed = field('acVoiceSpeed');
      const preview = field('acPreviewVoice');
      const input = field('acPreviewText');
      const status = field('acPreviewStatus');
      const note = field('acVoiceNote');
      const voices = new Map((announcerData.installedVoices || []).map(v => [v.id, v.name]));
      const show = (control, visible) => control.closest('.automation-editor-row').classList.toggle('hidden', !visible);
      let sourceID;
      const name = field('acCustomName');
      const save = field('acCustomSave');
      const remove = field('acCustomRemove');
      const update = field('acCustomUpdate');
      const feedback = field('acCustomFeedback');
      const customVoices = () => announcerData.customVoices || {};
      const auto = announcerData.automaticVoiceIdentifier || '';
      const selected = () => config.preferredVoiceIdentifier;
      const currentID = () => selected() || auto;

      function updateLibraryControls() {
        const id = currentID();
        const saved = customVoices()[id];
        const blend = !!announcerVoiceParts(id).secondary;
        show(name, blend);
        const original = customVoices()[sourceID];
        const changed = blend && !!original && id !== sourceID;
        show(firstVoice, blend && !!(original || saved));
        if (name.dataset.voice !== id) {
          // Keep a proposed name while fine-tuning a blend.
          if (!blend || saved || customVoices()[name.dataset.voice]) {
            name.value = saved || '';
          }
          name.dataset.voice = id;
          // Unsaved mixes use the first speaker's option. Keep the shared
          // voice visible even when Advanced voice settings is collapsed.
          primary.querySelector('option[label]')?.removeAttribute('label');
          if (changed && !saved && primary.selectedOptions[0]) {
            primary.selectedOptions[0].label = original + ' (edited) · ' + shortName(primary.value);
          }
          const help = field('acCustomHelp');
          if (changed && saved) help.textContent = '“' + saved + '” already uses this mix. Adjust it to update “' + original + '”.';
          else if (changed) help.textContent = 'Update “' + original + '” or enter a new name to save a copy.';
          else if (saved) help.textContent = 'Adjust the mix or speed to edit this saved voice.';
          else help.textContent = 'Save this mix and speed for later. Choose Use voice to start using it.';
          feedback.textContent = '';
        }
        const proposed = name.value.trim();
        const offerUpdate = changed && !saved && (!proposed || proposed === original);
        name.placeholder = changed ? original : 'Name this blend';
        update.classList.toggle('hidden', !offerUpdate);
        save.classList.toggle('hidden', offerUpdate);
        remove.classList.toggle('hidden', !saved || changed);
        save.textContent = saved ? 'Rename' : changed ? 'Save copy' : 'Save voice';
        save.disabled = !proposed || proposed === saved || !!(changed && saved);
      }

      async function editLibrary(event) {
        const button = event.currentTarget;
        const updating = button === update;
        const replacementID = currentID();
        const voiceID = updating ? sourceID : replacementID;
        const isActive = announcerData.preferredVoiceIdentifier === voiceID;
        const previousName = customVoices()[voiceID];
        const deleting = button === remove;
        const body = button.closest('.modal-body');
        if (body.inert || button.disabled) return;
        if (deleting && !await confirmDialog({
          title: 'Remove “' + previousName + '” from Custom voices?',
          message: 'Removing the name keeps the current Announcer voice unchanged.',
          confirmLabel: 'Remove', destructive: true
        })) return;
        if (updating && (!previousName || !await confirmDialog({
          title: 'Update “' + previousName + '”?',
          message: isActive
            ? 'This is the active voice. All channels will use the new mix and speed.'
            : 'This saves the new mix and speed. Choose Use voice to switch to it.',
          confirmLabel: 'Update voice'
        }))) return;
        const active = () => button.isConnected && button.closest('#modalOverlay.active');
        if (!active() || body.inert || replacementID !== currentID()) return;
        stopAnnouncerPreview();
        const edit = { action: updating ? 'update' : deleting ? 'remove' : 'save', voiceID, previousName };
        if (updating) edit.replacementID = replacementID;
        else if (!deleting) edit.name = name.value.trim();
        const data = announcerData;
        body.inert = true;
        feedback.textContent = deleting ? 'Removing…' : 'Saving…';
        try {
          const result = await SwiftBotAPI.postJSON('/api/announcer/custom-voice', edit,
            { csrfToken, signal: AbortSignal.timeout(15000) });
          if (updating && isActive) data.preferredVoiceIdentifier = replacementID;
          data.customVoices = result.customVoices;
          if (!active()) return;
          sourceID = undefined;
          delete name.dataset.voice;
          refreshVoice();
          feedback.textContent = updating ? 'Updated “' + previousName + '”.'
            : deleting ? 'Removed from Custom voices.' : 'Saved to Custom voices.';
        } catch (error) {
          if (active()) feedback.textContent = requestErrorText(error, 'Couldn’t update Custom voices. Check your connection.');
        } finally {
          if (active()) {
            body.inert = false;
            name.focus({ preventScroll: true });
          }
        }
      }
      update.addEventListener('click', editLibrary);
      save.addEventListener('click', editLibrary);
      remove.addEventListener('click', editLibrary);
      name.addEventListener('input', () => {
        feedback.textContent = '';
        updateLibraryControls();
      });
      name.addEventListener('keydown', event => {
        if (event.key !== 'Enter' || event.isComposing) return;
        event.preventDefault();
        event.stopPropagation();
        if (!event.repeat) (update.classList.contains('hidden') ? save : update).click();
      });

      const groups = { af: 'US · Female', am: 'US · Male', bf: 'UK · Female', bm: 'UK · Male' };
      const shortName = id => voices.get(id)?.split(' (Kokoro')[0];
      function addVoices(picker, first, exclude = '') {
        picker.replaceChildren();
        if (first) picker.add(new Option(first, ''));
        if (picker === primary) {
          const custom = document.createElement('optgroup');
          custom.label = 'Custom voices';
          for (const [id, label] of Object.entries(customVoices()).sort((a, b) => a[1].localeCompare(b[1]))) {
            const mix = announcerVoiceParts(id);
            const missing = !voices.has(mix.primary) || !voices.has(mix.secondary);
            const option = new Option(missing ? label + ' (unavailable)' : label, id);
            option.disabled = missing;
            custom.append(option);
          }
          if (custom.children.length) picker.append(custom);
        }
        for (const [code, label] of Object.entries(groups)) {
          const group = document.createElement('optgroup');
          group.label = 'Kokoro · ' + label;
          for (const [id, name] of voices) {
            if (id !== exclude && id.startsWith('kokoro:' + code + '_')) group.append(new Option(name, id));
          }
          if (group.children.length) picker.append(group);
        }
        if (picker === primary) {
          const system = document.createElement('optgroup');
          system.label = 'System voices';
          for (const [id, name] of voices) if (!id.startsWith('kokoro:')) system.append(new Option(name, id));
          if (system.children.length) picker.append(system);
        }
      }
      for (let n = 75; n <= 150; n += 5) speed.add(new Option(n === 100 ? '100% (Normal)' : n + '%', n));

      const hasKokoro = [...voices.keys()].some(id => id.startsWith('kokoro:'));
      function resetPreview() {
        stopAnnouncerPreview();
        status.textContent = '';
      }
      function updateBlend(choice) {
        const summary = [];
        if (choice.secondary && voices.has(choice.primary) && voices.has(choice.secondary)) {
          const first = shortName(choice.primary);
          const second = shortName(choice.secondary);
          field('acBlendFirst').textContent = first + ' ' + (100 - choice.weight) + '%';
          field('acBlendSecond').textContent = second + ' ' + choice.weight + '%';
          const ratio = `${100 - choice.weight}% ${first} + ${choice.weight}% ${second}`;
          weight.setAttribute('aria-valuetext', ratio);
          summary.push(ratio);
        }
        if (choice.speed !== 100) summary.push(`${choice.speed}% speed`);
        field('acMixSummary').textContent = summary.length ? ' · ' + summary.join(' · ') : '';
      }
      function refreshVoice() {
        resetPreview();
        const label = shortName(auto);
        addVoices(primary, label ? 'Auto · ' + label : 'Auto');
        const choice = announcerVoiceParts(currentID());
        const missing = (choice.primary && !voices.has(choice.primary)) || (choice.secondary && !voices.has(choice.secondary));
        if (missing && selected() && !customVoices()[selected()]) primary.add(new Option(selected() + ' (unavailable)', selected()));
        primary.value = selected() ? (missing || customVoices()[selected()] ? selected() : choice.primary) : '';
        const editable = !missing && choice.primary.startsWith('kokoro:');
        field('acVoiceAdvanced').classList.toggle('hidden', !editable);
        updateBlend(choice);
        updateLibraryControls();
        show(weight, editable && !!choice.secondary);
        if (editable) {
          addVoices(firstVoice, null, choice.secondary);
          firstVoice.value = choice.primary;
          addVoices(secondary, 'None', choice.primary);
          secondary.value = choice.secondary;
          speed.value = String(choice.speed);
          weight.value = String(choice.weight);
        }
        preview.disabled = !!missing;
        note.textContent = missing
          ? 'This voice is unavailable on the active Mac. Announcer will use a system voice and keep your selection.'
          : editable
            ? 'Preview plays only in this browser. Kokoro runs locally on the active Mac.'
            : hasKokoro
              ? 'Preview plays only in this browser. Choose a Kokoro voice to blend voices or adjust speed.'
              : 'Preview plays only in this browser. Add Kokoro in SwiftBot settings under Speech on the active Mac.';
      }
      function changeVoice(event) {
        const choice = announcerVoiceParts(currentID());
        let id = primary.value;
        // Keep the saved name while adjusting the mix. Previewing and
        // switching selections never write to the saved library.
        if (event.target === primary) sourceID = undefined;
        else if (!sourceID && customVoices()[currentID()]) sourceID = currentID();
        if (event.target !== primary || (id.startsWith('kokoro:') && !customVoices()[id])) {
          if (event.target === primary) {
            choice.primary = id;
            if (customVoices()[currentID()] || !voices.has(choice.secondary)) choice.secondary = '';
          } else if (event.target === firstVoice) {
            choice.primary = firstVoice.value;
          } else if (event.target === secondary) {
            choice.secondary = secondary.value;
            choice.weight = 50;
          } else if (event.target === weight) choice.weight = Number(weight.value);
          else if (event.target === speed) choice.speed = Number(speed.value);
          id = choice.primary;
          if (choice.secondary && choice.secondary !== id) id += '+' + choice.secondary.slice('kokoro:'.length) + '@' + choice.weight;
          if (choice.speed !== 100) id += '~' + choice.speed;
        }
        if (!choice.secondary || id === sourceID) sourceID = undefined;
        config.preferredVoiceIdentifier = id;
        if (event.target === weight) {
          // Keep the slider and its surrounding controls stable throughout a drag.
          resetPreview();
          primary.value = !id || customVoices()[id] ? id : choice.primary;
          updateBlend(choice);
          updateLibraryControls();
        } else refreshVoice();
      }
      weight.addEventListener('input', changeVoice);
      for (const picker of [primary, firstVoice, secondary, speed]) picker.addEventListener('change', changeVoice);
      input.addEventListener('input', resetPreview);
      input.addEventListener('keydown', event => {
        if (event.key !== 'Enter' || event.isComposing) return;
        event.preventDefault();
        event.stopPropagation();
        if (!event.repeat) preview.click();
      });
      preview.onclick = () => {
        previewAnnouncerVoice(preview, selected(), input, status, !selected() ? 'automatic' : undefined);
      };
      refreshVoice();
    }

    function renderAnnouncerEditor(config) {
      const root = document.getElementById('announcerEditorBody');
      if (!root) return;
      const allVoiceChannels = [];
      Object.entries(announcerData.voiceChannelsByServer).forEach(([serverId, channels]) => {
        const serverName = announcerData.servers.find(s => s.id === serverId)?.name || 'Server';
        channels.forEach(ch => {
          // `label` disambiguates in the dropdown; `name` is what gets stored,
          // matching the bare channel name the native sheet writes.
          allVoiceChannels.push({ id: ch.id, name: ch.name, label: `${serverName} — #${ch.name}` });
        });
      });

      const channelLabel = (config.voiceChannelName && config.voiceChannelName !== '—')
        ? escapeHTML(config.voiceChannelName)
        : 'this channel';

      const toggle = (id, key, title, description, indented) =>
        editorToggle(id, config[key], title, description, { indented });

      const select = (id, options, selected) => `
        <select id="${id}" class="field-select" aria-label="${({ acConnectionMinutes: 'Duration', acConnectionMode: 'Connection mode', acEmptyGrace: 'Empty-channel grace' })[id]}">
          ${options.map(o => `<option value="${escapeHTML(String(o.value))}" ${String(o.value) === String(selected) ? 'selected' : ''}>${escapeHTML(o.label)}</option>`).join('')}
        </select>
      `;

      // MARK: Identity

      // Name, icon and colour as one header with a live preview of the list
      // row. Icon and colour stay in acSymbol / acTint for the read-back.
      const currentSymbol = announcerSymbolSF(config.symbol);
      const currentTint = config.tint || 'purple';
      const identitySection = `
        <div class="ac-identity">
          <span id="acPreview" class="ub-item-icon ac-identity-preview" style="--brand:${getTintHex(currentTint)};"><i class="lucide" data-lucide="${announcerSymbolLucide(currentSymbol)}"></i></span>
          <div class="ac-identity-fields">
            <input id="acName" class="field-input" value="${escapeHTML(config.name || '')}" placeholder="Name, e.g. Lounge Announcer" aria-label="Name">
            <div class="ac-identity-pickers">
              <input id="acSymbol" type="hidden" value="${escapeHTML(currentSymbol)}">
              <div id="acSymbols" class="ac-choice-row" role="radiogroup" aria-label="Icon">
                ${ANNOUNCER_SYMBOLS.map(sym => `<button type="button" class="ac-icon-choice${sym.sf === currentSymbol ? ' is-selected' : ''}" data-symbol="${escapeHTML(sym.sf)}" title="${escapeHTML(sym.label)}" aria-label="${escapeHTML(sym.label)}" role="radio" aria-checked="${sym.sf === currentSymbol}"><i class="lucide" data-lucide="${sym.lucide}"></i></button>`).join('')}
              </div>
              <input id="acTint" type="hidden" value="${escapeHTML(currentTint)}">
              <div id="acColours" class="ac-choice-row" role="radiogroup" aria-label="Colour">
                ${['purple', 'blue', 'indigo', 'teal', 'green', 'orange', 'pink'].map(t => `<button type="button" class="ac-tint-choice${t === currentTint ? ' is-selected' : ''}" data-tint="${t}" style="--swatch:${getTintHex(t)};" title="${t[0].toUpperCase() + t.slice(1)}" aria-label="${t}" role="radio" aria-checked="${t === currentTint}"></button>`).join('')}
              </div>
            </div>
          </div>
        </div>`;

      // MARK: Voice Channel

      const voiceChannelBody = allVoiceChannels.length === 0
        ? '<div class="ac-note">No voice channels found. Connect the bot to Discord first.</div>'
        : editorRow('Voice Channel', `
            <select id="acVoiceChannel" class="field-select" data-channel-picker>
              <option value="">— Pick a voice channel —</option>
              ${allVoiceChannels.map(vc => `<option value="${escapeHTML(vc.id)}" data-channel-name="${escapeHTML(vc.name)}" ${vc.id === config.voiceChannelID ? 'selected' : ''}>${escapeHTML(vc.label)}</option>`).join('')}
            </select>
          `);

      const voiceChannelSection = editorSection('volume-2', 'Voice Channel', voiceChannelBody);

      // MARK: Connection

      const durationRow = config.connectionMode === 'fixed'
        ? editorRow('Duration', select('acConnectionMinutes', ANNOUNCER_CONNECTION_MINUTES.map(m => ({ value: m, label: announcerMinutesLabel(m) })), config.connectionMinutes))
        : editorRow('Empty-channel grace', select('acEmptyGrace', ANNOUNCER_GRACE_SECONDS.map(s => ({ value: s, label: `${s} sec` })), config.emptyChannelGraceSeconds));

      const durationNote = config.connectionMode === 'fixed'
        ? `SwiftBot leaves after ${config.connectionMinutes} minutes of reading, even if users are still present.`
        : `SwiftBot pauses reads as soon as the room is empty, then leaves if nobody returns within ${config.emptyChannelGraceSeconds} seconds.`;

      const connectionSection = editorSection('zap', 'Connection',
        toggle('acAutoJoin', 'autoJoin', 'Auto-join when someone enters',
          `SwiftBot joins ${channelLabel} automatically whenever a member enters.`) +
        toggle('acIntroduceOnManualJoin', 'introduceOnManualJoin', 'Introduce on /announce join',
          'SwiftBot says a short intro when someone starts this announcer manually.') +
        toggle('acAutoJoinOnStream', 'autoJoinOnStream', 'Auto-join when someone goes live',
          `SwiftBot joins ${channelLabel} automatically when a member starts a Go Live stream there.`) +
        (config.autoJoinOnStream
          ? toggle('acIntroduceOnStreamJoin', 'introduceOnStreamJoin', 'Announce on stream join',
              'SwiftBot says &ldquo;I&rsquo;ll read notifications during the stream.&rdquo; when it joins for a stream.', true)
          : '') +
        '<div class="ac-divider"></div>' +
        editorRow('Stay connected', select('acConnectionMode', [
          { value: 'fixed', label: 'Fixed time' },
          { value: 'untilEmpty', label: 'Until last person leaves' }
        ], config.connectionMode)) +
        durationRow +
        `<div class="ac-note">${durationNote}</div>`
      );

      // MARK: Reads From

      const readsFromSection = editorSection('message-square', 'Reads From',
        toggle('acReadVoiceChat', 'readVoiceChannelChat', 'Read voice channel chat',
          "Reads the voice channel's built-in text chat — the chat viewers see beside a Go Live stream.") +
        toggle('acIgnoreWebhooks', 'ignoreWebhooks', 'Only read server members',
          'Skips messages posted by webhooks and integrations, so only real server members are read aloud.') +
        '<div class="ac-divider"></div>' +
        '<label class="ac-field-label">Text channels</label>' +
        '<div id="acChannelPicker"></div>'
      );

      // MARK: Behaviour

      const chip = (id, key, title) => `<label class="patchy-role-chip ac-behaviour-chip"><input id="${id}" type="checkbox" ${config[key] ? 'checked' : ''}><span>${title}</span></label>`;
      const behaviourSection = editorSection('sliders-horizontal', 'Behaviour',
        '<div class="ac-behaviour-grid">' +
        chip('acSummariseLong', 'summariseLong', 'Shorten long messages') +
        chip('acIgnoreLinks', 'ignoreLinks', 'Ignore links') +
        chip('acSkipBots', 'skipBots', 'Skip bot messages') +
        chip('acIgnoreEmojiSpam', 'ignoreEmojiSpam', 'Ignore emoji spam') +
        chip('acKeepShort', 'keepShort', 'Keep announcements short') +
        chip('acSuppressRepeatedNames', 'suppressRepeatedSpeakerNames', 'Skip repeated speaker names') +
        '</div>' +
        toggle('acSmartShorten', 'smartShortenWithAppleIntelligence', 'Use Apple Intelligence to shorten',
          'Rewrites long or noisy messages into one short spoken sentence on-device, falling back to the length caps below when unavailable.') +
        '<div class="ac-note">Repeated messages from the same person omit their name for two minutes, until somebody else speaks. ' +
        'Messages over 1000 characters are trimmed instead of skipped, ending with a spoken &ldquo;message continues&rdquo;. ' +
        '&ldquo;Keep announcements short&rdquo; trims everything to 160 characters instead.</div>'
      );

      const enabledRow = editorToggle('acEnabled', config.enabled, 'Announcer is on',
        'Turn off to keep these settings without SwiftBot joining or reading.', { layoutClass: 'ac-enabled-row' });
      root.innerHTML = identitySection + voiceChannelSection + connectionSection + readsFromSection + behaviourSection + enabledRow;

      bindAnnouncerEditor(root, config);
    }

    function bindAnnouncerEditor(root, config) {
      // Re-render in place when a choice changes what other fields are shown,
      // matching how the native sheet reveals and swaps rows.
      const rerender = () => {
        readAnnouncerEditorInto(config);
        renderAnnouncerEditor(config);
      };

      // Icon and colour choices update the hidden fields and the preview in
      // place, so typing in the name isn't lost to a re-render.
      bindRadioChoices(root.querySelector('#acSymbols'), btn => {
        document.getElementById('acSymbol').value = btn.dataset.symbol;
        const preview = document.getElementById('acPreview');
        preview.innerHTML = `<i class="lucide" data-lucide="${announcerSymbolLucide(btn.dataset.symbol)}"></i>`;
        refreshIcons();
      });
      bindRadioChoices(root.querySelector('#acColours'), btn => {
        document.getElementById('acTint').value = btn.dataset.tint;
        document.getElementById('acPreview').style.setProperty('--brand', getTintHex(btn.dataset.tint));
      });

      // Text channels for the selected voice channel's server.
      let serverId = '';
      Object.entries(announcerData.voiceChannelsByServer).forEach(([sId, channels]) => {
        if (channels.some(ch => ch.id === config.voiceChannelID)) serverId = sId;
      });
      mountAnnouncerChannelPicker(config, serverId);

      // Only these inputs change which rows are visible or what the notes say.
      ['acAutoJoinOnStream', 'acConnectionMode', 'acConnectionMinutes', 'acEmptyGrace']
        .forEach(id => document.getElementById(id)?.addEventListener('change', rerender));

      document.getElementById('acVoiceChannel')?.addEventListener('change', () => {
        readAnnouncerEditorInto(config);
        // Name an untouched config after the channel it reads, as the native sheet does.
        if (!config.name || config.name === 'New Voice Channel') {
          if (config.voiceChannelName && config.voiceChannelName !== '—') {
            config.name = config.voiceChannelName;
          }
        }
        renderAnnouncerEditor(config);
      });

      refreshIcons();
    }
