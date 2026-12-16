    let announcerData = null;
    let announcerPreview = null;

    function stopAnnouncerPreview() {
      announcerPreview?.stop();
    }

    SwiftBotLifecycle.registerView('announcer', { deactivate: stopAnnouncerPreview });

    // Start Web Audio from the click so mobile browsers can unlock playback
    // immediately, even when the Mac needs a few seconds to render the voice.
    async function previewAnnouncerVoice(button, picker, input, status) {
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
            body: JSON.stringify({ voiceID: picker.value, text: text || undefined })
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

      newBtn.onclick = () => openAnnouncerConfigEditor(null);
      refreshIcons();
    }

    // Read-only mirror of the native Announcer tab's "Current State" panel.
    //
    // This replaces the old "Default Announcer" editor. Server / voice channel /
    // text channel / read-text-source are live session state that the app
    // rewrites on every announcer connect (see activateAnnouncerConfig), so
    // presenting them as editable settings was misleading — they are shown here
    // as status instead. Auto-connect, the one durable preference, stays a
    // toggle on the stats card above.
    function renderAnnouncerLiveState() {
      const node = document.getElementById('announcerLiveState');
      if (!node || !announcerData) return;

      const state = announcerData.liveState;
      if (!state) {
        node.innerHTML = '<div class="placeholder">Live announcer state is unavailable.</div>';
        return;
      }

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

      node.innerHTML = `
        <div class="ac-state-head">
          <div class="ac-state-icon${state.isConnected ? ' is-online' : ''}">
            <i class="lucide" data-lucide="${statusIcon}"></i>
          </div>
          <div class="ub-shrink">
            <div class="ac-state-title">${escapeHTML(state.connectionLabel)}</div>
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

      // Mirrors `/announce disconnect`: leaves the channel and arms the same
      // one-hour hold, so auto-join and recovery don't pull the bot straight
      // back in.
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
      // Same as the native Reconnect: clears a manual hold and rejoins the
      // first enabled voice channel.
      document.getElementById('announcerReconnect')?.addEventListener('click', async (e) => {
        const button = e.currentTarget;
        button.disabled = true;
        try {
          await postJSON('/api/announcer/reconnect', {});
          if (!button.isConnected || currentView !== 'announcer') return;
          setMessage('Reconnecting the announcer…', 'success');
          SwiftBotLifecycle.setViewTimeout('announcer', () => {
            loadAnnouncer().catch(() => { button.disabled = false; });
          }, 4000);
        } catch (error) {
          button.disabled = false;
          if (button.isConnected && currentView === 'announcer') setMessage(hostErrorMessage(error, 'Couldn’t reconnect the announcer.'), 'error');
        }
      });
      document.getElementById('announcerDisconnect')?.addEventListener('click', async () => {
        if (!(await confirmDialog({ title: 'Disconnect the announcer?', message: 'Automatic joins and recovery pause for one hour.', confirmLabel: 'Disconnect', destructive: true }))) return;
        try {
          await postJSON('/api/announcer/disconnect', {});
          setMessage('Announcer disconnected. Automatic joins paused for one hour.', 'success');
          await loadAnnouncer();
        } catch (error) {
          setMessage(error.message || 'Could not disconnect the announcer.', 'error');
        }
      });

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
        preferredVoiceIdentifier: '',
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

      // The shared modal hides its contents on close. Clear this editor's field
      // on dismissal and accepted writes, even if a subsequent refresh fails.
      const editor = document.getElementById('announcerEditorBody');
      const clearPreviewText = () => {
        const field = editor.querySelector('#acPreviewText');
        if (field) field.value = '';
      };
      modalDismissHandler = () => {
        stopAnnouncerPreview();
        clearPreviewText();
      };
      document.getElementById('announcerEditorDelete')?.addEventListener('click', stopAnnouncerPreview);
      bindEditorDelete('announcerEditorDelete', { title: `Delete “${config.name || 'this voice channel'}”?`, message: 'This can’t be undone.' },
        () => postJSON('/api/announcer/config/delete', { id: config.id }), () => {
          clearPreviewText();
          announcerData.configs = announcerData.configs.filter(item => item.id !== config.id);
          if (currentView === 'announcer') renderAnnouncerView();
          return loadAnnouncer();
        });

      renderAnnouncerEditor(config);

      document.getElementById('announcerEditorSave').onclick = e => {
        stopAnnouncerPreview();
        readAnnouncerEditorInto(config);
        if (!config.name) config.name = 'Voice Channel';
        commitEditor(e.currentTarget, () => postJSON('/api/announcer/config/upsert', { config }), () => {
          clearPreviewText();
          return loadAnnouncer();
        });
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
      const voiceEl = value('acPreferredVoice');
      if (voiceEl) config.preferredVoiceIdentifier = voiceEl.value;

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

    function renderAnnouncerEditor(config) {
      stopAnnouncerPreview();
      const root = document.getElementById('announcerEditorBody');
      if (!root) return;
      // Preserve the phrase across conditional row changes without adding it to the saved config.
      const previewDraft = root.querySelector('#acPreviewText')?.value ?? '';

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
        <select id="${id}" class="field-select" aria-label="${({ acPreferredVoice: 'Reading voice', acConnectionMinutes: 'Duration', acConnectionMode: 'Connection mode', acEmptyGrace: 'Empty-channel grace' })[id]}">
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

      const readingVoiceOptions = (announcerData.installedVoices || []).map(v => ({ value: v.id, label: v.name }));
      const defaultID = announcerData.preferredVoiceIdentifier || announcerData.automaticVoiceIdentifier;
      const defaultName = readingVoiceOptions.find(o => o.value === defaultID)?.label;
      const hasKokoro = readingVoiceOptions.some(o => o.value.startsWith('kokoro:'));
      const missingVoice = config.preferredVoiceIdentifier && !readingVoiceOptions.some(o => o.value === config.preferredVoiceIdentifier);
      if (missingVoice) {
        readingVoiceOptions.push({ value: config.preferredVoiceIdentifier, label: `${config.preferredVoiceIdentifier} (unavailable)` });
      }

      const voiceChannelBody = (allVoiceChannels.length === 0
        ? '<div class="ac-note">No voice channels found. Connect the bot to Discord first.</div>'
        : editorRow('Voice Channel', `
            <select id="acVoiceChannel" class="field-select" data-channel-picker>
              <option value="">— Pick a voice channel —</option>
              ${allVoiceChannels.map(vc => `<option value="${escapeHTML(vc.id)}" data-channel-name="${escapeHTML(vc.name)}" ${vc.id === config.voiceChannelID ? 'selected' : ''}>${escapeHTML(vc.label)}</option>`).join('')}
            </select>
          `)) +
          editorRow('Reading Voice', select(
            'acPreferredVoice',
            [{ value: '', label: defaultName ? `Auto · ${defaultName}` : 'Auto (best English voice)' }].concat(readingVoiceOptions),
            config.preferredVoiceIdentifier
          ), 'acPreferredVoice') +
          editorRow('Preview text', '<div class="ac-voice-picker">' +
            '<input class="field-input" id="acPreviewText" maxlength="120" autocomplete="off" spellcheck="false" placeholder="Leave blank for a sample" aria-describedby="acPreviewHelp acPreviewStatus">' +
            '<button type="button" class="secondary-action" id="acPreviewVoice" title="Preview this voice in your browser only">Preview</button></div>' +
            '<div id="acPreviewHelp" class="ub-help">Up to 120 characters or 15 seconds. This text isn’t saved.</div>' +
            '<div id="acPreviewStatus" class="ub-help" role="status"></div>', 'acPreviewText') +
          '<div class="ac-note" id="acVoiceNote" aria-live="polite"></div>';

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

      const readingVoice = root.querySelector('#acPreferredVoice');
      if (readingVoice) {
        const note = root.querySelector('#acVoiceNote');
        const preview = root.querySelector('#acPreviewVoice');
        const status = root.querySelector('#acPreviewStatus');
        const input = root.querySelector('#acPreviewText');
        input.value = previewDraft;
        input.addEventListener('input', () => {
          stopAnnouncerPreview();
          status.textContent = '';
        });
        input.addEventListener('keydown', event => {
          if (event.key !== 'Enter' || event.isComposing) return;
          event.preventDefault();
          event.stopPropagation();
          if (!event.repeat) preview.click();
        });
        preview.onclick = () => previewAnnouncerVoice(preview, readingVoice, input, status);
        const updateNote = () => {
          stopAnnouncerPreview();
          status.textContent = '';
          const selected = readingVoice.value || defaultID || '';
          const unavailable = (missingVoice && readingVoice.value === config.preferredVoiceIdentifier)
            || (selected.startsWith('kokoro:') && !announcerData.installedVoices?.some(v => v.id === selected));
          preview.disabled = !!unavailable;
          note.textContent = unavailable
            ? 'This voice is unavailable on the active Mac. Announcer will use a system voice and keep your selection.'
            : hasKokoro
              ? 'Preview plays only in this browser. Kokoro runs locally on the active Mac.'
              : 'Preview plays only in this browser. Add Kokoro in SwiftBot settings under Speech on the active Mac.';
        };
        readingVoice.setAttribute('aria-describedby', 'acVoiceNote');
        readingVoice.addEventListener('change', updateNote);
        updateNote();
      }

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
