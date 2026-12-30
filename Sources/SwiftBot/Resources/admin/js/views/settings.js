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
        <button id="botDiscordStatus" class="ub-row ub-row-link" type="button" ${dashboardConfig.discordStatus ? '' : 'disabled'}>
          <div class="ub-row-text">
            <div class="ub-row-title">Discord status</div>
            <div class="ub-row-desc">Edit the lines and triggers shown in Bot Profile.</div>
          </div>
          <i class="lucide ub-row-chevron" data-lucide="chevron-right"></i>
        </button>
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
    let statusWatch;
    function clearBotStatusWatch() {
      statusWatch?.request?.abort();
      SwiftBotLifecycle.cancelViewTimer('settings', statusWatch?.timer);
      statusWatch = null;
      botActionPending = false;
    }

    function followBotStatus(watch) {
      if (statusWatch !== watch || SwiftBotLifecycle.getActiveView() !== 'settings') return;
      watch.timer = SwiftBotLifecycle.setViewTimeout('settings', async () => {
        const request = watch.request = new AbortController();
        let status;
        try { status = await loadStatus(request.signal); } catch { /* bounded status reads only */ }
        if (request.signal.aborted || statusWatch !== watch) return;
        renderSettingsView();
        if (['running', 'stopped'].includes(status?.botStatus) || --watch.remaining === 0) {
          statusWatch = null;
          return;
        }
        followBotStatus(watch);
      }, 1500);
    }

    async function runBotAction(action) {
      const session = currentUser;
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
      if (session !== currentUser) return;
      clearBotStatusWatch();
      botActionPending = true;
      if (currentView === 'settings') renderSettingsView();
      try {
        await postJSON(`/api/bot/${action}`, {});
        if (session !== currentUser) return;
        setMessage(({ start: 'Starting the bot…', stop: 'Bot stopped.', restart: 'Restarting the bot…' })[action], 'success');
      } catch (error) {
        if (session !== currentUser) return;
        setMessage(hostErrorMessage(error, 'Couldn’t do that. Check Activity for details.'), 'error');
      }
      botActionPending = false;
      statusWatch = { remaining: 12 };
      followBotStatus(statusWatch);
    }

    function bindBotGroup(panels) {
      panels.querySelector('#botStart')?.addEventListener('click', () => runBotAction('start'));
      panels.querySelector('#botStop')?.addEventListener('click', () => runBotAction('stop'));
      panels.querySelector('#botRestart')?.addEventListener('click', () => runBotAction('restart'));
      panels.querySelector('#botPermissions')?.addEventListener('click', openBotPermissions);
      panels.querySelector('#botDiscordStatus')?.addEventListener('click', () => openDiscordStatus());
    }

// Settings and Bot Profile share one editor and the bootstrap config.
const { renderBotProfile, openDiscordStatus } = (() => {
    const statusScenes = { idle: 'Quiet', voice: 'Voice chat', chat: 'Busy chat', both: 'Voice and busy chat', welcome: 'New member' };
    const statusIdeasByScene = {
      idle: [
        'AFK until someone says snacks', 'Holding down the fort. It’s heavy.',
        'Practising my indoor voice', 'Saving a seat for the next ping',
        'Everyone’s a lurker today. Respect.', 'On my third cup of decaf'
      ],
      voice: [
        '🎙️ {voice} in voice. Who’s eating chips?', 'Podcast in progress · {voice} on air',
        '{voice} in voice, one mysterious echo', 'Testing, testing… is this thing muted?',
        'Waiting for the dog to join the call', 'On air with {voice} {people} and a squeaky chair'
      ],
      chat: [
        'I blinked. {messages} messages later…', 'My scroll wheel needs a break',
        '{messages} messages in a minute. I read three.', 'Someone just typed “hear me out”',
        'One minute, {messages} messages, zero context', 'Catching up on the lore'
      ],
      both: [
        '{voice} in voice and the chat has subtitles', 'Surround sound, now with live commentary',
        '{voice} on mic. {messages} messages in the group chat.', 'Two conversations, one very busy bird',
        'Which chat are we laughing in?', 'The call has a live studio audience'
      ],
      welcome: [
        'Quick, act normal. Someone joined!', 'Scoot over, we’ve got company',
        'New face! Who’s giving the tour?', 'Pull up a chair. We saved you one.',
        'Welcome! The good memes are further up.', 'One more for the next round'
      ]
    };

    function statusSceneEnabled(config, key) {
      return key === 'idle' || (key === 'both' ? config.voiceEnabled && config.chatEnabled : config[key + 'Enabled']);
    }

    function statusSample(line, key, config) {
      const voice = ['voice', 'both'].includes(key) ? Math.max(4, config.minimumVoice) : 0;
      const messages = ['chat', 'both'].includes(key) ? Math.max(12, config.messagesPerMinute) : 0;
      return line.replaceAll('{voice}', voice).replaceAll('{people}', voice === 1 ? 'person' : 'people').replaceAll('{messages}', messages);
    }

    const tones = {standard:'Standard', playful:'Playful', sarcastic:'Sarcastic', wholesome:'Wholesome', professional:'Professional', custom:'Custom'};

    function openPersonality() {
      const session = currentUser;
      const profile = dashboardConfig.botProfile;
      const config = dashboardConfig.discordStatus;
      showModal('Personality',
        editorSection('messages-square', 'Bot-wide tone',
          editorRow('Personality', `<select class="field-select" id="profileTone">${Object.entries(tones).map(([key, name]) =>
            `<option value="${key}">${name}</option>`).join('')}</select>`, 'profileTone') +
          `<div id="profileCustomRow">${editorRow('Describe the tone',
            '<input class="field-input" id="profileCustom" maxlength="200" placeholder="Dry Kiwi wit, no emoji" autocomplete="off">', 'profileCustom')}</div>` +
          '<p class="ub-help">Applies to AI replies in DMs and servers, AI help intros and generated statuses. Keep personal details out of your description.</p>') +
        editorSection('sparkles', 'Discord status',
          editorToggle('profileDynamic', profile.dynamicStatusEnabled, 'Dynamic statuses',
            'Apple Intelligence writes statuses on the bot’s Mac. SwiftBot uses saved lines while it waits or if generation fails.') +
          editorRow('Preview for', `<select class="field-select" id="profileScene">${Object.entries(statusScenes).map(([key, name]) =>
            `<option value="${key}">${name}</option>`).join('')}</select>`, 'profileScene') +
          '<button type="button" class="secondary-action" id="profileTry">Preview statuses</button>' +
          '<div class="ub-help" role="status" id="profileSample">Try this tone without saving or changing Discord.</div>'),
        `<span id="profileError" class="modal-hint"></span>
        <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
        <button class="primary-action" type="button" id="profileSave">Save</button>`);
      const field = id => document.getElementById(id);
      const tone = field('profileTone');
      const custom = field('profileCustom');
      const dynamic = field('profileDynamic');
      const scene = field('profileScene');
      const preview = field('profileTry');
      const sample = field('profileSample');
      const save = field('profileSave');
      tone.value = profile.tone;
      custom.value = profile.customTone;
      const draft = () => ({tone:tone.value, customTone:custom.value.trim(), dynamicStatusEnabled:dynamic.checked});
      let revision = 0;
      function update() {
        revision++;
        const describe = tone.value === 'custom';
        field('profileCustomRow').classList.toggle('hidden', !describe);
        const error = describe && !custom.value.trim() ? 'Describe your custom tone.' : '';
        editorValidity(save, field('profileError'), error);
        preview.disabled = !!error;
        sample.textContent = 'Try this tone without saving or changing Discord.';
      }
      tone.onchange = custom.oninput = scene.onchange = update;
      update();
      refreshIcons();
      preview.onclick = async () => {
        const version = revision;
        const key = scene.value;
        preview.disabled = true;
        sample.textContent = 'Generating on the bot’s Mac…';
        try {
          const result = await SwiftBotAPI.postJSON('/api/bot/status/preview', {botProfile:draft(), scene:key},
            {csrfToken, signal:AbortSignal.timeout(30000)});
          if (revision !== version || !sample.isConnected || session !== currentUser) return;
          const lines = result.lines?.length ? result.lines : config.lines[key];
          sample.textContent = result.lines?.length ? 'Generated with sample counts' : 'Generation unavailable. Showing saved lines.';
          for (const line of lines) {
            const row = document.createElement('div');
            row.textContent = statusSample(line, key, config);
            sample.append(row);
          }
        } catch {
          if (revision === version) sample.textContent = 'Preview unavailable. Try again.';
        } finally {
          if (revision === version) preview.disabled = false;
        }
      };
      save.onclick = () => {
        const botProfile = draft();
        commitEditor(save, async () => {
          await postJSON('/api/config', {botProfile});
          if (session === currentUser && dashboardConfig) dashboardConfig.botProfile = botProfile;
        }, () => {
          if (session !== currentUser) return;
          if (currentView === 'botprofile') renderBotProfile();
          return refreshBotProfile();
        });
      };
    }

    function refreshBotProfile() {
      return readWithNotice('botProfilePanels', 'Bot Profile', loadConfig, {
        hasData: () => !!dashboardConfig?.discordStatus,
        rerender: () => { if (currentView === 'botprofile') renderBotProfile(); }
      });
    }

    function renderBotProfile() {
      const panels = document.getElementById('botProfilePanels');
      const edit = document.getElementById('botProfileEdit');
      const config = dashboardConfig?.discordStatus;
      edit.disabled = !config;
      if (!config) {
        panels.innerHTML = '<div class="ub-empty">Discord status unavailable.</div>';
        if (!dashboardConfig) refreshBotProfile().catch(() => {});
        return;
      }
      edit.onclick = () => openDiscordStatus();
      const profile = dashboardConfig.botProfile;
      const previousScene = panels.querySelector('#statusIdeaScene')?.value;
      const rotation = config.rotationSeconds === 30 ? '30 seconds' : plural(config.rotationSeconds / 60, 'minute');
      const icons = {idle:'moon', voice:'mic', chat:'messages-square', both:'radio', welcome:'hand'};
      const scenes = Object.entries(statusScenes);
      panels.innerHTML = `
        ${profile ? `<section class="ub-group">
          <div class="ub-group-head"><h2>Personality</h2></div>
          <div class="ub-group-card glass">
            <button type="button" class="ub-row ub-row-link" id="profilePersonality">
              <i class="lucide" data-lucide="sparkles"></i>
              <span class="ub-row-text"><span class="ub-row-title">${escapeHTML(tones[profile.tone])}</span>
                <span class="ub-row-desc">AI replies and help intros · Dynamic statuses ${profile.dynamicStatusEnabled ? 'on' : 'off'}</span></span>
              <i class="lucide ub-row-chevron" data-lucide="chevron-right"></i>
            </button>
          </div>
        </section>` : ''}
        <section class="ub-group">
          <div class="ub-group-head"><h2>${profile?.dynamicStatusEnabled ? 'Saved fallback lines' : 'Discord status'}</h2></div>
          <div class="ub-group-card glass">${scenes.map(([key, name]) => `
            <button type="button" class="ub-row ub-row-link" data-status-scene="${key}">
              <i class="lucide" data-lucide="${icons[key]}"></i>
              <span class="ub-row-text"><span class="ub-row-title">${name}</span>
                <span class="ub-row-desc">${escapeHTML(statusSample(config.lines[key][0], key, config))}</span></span>
              <span class="ub-row-value">${statusSceneEnabled(config, key) ? plural(config.lines[key].length, 'line') : 'Off'}</span>
              <i class="lucide ub-row-chevron" data-lucide="chevron-right"></i>
            </button>`).join('')}</div>
          <p class="ub-help">${profile?.dynamicStatusEnabled ? 'SwiftBot shows these lines whenever it’s waiting for Apple Intelligence.' : 'SwiftBot uses your saved lines.'} Statuses rotate every ${rotation}. Previews use sample counts.</p>
        </section>
        <section class="ub-group">
          <div class="ub-group-head"><h2>Playful Lines</h2>
            <span><select id="statusIdeaScene" class="field-select" aria-label="Ideas for">${scenes.map(([key, name]) =>
              `<option value="${key}">${name}</option>`).join('')}</select></span>
          </div>
          <div class="ub-group-card glass" id="statusLibrary"></div>
          <p class="ub-help">Add a line to your draft. It only appears on Discord after you save.</p>
        </section>`;
      if (profile) panels.querySelector('#profilePersonality').onclick = openPersonality;
      panels.querySelectorAll('[data-status-scene]').forEach(row => row.onclick = () => openDiscordStatus(row.dataset.statusScene));
      const scene = panels.querySelector('#statusIdeaScene');
      const list = panels.querySelector('#statusLibrary');
      function renderIdeas() {
        const key = scene.value;
        const saved = config.lines[key].map(line => line.trim());
        list.innerHTML = statusIdeasByScene[key].map((line, i) => `
          <div class="ub-row">
            <span class="ub-row-text"><span class="ub-row-title">${escapeHTML(statusSample(line, key, config))}</span></span>
            ${saved.includes(line) ? '<span class="ub-row-value">Added</span>' : saved.length >= 10 ? '<span class="ub-row-value">10/10 lines</span>' :
              `<button class="mini-btn" type="button" data-status-add="${i}" aria-label="Add ${escapeHTML(line)}">Add</button>`}
          </div>`).join('');
        list.querySelectorAll('[data-status-add]').forEach(button => {
          button.onclick = () => openDiscordStatus(key, statusIdeasByScene[key][button.dataset.statusAdd]);
        });
      }
      if (previousScene) scene.value = previousScene;
      scene.onchange = renderIdeas;
      renderIdeas();
      refreshIcons();
    }

    function openDiscordStatus(initialScene = 'idle', suggestion = null) {
      const config = dashboardConfig?.discordStatus;
      if (!config) return;
      const session = currentUser;
      const fromProfile = currentView === 'botprofile';
      const scenes = statusScenes;
      const triggers = [
        ['voice', 'minimumVoice', 'Minimum people in monitored channels', 1, 100],
        ['chat', 'messagesPerMinute', 'Messages per minute in one server', 1, 100],
        ['welcome', 'welcomeSeconds', 'Seconds to show the welcome', 30, 600]
      ];
      const tokens = { voice: 'People in voice', people: 'Person or people', messages: 'Messages in the busiest server over the last minute' };
      const bot = dashboardStatus?.botUsername || 'SwiftBot';
      const avatar = dashboardStatus?.botAvatarURL || '/assets/SwiftBird3.png';
      const fields = triggers.map(([key, field, hint, min, max]) => `
        <div class="discord-status-trigger">
          ${editorToggle('status-' + key, config[key + 'Enabled'], scenes[key], hint)}
          <input class="field-input" type="number" id="status-${field}" aria-label="${hint}" min="${min}" max="${max}" value="${escapeHTML(String(config[field]))}">
        </div>`).join('');
      showModal('Discord status',
        editorSection('message-square', 'Status lines',
          editorRow('When', `<select id="statusScene" class="field-select">${Object.entries(scenes).map(([key, name]) =>
            `<option value="${key}">${name}</option>`).join('')}</select>`, 'statusScene') +
          `<div class="wf-preview" role="group" aria-label="Discord preview">
            <div class="wf-message"><img src="${escapeHTML(avatar)}" alt="" class="wf-avatar">
              <div class="wf-message-main"><div class="wf-author">${escapeHTML(bot)} <span class="wf-bot-tag">APP</span></div>
                <div class="wf-text" id="statusPreview"></div></div>
            </div>
          </div>
          <div class="discord-status-caption">
            <label for="statusLines">One status per line</label>
            <span class="ub-help is-flush" id="statusCounter"></span>
          </div>
          <textarea class="field-input wf-template" rows="4" id="statusLines" aria-describedby="statusHelp statusCounter"></textarea>
          <div class="wf-tokens"><span>Insert</span>${Object.entries(tokens).map(([key, hint]) =>
            `<button type="button" class="mini-btn" data-status-token="${key}" data-tooltip="${hint}">{${key}}</button>`).join('')}
          </div>
          <div class="ub-help" id="statusHelp">Select a line to preview it with sample counts. Add up to 10 lines per situation.</div>` +
          editorRow('Playful Lines', '<select class="field-select" id="statusPick"></select>', 'statusPick') +
          editorRow('Rotate lines every', `<select class="field-select" id="statusRotation">${[30, 60, 120, 300].map(seconds =>
            `<option value="${seconds}" ${seconds === config.rotationSeconds ? 'selected' : ''}>${seconds === 30 ? '30 seconds' : seconds === 60 ? '1 minute' : seconds / 60 + ' minutes'}</option>`).join('')}</select>`, 'statusRotation')) +
        editorSection('zap', 'Triggers', fields +
          '<p class="ub-help">Welcomes take priority. Voice and busy chat can combine. Quiet is the fallback.</p>'),
        `<div class="modal-footer-start"><button id="statusIdeas" class="secondary-action" type="button"><i class="lucide" data-lucide="sparkles"></i> <span>Add idea</span></button></div>
        <span id="statusError" class="modal-hint"></span>
        <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
        <button class="primary-action" type="button" id="saveDiscordStatus">Save</button>`,
        { wide: true, subtitle: 'All servers see the same status. SwiftBot checks for changes every 15 seconds.' });
      const field = id => document.getElementById(id);
      const scene = field('statusScene');
      const lines = field('statusLines');
      const save = field('saveDiscordStatus');
      const ideas = field('statusIdeas');
      scene.value = initialScene;
      const drafts = Object.fromEntries(Object.keys(scenes).map(key => [key, config.lines[key].join('\n')]));
      let undo;
      const split = value => value.split('\n').map(line => line.trim()).filter(Boolean);
      function update() {
        const draft = { lines: {}, rotationSeconds: Number(field('statusRotation').value) };
        let error = '';
        for (const [key, name] of Object.entries(scenes)) {
          const group = draft.lines[key] = split(drafts[key]);
          if (!group.length || group.length > 10) error ||= `${name} needs 1–10 lines.`;
          if (group.some(line => line.length > 128 || /[\p{Cc}\u2028\u2029]/u.test(line))) error ||= `Check ${name} lines (128 characters max).`;
        }
        for (const [key, number, , min, max] of triggers) {
          const active = draft[key + 'Enabled'] = field('status-' + key).checked;
          const input = field('status-' + number);
          input.disabled = !active;
          draft[number] = input.valueAsNumber;
          if (!Number.isInteger(draft[number]) || draft[number] < min || draft[number] > max) {
            if (active) error ||= `${scenes[key]} needs ${min}–${max}.`;
            else draft[number] = config[number];
          }
        }
        for (const option of scene.options) {
          const key = option.value;
          const enabled = statusSceneEnabled(draft, key);
          option.textContent = scenes[key] + (enabled ? '' : ' · Off');
        }
        const group = draft.lines[scene.value];
        const next = statusIdeasByScene[scene.value].find(line => !group.includes(line));
        const picker = field('statusPick');
        picker.disabled = !next || group.length >= 10;
        for (const option of picker.options) {
          if (option.value) option.disabled = group.includes(option.value);
        }
        ideas.disabled = !undo && (!next || group.length >= 10);
        ideas.querySelector('span').textContent = undo ? 'Undo idea' : 'Add idea';
        ideas.dataset.tooltip = undo ? 'Remove the last suggestion' : group.length >= 10 ? '10 lines already' : next || 'All ideas added';
        editorValidity(save, field('statusError'), error);
        preview();
        return draft;
      }
      function preview() {
        const index = lines.value.slice(0, lines.selectionStart).split('\n').length - 1;
        const line = lines.value.split('\n')[index].trim();
        field('statusPreview').textContent = statusSample(line, scene.value, {
          minimumVoice: Number(field('status-minimumVoice').value),
          messagesPerMinute: Number(field('status-messagesPerMinute').value)
        }) || 'Type a status below';
        field('statusCounter').textContent = `Line ${index + 1} · ${line.length}/128`;
      }
      function selectScene() {
        undo = null;
        field('statusPick').innerHTML = '<option value="">Choose a line to add…</option>' + statusIdeasByScene[scene.value]
          .map(line => `<option value="${escapeHTML(line)}">${escapeHTML(line)}</option>`).join('');
        lines.value = drafts[scene.value];
        lines.setSelectionRange(0, 0);
        update();
      }
      scene.onchange = selectScene;
      lines.oninput = () => { undo = null; drafts[scene.value] = lines.value; update(); };
      lines.onkeyup = lines.onclick = lines.onselect = preview;
      for (const [key, number] of triggers) {
        field('status-' + key).onchange = field('status-' + number).oninput = update;
      }
      for (const button of document.querySelectorAll('#modalBody [data-status-token]')) button.onclick = () => {
        lines.setRangeText(`{${button.dataset.statusToken}}`, lines.selectionStart, lines.selectionEnd, 'end');
        lines.focus();
        lines.oninput();
      };
      function addIdea(line) {
        const group = split(lines.value);
        if (!line || group.includes(line) || group.length >= 10) return;
        undo = { value: lines.value, start: lines.selectionStart, end: lines.selectionEnd };
        const prefix = lines.value.trimEnd();
        lines.value = drafts[scene.value] = prefix ? prefix + '\n' + line : line;
        lines.setSelectionRange(lines.value.length, lines.value.length);
        lines.scrollTop = lines.scrollHeight;
        update();
      }
      field('statusPick').onchange = event => {
        const choice = event.currentTarget;
        addIdea(choice.value);
        choice.value = '';
      };
      ideas.onclick = () => {
        if (undo) {
          lines.value = drafts[scene.value] = undo.value;
          lines.setSelectionRange(undo.start, undo.end);
          undo = null;
          update();
        } else {
          const group = split(lines.value);
          addIdea(statusIdeasByScene[scene.value].find(line => !group.includes(line)));
        }
      };
      save.onclick = () => {
        const discordStatus = update();
        commitEditor(save, async () => {
          await postJSON('/api/config', { discordStatus });
          if (session === currentUser && dashboardConfig) dashboardConfig.discordStatus = discordStatus;
        }, () => {
          if (session !== currentUser) return;
          if (!fromProfile) return refreshSettingsData('Discord status', loadConfig);
          if (currentView === 'botprofile') renderBotProfile();
          return refreshBotProfile();
        });
      };
      selectScene();
      if (suggestion) addIdea(suggestion);
      refreshIcons();
    }

    return { renderBotProfile, openDiscordStatus };
})();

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

    let updateTimer = null;
    let updateRead = 0;
    SwiftBotLifecycle.registerView('settings', {
      activate() {
        if (statusWatch) followBotStatus(statusWatch);
      },
      deactivate() {
        statusWatch?.request?.abort();
        updateRead++;
        updateTimer = null;
        updatesData = null;
      }
    });

    function updatesGroupHTML(group, switchRow) {
      if (!updatesData || updatesData.loading) return group('Software updates', '<div class="ub-row"><div class="ub-row-text"><div class="ub-row-desc">Loading…</div></div></div>');
      const u = updatesData;
      if (u.readFailed) {
        return group('Software updates', '<div class="ub-row"><div class="ub-row-text">Couldn’t refresh update status.</div><button id="updRetry" class="secondary-action" type="button">Retry</button></div>');
      }
      if (!u.configured) {
        return group('Software updates', '<div class="ub-row"><div class="ub-row-text"><div class="ub-row-desc">Updates aren’t available from the Web UI on this Mac yet. Open SwiftBot on the Mac once.</div></div></div>');
      }
      let title, desc, action;
      if (u.readyToInstall) {
        title = `Version ${u.availableVersion || ''} is ready to install`;
        desc = 'SwiftBot restarts to install it. The bot is offline for about a minute.';
        action = '<button id="updInstall" class="primary-action" type="button"><i class="lucide" data-lucide="download"></i> Install and restart</button>';
      } else if (u.availableVersion) {
        title = `Version ${u.availableVersion} is available`;
        desc = u.unattended && u.automaticChecks && u.isChecking
          ? 'Downloading. SwiftBot will restart automatically to install the update.'
          : 'Open SwiftBot on the Mac to review the update.';
        action = '';
      } else {
        title = u.isChecking ? 'Checking for updates…' : u.lastError ? 'Update failed' : u.lastCheckedAt ? 'SwiftBot is up to date' : 'Check for updates';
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
        ${switchRow('updUnattended', 'Unattended updates', 'Download updates and restart SwiftBot automatically. The bot goes offline briefly.', u.unattended, u.automaticChecks ? '' : 'disabled')}
        <div class="ub-row">
          <div class="ub-row-text"><div class="ub-row-title">Installed</div></div>
          <span class="ub-row-value">${escapeHTML(`${u.version}${u.build ? ` (${u.build})` : ''}${u.channel === 'beta' ? ' · Beta' : ''}`)}</span>
        </div>`);
    }

    // Keep following a long download, even if it began before Settings opened.
    // A failed status read must never replay a check or an installation.
    async function refreshUpdateStatus() {
      if (currentView !== 'settings') return;
      const read = ++updateRead;
      try {
        const data = await SwiftBotAPI.getJSON('/api/updates', { timeoutMs: 6000 });
        if (read !== updateRead) return;
        updatesData = data;
      } catch {
        if (read !== updateRead) return;
        if (updatesData?.availableVersion && updatesData.unattended && updatesData.automaticChecks && updatesData.isChecking) {
          waitForRelaunch(updatesData.build);
          return;
        }
        updatesData = { readFailed: true };
      }
      renderSettingsView();
    }

    function waitForRelaunch(build, attempts = 60) {
      SwiftBotLifecycle.setViewTimeout('settings', async () => {
        try {
          const data = await SwiftBotAPI.getJSON('/api/updates', { timeoutMs: 4000 });
          if (currentView !== 'settings') return;
          if (data.build && data.build !== build) { window.location.reload(); return; }
          if (data.lastError) { updatesData = data; renderSettingsView(); return; }
        } catch { /* still restarting */ }
        if (currentView !== 'settings') return;
        if (attempts > 1) waitForRelaunch(build, attempts - 1);
        else {
          updatesData = { readFailed: true };
          renderSettingsView();
          setMessage('SwiftBot hasn’t restarted with the new version yet. Check the Mac.', 'error');
        }
      }, 3000);
    }

    function bindUpdatesGroup(panels) {
      if (currentView !== 'settings') return;
      if (!updatesData) {
        updatesData = { loading: true };
        refreshUpdateStatus();
        return;
      }
      panels.querySelector('#updRetry')?.addEventListener('click', refreshUpdateStatus);
      if (updatesData.isChecking && !updatesData.readyToInstall && !updateTimer) {
        updateTimer = SwiftBotLifecycle.setViewTimeout('settings', () => {
          updateTimer = null;
          refreshUpdateStatus();
        }, 2500);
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
      panels.querySelector('#updCheck')?.addEventListener('click', async e => {
        const button = e.currentTarget;
        button.disabled = true;
        if (await post('/api/updates/check', {}, 'Couldn’t check for updates.')) {
          if (currentView === 'settings') await refreshUpdateStatus();
        } else button.disabled = false;
      });
      panels.querySelector('#updInstall')?.addEventListener('click', async e => {
        const button = e.currentTarget;
        const build = updatesData.build;
        if (!(await confirmDialog({
          title: `Install version ${updatesData.availableVersion || ''} now?`,
          message: 'SwiftBot quits, updates and reopens. The bot is offline for about a minute, and this page reloads when it’s back.',
          confirmLabel: 'Install'
        }))) return;
        button.disabled = true;
        if (await post('/api/updates/install', {}, 'Couldn’t start the install.')) {
          if (currentView !== 'settings') return;
          setMessage('Installing the update. This page reloads when SwiftBot is back.', 'success');
          waitForRelaunch(build);
        } else button.disabled = false;
      });
      const toggle = (id, key) => panels.querySelector(id)?.addEventListener('change', async (e) => {
        const input = e.currentTarget;
        await saveSwitch(input, () => postJSON('/api/updates/settings', { [key]: input.checked }), refreshUpdateStatus);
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
            ${linkRow('integrations', 'plug', 'Integrations', 'Companion apps and expression providers')}
            ${linkRow('swiftmesh', 'network', 'SwiftMesh · High Availability', (meshSummary || 'Standalone').replace(/\bLeader\b/g, 'Primary').replace(/\bFail Over\b/g, 'Standby'))}
            ${linkRow('wikibridge', 'scan-search', 'Lookup', cfg.wikiBridge.enabled ? `On · ${cfg.wikiBridge.enabledSources} of ${cfg.wikiBridge.totalSources} sources` : 'Off')}
            ${linkRow('patchy', 'wrench', 'Patchy', cfg.patchy.monitoringEnabled ? `On · ${cfg.patchy.enabledTargets} of ${cfg.patchy.totalTargets} targets` : 'Off')}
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
            ${infoRow('Connection', dashboardStatus.gatewayProgress || dashboardStatus.botStatus || 'Unknown')}
            ${infoRow('Session age', dashboardStatus.uptimeText || '')}
            ${infoRow('Connected to', `${dashboardStatus.connectedServerCount} ${dashboardStatus.connectedServerCount === 1 ? 'server' : 'servers'}${dashboardStatus.botUsername ? ` as ${dashboardStatus.botUsername}` : ''}`)}
          `)}
          <p class="ub-help settings-host-note"><i class="lucide" data-lucide="laptop"></i> The bot token, Web UI sign-in and recording folders are managed in the SwiftBot app on ${escapeHTML(general.hostName || 'the Mac running SwiftBot')}.</p>
        </div>
      `;

      panels.querySelector('#setAutoStart')?.addEventListener('change', e => saveConfigSwitch(e.currentTarget, { autoStart: e.target.checked }));
      panels.querySelector('#setCmdEnabled')?.addEventListener('change', e => saveConfigSwitch(e.currentTarget, { commandsEnabled: e.target.checked, slashCommandsEnabled: e.target.checked }));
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
    // switches, and Test conversation / Memory rows that open dialogs. The features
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
        ${linkRow('setAITry', 'Test conversation', 'Try a question privately and check the facts SwiftBot used.', '')}
        ${linkRow('setAIMemory', 'Memory', 'Recent messages kept so replies follow the conversation.', memory.totalMessages ? `${memory.totalMessages.toLocaleString()} messages · ${conversations.length} ${conversations.length === 1 ? 'conversation' : 'conversations'}` : 'Empty')}
      `);
    }

    function bindAISettings(panels) {
      panels.querySelector('#setAllowDMs')?.addEventListener('change', e => saveConfigSwitch(e.currentTarget, { allowDMs: e.target.checked }));
      panels.querySelector('#setAIMentions')?.addEventListener('change', e => saveConfigSwitch(e.currentTarget, { useAIInGuildChannels: e.target.checked }));
      panels.querySelector('#setAIDMs')?.addEventListener('change', e => saveConfigSwitch(e.currentTarget, { localAIDMReplyEnabled: e.target.checked }));
      panels.querySelector('#setAIActivity')?.addEventListener('change', e => saveConfigSwitch(e.currentTarget, { aiActivityAnswersEnabled: e.target.checked }));
      panels.querySelector('#setAITry')?.addEventListener('click', openAITestConversation);
      panels.querySelector('#setAIMemory')?.addEventListener('click', openAIMemory);
      if (!aiBotsData) loadAIBots().then(() => { if (currentView === 'settings') renderSettingsView(); }).catch(() => {});
    }

    function openAITestConversation() {
      const data = aiBotsData;
      if (!data) return;
      const someone = (dashboardConfig?.userTimezones?.members || []).find(m => m.name)?.name?.split(' ')[0] || 'Sam';
      const suggestions = data.activityAnswersEnabled
        ? [`When is ${someone} usually on?`, 'When is the server busiest?', 'How much have I been in voice?']
        : ['What can you do?', 'How do I create a poll?'];

      showModal('Test conversation', data.online ? `
        <div class="automation-editor-section">
          <div class="ub-help">Nothing is posted to Discord or saved to memory. ${data.activityAnswersEnabled ? 'Activity answers can use records from connected servers.' : 'Member activity is off.'}</div>
          <div id="aiTryOutput" class="ai-try-output hidden" role="log" aria-label="Conversation"></div>
          <form id="aiTryForm" class="ai-try">
            <input id="aiTryInput" class="field-input" type="text" maxlength="1000" aria-label="Message" placeholder="Ask SwiftBot a question…" autocomplete="off">
            <button id="aiTrySend" class="primary-action" type="submit"><i class="lucide" data-lucide="send"></i> Send</button>
          </form>
          <div class="ai-try-suggestions">${suggestions.map(q => `<button class="mini-btn" type="button" data-try="${escapeHTML(q)}">${escapeHTML(q)}</button>`).join('')}</div>
          <div id="aiTryError" class="inline-result hidden" role="alert"></div>
        </div>
      ` : '<div class="placeholder">Apple Intelligence is offline on this Mac.</div>', `
        ${data.online ? '<button id="aiTryClear" class="tertiary-action" type="button" disabled>Clear</button>' : ''}
        <button class="secondary-action" type="button" data-action="hideModal">Done</button>
      `);
      if (!data.online) return;
      const form = document.getElementById('aiTryForm');
      const input = document.getElementById('aiTryInput');
      const send = document.getElementById('aiTrySend');
      const output = document.getElementById('aiTryOutput');
      const clear = document.getElementById('aiTryClear');
      const error = document.getElementById('aiTryError');
      const chips = document.querySelectorAll('#modalBody [data-try]');
      const dialogue = [];
      function renderDialogue(pending = '') {
        const busy = Boolean(pending);
        send.disabled = input.disabled = busy;
        clear.disabled = busy || !dialogue.length;
        chips.forEach(chip => { chip.disabled = busy; });
        output.classList.toggle('hidden', !dialogue.length && !busy);
        output.innerHTML = dialogue.map(turn => `
          <div class="ai-try-bubble ${turn.role === 'user' ? 'is-you' : 'is-bot'}">${escapeHTML(turn.content)}</div>${turn.activityContext ? `
          <details class="ai-try-context"><summary>Verified activity context</summary><pre>${escapeHTML(turn.activityContext)}</pre></details>` : ''}`).join('')
          + (busy ? `<div class="ai-try-bubble is-you">${escapeHTML(pending)}</div><div class="ai-try-bubble is-bot is-thinking">Thinking…</div>` : '');
        output.scrollTop = output.scrollHeight;
      }
      chips.forEach(chip => chip.addEventListener('click', () => {
        input.value = chip.dataset.try;
        form.requestSubmit();
      }));
      form.addEventListener('submit', async event => {
        event.preventDefault();
        const message = input.value.trim();
        if (!message || send.disabled) return;
        const history = dialogue.slice(-8).map(({ role, content }) => ({ role, content: Array.from(content).slice(0, 1000).join('') }));
        while (history.reduce((n, turn) => n + turn.content.length, 0) > 6000) history.splice(0, 2);
        error.classList.add('hidden');
        input.value = '';
        renderDialogue(message);
        try {
          const result = await postJSON('/api/aibots/try', { message, history });
          if (!form.isConnected) return;
          if (!result?.reply) throw new Error('Missing reply');
          dialogue.push({ role: 'user', content: message }, { role: 'assistant', content: result.reply, activityContext: result.activityContext });
        } catch {
          if (!form.isConnected) return;
          input.value = message;
          error.textContent = 'No reply came back. Try again or rephrase the question.';
          error.classList.remove('hidden');
        } finally {
          if (form.isConnected) { renderDialogue(); input.focus(); }
        }
      });
      clear.addEventListener('click', () => {
        dialogue.length = 0;
        error.classList.add('hidden');
        renderDialogue();
        input.focus();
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

// Integrations has its own read lifecycle. Keep it in the existing settings
// script so a cold Overview needs neither another script nor a provider read.
const enterIntegrations = (() => {
  const panels = document.getElementById('integrationsPanels');
  const refresh = document.getElementById('refreshIntegrations');
  let readController;
  let monitorHighlighter = false;

  SwiftBotLifecycle.registerView('integrations', {
    activate() {
      // Read SwiftBot's cached status only. Its monitor owns the Highlighter requests.
      SwiftBotLifecycle.setViewInterval('integrations', () => {
        if (monitorHighlighter && !document.hidden && !refresh.disabled && !document.querySelector('#modalOverlay.active')) load();
      }, 15000);
    },
    deactivate() {
      monitorHighlighter = false;
      readController?.abort();
      panels.replaceChildren();
    }
  });

  function load() {
    if (currentView !== 'integrations') return;
    return readWithNotice('integrationsPanels', 'integrations', async () => {
      readController?.abort();
      const controller = readController = new AbortController();
      refresh.disabled = true;
      try {
        const data = await SwiftBotAPI.getJSON('/api/integrations', { signal: controller.signal, timeoutMs: 12000 });
        if (!controller.signal.aborted) render(data);
      } catch (error) {
        if (controller.signal.aborted) error.stale = true;
        throw error;
      } finally {
        if (controller === readController) refresh.disabled = false;
      }
    }, { hasData: () => !!panels.childElementCount }).catch(() => false);
  }

  function render(data) {
    const { highlighter: h, swiftMiner, providers, issues } = data;
    const group = (title, rows) => `<section class="ub-group">
      <div class="ub-group-head"><h2>${title} · ${rows.length}</h2></div>
      <div class="ub-group-card glass">${rows.join('')}</div></section>`;
    const open = new Set([...panels.querySelectorAll('details[open]')].map(item => item.dataset.integration));
    const focus = panels.contains(document.activeElement) ? document.activeElement.id : null;
    const gear = '<i class="lucide" data-lucide="settings" aria-hidden="true"></i>';
    const details = (id, title, text) => `<details data-integration="${escapeHTML(id)}"${open.has(id) ? ' open' : ''}>
      <summary id="integration-${escapeHTML(id)}" class="icon-btn" tabindex="0"
        aria-label="${escapeHTML(title)} details" data-tooltip="Details">${gear}</summary>
      <div class="ub-row-desc">${escapeHTML(text)}</div>
    </details>`;
    const row = (icon, title, description, badge, action, notes = []) => `<div class="ub-row">
      ${icon ? `<span class="ub-row-icon"><i class="lucide" data-lucide="${icon}"></i></span>`
        : `<span class="ub-row-icon" data-companion="${escapeHTML(title)}" aria-hidden="true"></span>`}
      <div class="ub-row-text"><div class="ub-row-title">${escapeHTML(title)}</div>
        ${[description, ...notes].filter(Boolean).map(line => `<div class="ub-row-desc">${escapeHTML(line)}</div>`).join('')}</div>
      ${action}${badge}</div>`;
    const status = (configured, enabled, connected) => {
      if (!configured) return operationalStatusBadge('not_configured');
      if (!enabled) return operationalStatusBadge('disabled');
      if (connected == null) return operationalStatusBadge('unknown', 'Enabled');
      return connected ? operationalStatusBadge('healthy', 'Connected') : operationalStatusBadge('failed');
    };
    const observed = (label, date) => date ? label + ' · ' + formatShortDateTime(date) : '';
    const features = [h.announcing && 'Reel announcements', h.quotes && 'Quote export', h.syncReplies && 'Reply sync, coaching and commands'].filter(Boolean);
    monitorHighlighter = !!(h.guildID && h.channelID && features.length);
    const summary = monitorHighlighter && !data.connected ? features.join(' · ') : '';
    const lastSync = observed(issues.length ? 'Last successful reply sync' : 'Last sync', data.lastReplySync);
    const highlighter = row(null, 'Highlighter', summary,
      issues.length ? operationalStatusBadge('degraded') : status(h.guildID && h.channelID, features.length, data.connected),
      `<button id="configureHighlighter" class="icon-btn" type="button" aria-label="Highlighter settings"
        aria-haspopup="dialog" data-tooltip="Settings">${gear}</button>`, [lastSync, ...issues]);
    const relay = !swiftMiner.paired ? 'In SwiftMiner, open Integrations and choose Pair with SwiftBot.'
      : swiftMiner.enabled ? 'Paired. This Mac relays events while it controls Discord. Choose which notifications to send in SwiftMiner.'
      : 'Paired. To resume notifications, open Integrations in SwiftBot on this Mac and enable the SwiftMiner relay.';
    const miner = row(null, 'SwiftMiner', swiftMiner.paired ? observed('Last contact', data.lastMinerContact) : 'Managed on Mac',
      status(swiftMiner.paired, swiftMiner.enabled, true), details('swiftminer', 'SwiftMiner', relay));
    const sources = providers.map(p => {
      const sound = p.id === 'myinstants';
      const title = sound ? 'MyInstants' : p.name;
      const icon = sound || p.id === 'emojigg' ? null : 'plug';
      const check = !p.configured ? 'Setup is incomplete.' : !p.enabled ? 'Discovery is off.'
        : p.connected == null ? 'Discovery is on. No connection check yet.'
        : p.connected ? 'The last connection check succeeded.' : 'The last connection check failed.';
      const guidance = p.configured && p.enabled ? 'run Test Connection' : 'set up discovery';
      const description = sound ? 'Soundboard clips' : 'Custom emoji';
      return row(icon, title, '',
        status(p.configured, p.enabled, p.connected), details(p.id, title,
          `${description}. Managed on Mac. ${check} In SwiftBot on this Mac, open Integrations, then ${title} to ${guidance}.`));
    });
    panels.innerHTML = group('Companion Apps', [highlighter, miner]) + group('Expression Providers', sources);
    panels.querySelector('#configureHighlighter').onclick = () => edit(data);
    if (focus) document.getElementById(focus)?.focus({ preventScroll: true });
    refreshIcons();
  }

  function edit({ highlighter: current, connection: currentConnection, paired, servers, textChannelsByServer }) {
    const options = (items, value, prompt, prefix = '') => {
      const missing = value && !items.some(item => item.id === value);
      const empty = missing ? 'Unavailable' : prompt;
      return `<option value="${escapeHTML(missing ? value : '')}">${empty}</option>` +
        items.map(item => `<option value="${escapeHTML(item.id)}" ${item.id === value ? 'selected' : ''}>${prefix}${escapeHTML(item.name)}</option>`).join('');
    };
    const channels = guild => textChannelsByServer[guild] || [];
    const channelSelect = (guild, value) => `<select id="hlChannel" class="field-select" data-channel-picker aria-label="Text channel"
      ${channels(guild).length ? '' : 'disabled'}>${options(channels(guild), value, 'Choose a channel', '#')}</select>`;
    const toggle = (key, label, detail = '', indented = false) => editorToggle('hl-' + key, current[key], label, detail, { indented });
    const controls = paired ? editorSection('activity', 'Paired Highlighter', `
      <div id="hlActions">
        <button type="button" class="secondary-action" data-hl="status">Check status</button>
        <button type="button" class="secondary-action" data-hl="scan">Scan folders</button>
        <button type="button" class="secondary-action" data-hl="reel">Build reel</button>
      </div><div id="hlResult" class="ub-row-desc" role="status"></div>`) : '';
    showModal('Configure Highlighter', [
      editorSection('hash', 'Discord destination',
        editorRow('Server', `<select id="hlServer" class="field-select">${options(servers, current.guildID, 'Choose a server')}</select>`, 'hlServer') +
        editorRow('Text channel', `<div id="hlChannelHost">${channelSelect(current.guildID, current.channelID)}</div>`, 'hlChannel')),
      editorSection('clapperboard', 'Reels and quotes',
        toggle('announcing', 'Announce new reels and montages') +
        editorRow('Reel server address', `<input class="field-input" type="url" id="hlJobs" spellcheck="false" value="${escapeHTML(currentConnection.server)}" aria-describedby="hlJobsHint">`, 'hlJobs') +
        '<div class="ub-row-desc" id="hlJobsHint">Use HTTP with a private IPv4 address and port, such as http://127.0.0.1:8797 on the bot’s Mac.</div>' +
        '<button class="secondary-action" type="button" data-hl="check">Check Highlighter</button><div id="hlCheck" class="ub-row-desc" role="status"></div>' +
        toggle('quotes', 'Allow administrators to export quotes') +
        toggle('credit', 'Include author display names in exports', '', true)),
      editorSection('messages-square', 'Reply sync and commands',
        editorRow('Reply address', `<input class="field-input" type="url" id="hlReply" spellcheck="false" value="${escapeHTML(currentConnection.replyServer)}" aria-describedby="hlReplyHint">`, 'hlReply') +
        '<div class="ub-row-desc" id="hlReplyHint">Use HTTPS on another Mac or http://127.0.0.1:8797 on the bot’s Mac.</div>' +
        editorRow('Pairing key', '<input class="field-input" type="password" autocomplete="new-password" id="hlKey" aria-describedby="hlPairing">', 'hlKey') +
        '<div class="ub-row-desc" id="hlPairing" role="status"></div>' +
        toggle('syncReplies', 'Sync direct replies', 'Gives administrators in the paired server /highlighter for coaching and reels.') +
        toggle('nearbyReplies', 'Suggest nearby messages', 'Include chat from the three minutes after a post.', true) +
        toggle('replyCredit', 'Include Discord names and avatars', '', true)),
      controls
    ].join(''), `<button type="button" class="secondary-action" data-action="hideModal">Cancel</button>
      <button type="button" class="primary-action" id="saveHighlighter">Save</button>`,
    { wide: true, subtitle: 'Choose the Discord channel where Highlighter posts its reels.' });
    const field = id => document.getElementById(id);
    const server = field('hlServer');
    const host = field('hlChannelHost');
    const save = field('saveHighlighter');
    const buttons = [...document.querySelectorAll('#modalBody [data-hl]')];
    const sync = field('hl-syncReplies');
    const jobs = field('hlJobs');
    const reply = field('hlReply');
    const key = field('hlKey');
    let checked = false;
    modalDismissHandler = () => {
      key.value = '';
      if (checked) load();
    };
    const connection = () => ({ server: jobs.value.trim(), replyServer: reply.value.trim() });
    let wantsSync = current.syncReplies;
    sync.addEventListener('change', () => { wantsSync = sync.checked; });
    const endpoint = '/api/integrations/highlighter';
    let pending = false;
    function update() {
      const channel = field('hlChannel').value;
      const changed = server.value !== current.guildID || channel !== current.channelID;
      const samePair = paired && !changed && reply.value.trim() === currentConnection.replyServer;
      const replacing = !!key.value.trim();
      sync.disabled = !samePair && !replacing;
      sync.checked = !sync.disabled && wantsSync;
      field('hlPairing').textContent = replacing ? 'Save to pair this address and channel. The key is stored in Keychain.'
        : samePair ? 'Paired. Leave blank to keep the saved key.'
        : 'Enter a key from Publishing in Highlighter to enable reply sync for this address and channel.' +
          (wantsSync ? ' Saving without a key turns off sync.' : '');
      field('hl-credit').disabled = !field('hl-quotes').checked;
      field('hl-nearbyReplies').disabled = field('hl-replyCredit').disabled = sync.disabled || !sync.checked;
      buttons.forEach(button => button.disabled = pending || (button.dataset.hl === 'check'
        ? !jobs.value.trim() : !samePair || replacing));
      const active = field('hl-announcing').checked || field('hl-quotes').checked || (!sync.disabled && sync.checked);
      save.disabled = pending || ((active || changed || replacing) && !channels(server.value).some(c => c.id === channel));
    }
    server.onchange = () => {
      host.innerHTML = channelSelect(server.value, server.value === current.guildID ? current.channelID : '');
      update();
    };
    jobs.oninput = () => { field('hlCheck').textContent = ''; update(); };
    reply.oninput = key.oninput = update;
    host.onchange = sync.onchange = field('hl-quotes').onchange = field('hl-announcing').onchange = update;
    save.onclick = () => {
      const settings = { guildID: server.value, channelID: field('hlChannel').value };
      for (const key of ['announcing', 'quotes', 'credit', 'syncReplies', 'nearbyReplies', 'replyCredit']) {
        settings[key] = field('hl-' + key).checked;
      }
      if (sync.disabled) settings.syncReplies = false;
      const payload = { action: 'save', current, settings, currentConnection, connection: connection() };
      if (key.value.trim()) payload.replyKey = key.value.trim();
      commitEditor(save, async () => {
        await postJSON(endpoint, payload);
        checked = false;
        key.value = '';
      }, load);
    };
    for (const button of buttons) button.onclick = async () => {
      const action = button.dataset.hl;
      const checking = action === 'check';
      if (!checking && action !== 'status' && !await confirmDialog(action === 'scan'
        ? { title: 'Scan Highlighter folders?', message: 'Highlighter will scan its watched folders now.', confirmLabel: 'Scan folders' }
        : { title: 'Build a reel?', message: 'Queue a reel for the latest completed session. This does not upload it.', confirmLabel: 'Build reel' })) return;
      if (!button.isConnected || button.disabled) return;
      const result = field(checking ? 'hlCheck' : 'hlResult');
      const payload = { action, current, currentConnection };
      if (checking) {
        payload.connection = connection();
        jobs.readOnly = true;
      }
      pending = true;
      update();
      result.textContent = 'Waiting for Highlighter…';
      try {
        const response = await postJSON(endpoint, payload);
        if (action === 'status' || (checking && payload.connection.server === currentConnection.server)) checked = true;
        result.textContent = response.message;
      } catch (error) {
        result.textContent = requestErrorText(error, checking ? 'Check the address and trusted network access.' : 'Check Highlighter’s Activity page before trying again.');
      } finally {
        pending = false;
        jobs.readOnly = false;
        if (button.isConnected) update();
      }
    };
    update();
    refreshIcons();
  }

  refresh.onclick = load;
  return load;
})();
