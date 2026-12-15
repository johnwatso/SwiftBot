// Command catalogue, switches and Music Link Watch.
    let commandsCatalog = null;

    function loadCommandsCatalog() {
      return readWithNotice('commandsCatalog', 'commands', async () => {
        commandsCatalog = await SwiftBotAPI.getJSON('/api/commands', { channel: 'commands' });
        return commandsCatalog;
      }, { hasData: () => !!commandsCatalog, rerender: () => { if (currentView === 'commands') renderCommandsView(); } });
    }

    // Web icons per command; categories come from SlashCommandGroup in Swift.
    const COMMAND_ICONS = {
      help: 'circle-help', ping: 'radio', roll: 'dices', '8ball': 'circle-dot', poll: 'chart-bar', userinfo: 'circle-user',
      cluster: 'network', debug: 'stethoscope', notifystatus: 'bell-ring', setchannel: 'hash', ignorechannel: 'volume-x',
      weekly: 'calendar-clock', image: 'image', music: 'music', playlist: 'list-music', miner: 'pickaxe', compare: 'columns-2',
      meta: 'crown', steam: 'gamepad-2', timestamp: 'clock', announce: 'megaphone', randomteams: 'users', rewind: 'history',
      sweep: 'layers', replay: 'clapperboard'
    };
    const COMMAND_GROUPS = [
      ['General', '#0a84ff', 'settings-2'],
      ['Utilities & AI', '#bf5af2', 'wand-sparkles'],
      ['Moderation', '#ff9f0a', 'shield-half'],
      ['Infrastructure', '#64d2ff', 'server'],
      ['Gaming', '#30d158', 'gamepad-2']
    ];
    let commandsSearchText = '';

    // "/roll notation:<value>" → name plus option chips (required solid, optional dashed).
    function commandOptionChips(usage) {
      return String(usage || '').split(' ').slice(1).filter(Boolean).map(part => {
        const optional = part.startsWith('[');
        const name = part.replace(/^\[|\]$/g, '').replace(/:<value>$/, '');
        return `<span class="cmd-opt${optional ? ' is-optional' : ''}" title="${optional ? 'Optional' : 'Required'}">${escapeHTML(name)}</span>`;
      }).join('');
    }

    function renderCommandsView() {
      if (!commandsCatalog) return;
      const top = document.getElementById('commandsTop');
      const settings = document.getElementById('commandsSettings');
      const catalog = document.getElementById('commandsCatalog');
      if (!top || !settings || !catalog) return;

      const items = commandsCatalog.items || [];
      const on = items.filter(i => i.enabled).length;
      // Every command is a slash command now, so the old "slash commands"
      // setting is folded into the one switch: on only when both are on.
      const master = !!commandsCatalog.commandsEnabled && !!commandsCatalog.slashCommandsEnabled;
      const watch = commandsCatalog.musicLinkWatch || {};
      const watchCount = (watch.channelIDs || []).length;
      const watchText = watch.isEnabled ? `${watchCount} ${watchCount === 1 ? 'channel' : 'channels'}` : 'Off';

      top.innerHTML = [
        ubStatusCell(master ? `${on} of ${items.length} on` : 'Commands off', master ? 'Registered with Discord' : 'Nothing shows in Discord’s / menu', master ? (on ? 'healthy' : 'warning') : 'critical')
      ].join('');

      const toggle = settings.querySelector('#cmdMaster');
      if (!toggle) {
        settings.innerHTML = `
          <section class="ub-group">
            <div class="ub-group-head"><h2>Settings</h2></div>
            <div class="ub-group-card glass">
              ${switchRow('cmdMaster', 'Commands', 'Turn off to remove every command from Discord’s / menu.', master)}
            </div>
          </section>`;
        settings.querySelector('#cmdMaster')?.addEventListener('change', (e) => saveConfigSwitch(e.currentTarget, { commandsEnabled: e.target.checked, slashCommandsEnabled: e.target.checked }));
      } else if (!toggle.disabled) {
        // Searching and navigating must not replace a save in flight.
        toggle.checked = master;
      }
      const search = commandsSearchText.trim().toLowerCase();
      const matches = items.filter(item => !search
        || item.name.toLowerCase().includes(search)
        || (item.description || '').toLowerCase().includes(search)
        || (item.aliases || []).some(a => a.toLowerCase().includes(search)));
      const knownGroups = COMMAND_GROUPS.map(g => g[0]);
      const groups = [...COMMAND_GROUPS, ...[...new Set(matches.map(i => i.category))].filter(c => !knownGroups.includes(c)).map(c => [c, '#8e8e93', 'terminal'])]
        .map(([name, color, icon]) => ({ name, color, icon, items: matches.filter(i => i.category === name).sort((a, b) => a.name.localeCompare(b.name)) }))
        .filter(g => g.items.length);

      // The watcher's settings sit on the /music row: beside the switch on
      // wide screens, under the description on phones.
      const musicLink = (placement) => `
        <button class="cmd-row-link music-watch-link ${placement}" type="button" ${master ? '' : 'disabled'} title="Reply to song links posted in chosen channels">
          ${watch.isEnabled ? `Link watcher · ${escapeHTML(watchText)}` : 'Link watcher off'}<i class="lucide" data-lucide="chevron-right"></i>
        </button>`;
      const row = (item, group) => `
        <div class="ub-item${item.enabled ? '' : ' is-off'}">
          <div class="ub-item-main cmd-item">
            <span class="ub-item-icon" style="--brand:${group.color};"><i class="lucide" data-lucide="${COMMAND_ICONS[item.name] || group.icon}"></i></span>
            <span class="ub-item-text">
              <span class="ub-item-title"><span class="cmd-name">${item.surface === 'prefix' ? '!' : '/'}${escapeHTML(item.name)}</span>${commandOptionChips(item.usage)}${item.adminOnly ? '<span class="badge">Admin</span>' : ''}</span>
              <span class="ub-item-sub">${escapeHTML(item.description || '')}${item.aliases?.length ? ` · also ${escapeHTML(item.aliases.join(', '))}` : ''}</span>
              ${item.name === 'music' ? musicLink('is-below') : ''}
            </span>
          </div>
          ${item.name === 'music' ? musicLink('is-side') : ''}
          <label class="switch" title="${item.enabled ? 'On' : 'Off'}">
            <input data-command-name="${escapeHTML(item.name)}" data-command-surface="${escapeHTML(String(item.surface || '').toLowerCase())}" type="checkbox" ${item.enabled ? 'checked' : ''} ${master ? '' : 'disabled'} aria-label="Enable ${escapeHTML(item.name)}">
            <span class="switch-track"><span class="switch-knob"></span></span>
          </label>
        </div>`;

      catalog.innerHTML = !items.length ? `
          <div class="ub-empty glass">
            <div class="ub-empty-title">No commands available</div>
            <div class="ub-empty-sub">Commands appear once the bot registers them with Discord.</div>
          </div>`
        : !groups.length ? `
          <div class="ub-empty glass">
            <div class="ub-empty-title">No commands match “${escapeHTML(commandsSearchText.trim())}”</div>
            <div class="ub-empty-sub">Try a command name or part of its description.</div>
          </div>`
        : `<div class="cmd-groups${master ? '' : ' is-dimmed'}">${groups.map(group => {
            const groupOn = group.items.filter(i => i.enabled).length;
            const countText = groupOn === group.items.length ? String(group.items.length) : `${groupOn} of ${group.items.length} on`;
            return `
              <section class="ub-group">
                <div class="ub-group-head">
                  <h2>${escapeHTML(group.name)} · ${countText}</h2>
                </div>
                <div class="ub-list glass">${group.items.map(item => row(item, group)).join('')}</div>
              </section>`;
          }).join('')}</div>`;
      catalog.querySelectorAll('.music-watch-link').forEach(btn => btn.addEventListener('click', openMusicLinkWatchEditor));
      catalog.querySelectorAll('input[data-command-name]').forEach((input) => {
        input.addEventListener('change', () => {
          const patch = { name: input.dataset.commandName, surface: input.dataset.commandSurface, enabled: input.checked };
          saveSwitch(input, () => postJSON('/api/commands/toggle', patch), () => {
            Promise.allSettled([loadOverview(), loadWikiBridge()]);
            return loadCommandsCatalog();
          });
        });
      });

      const searchInput = document.getElementById('commandsSearch');
      if (searchInput && !searchInput.dataset.bound) {
        searchInput.dataset.bound = 'true';
        searchInput.addEventListener('input', () => { commandsSearchText = searchInput.value; renderCommandsView(); });
      }
      refreshIcons();
    }

    // Opened from the /music command row.
    function openMusicLinkWatchEditor() {
      const watcher = commandsCatalog?.musicLinkWatch;
      if (!watcher) return;
      const selected = new Set(watcher.channelIDs || []);
      const servers = (watcher.servers || []).filter(server => (watcher.textChannelsByServer?.[server.id] || []).length);
      const channelOptions = (server) => (watcher.textChannelsByServer?.[server.id] || []).map(channel => `
        <option value="${escapeHTML(channel.id)}" ${selected.has(channel.id) ? 'selected' : ''}>#${escapeHTML(channel.name)}</option>`).join('');
      const channelPicker = `<select id="musicWatchSelect" multiple data-channel-picker aria-label="Channels to watch">${servers.length > 1
        ? servers.map(server => `<optgroup label="${escapeHTML(server.name)}">${channelOptions(server)}</optgroup>`).join('')
        : servers.map(channelOptions).join('')}</select>`;

      showModal('Music link watcher', `
        <div class="automation-editor-section">
          <label class="ac-toggle"><input id="musicWatchEnabled" type="checkbox" ${watcher.isEnabled ? 'checked' : ''}>
            <span class="ac-toggle-text"><span class="ac-toggle-title">Watch for music links</span>
            <span class="ac-toggle-desc">When someone posts a song link in a chosen channel, SwiftBot replies with Apple Music, Spotify, YouTube Music and YouTube versions, without anyone running /music. Playlists and bot messages are ignored.</span></span>
          </label>
        </div>
        <div class="automation-editor-section" id="musicWatchChannels">
          <h3><i class="lucide" data-lucide="hash"></i> Channels</h3>
          ${servers.length ? channelPicker : '<div class="ub-help">No text channels found. Connect SwiftBot to a server first.</div>'}
        </div>
        <div class="automation-editor-section">
          <h3><i class="lucide" data-lucide="eye"></i> Preview</h3>
          <form id="musicPreviewForm" class="music-preview-form">
            <input id="musicPreviewLink" class="field-input" type="url" value="${escapeHTML(musicPreviewLink)}" placeholder="Paste a song link" aria-label="Song link to preview" autocomplete="off" spellcheck="false">
            <button class="secondary-action" type="submit">Preview</button>
          </form>
          <div id="musicPreview"></div>
        </div>
      `, `
        <span id="musicWatchHint" class="modal-hint"></span>
        <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
        <button id="musicWatchSave" class="primary-action" type="button">Save</button>
      `, { wide: true });

      const validate = () => {
        const enabledInput = document.getElementById('musicWatchEnabled');
        const channelsSection = document.getElementById('musicWatchChannels');
        if (!enabledInput || !channelsSection) return;
        const enabled = enabledInput.checked;
        const count = document.getElementById('musicWatchSelect')?.selectedOptions.length || 0;
        channelsSection.classList.toggle('is-dimmed', !enabled);
        const issue = enabled && !count ? 'Pick at least one channel to watch.' : '';
        const hintEl = document.getElementById('musicWatchHint');
        const saveBtn = document.getElementById('musicWatchSave');
        if (hintEl) hintEl.textContent = issue;
        if (saveBtn) saveBtn.disabled = !!issue;
      };
      // Bind directly to the modal's own controls (never #modalBody, which is
      // reused across modals and would leak listeners into other dialogs).
      document.getElementById('musicWatchEnabled')?.addEventListener('change', validate);
      document.getElementById('musicWatchSelect')?.addEventListener('change', validate);
      validate();
      refreshIcons();
      document.getElementById('musicPreviewForm').addEventListener('submit', (event) => {
        event.preventDefault();
        const link = document.getElementById('musicPreviewLink').value.trim();
        if (!link) return;
        musicPreviewLink = link;
        loadMusicCardPreview(link);
      });
      loadMusicCardPreview(musicPreviewLink);

      document.getElementById('musicWatchSave').onclick = event => {
        const patch = {
          musicLinkWatchEnabled: document.getElementById('musicWatchEnabled').checked,
          musicLinkWatchChannelIDs: Array.from(document.getElementById('musicWatchSelect').selectedOptions, option => option.value)
        };
        commitEditor(event.currentTarget, () => postJSON('/api/config', patch), loadCommandsCatalog);
      };
    }

    // SwiftBot's reply to a shared music link, drawn the way Discord shows
    // it: a reply line, the card with full-width cover art, then buttons.
    function musicCardPreviewHTML(payload, sharedLink) {
      const embed = (payload.embeds || [])[0] || {};
      const color = typeof embed.color === 'number' ? '#' + embed.color.toString(16).padStart(6, '0') : '#1e1f22';
      // The bot escapes markdown in names (\*NSYNC); show those characters as typed.
      const markdown = (text) => discordMarkdown(String(text || '').replace(/\\([\\*_~`|>])/g, (_, c) => String.fromCharCode(0xE000 + c.charCodeAt(0))))
        .replace(/[\uE000-\uE0FF]/g, c => escapeHTML(String.fromCharCode(c.charCodeAt(0) - 0xE000)));
      const buttons = (payload.components || []).flatMap(row => row.components || [])
        .filter(button => discordSafeURL(button.url))
        .map(button => `<a class="dc-button" href="${discordSafeURL(button.url)}" target="_blank" rel="noopener noreferrer">${escapeHTML(button.label || '')}<i class="lucide" data-lucide="external-link"></i></a>`).join('');
      const now = new Date().toLocaleTimeString(undefined, { hour: 'numeric', minute: '2-digit' });
      return `
        <div class="dc-chat" aria-label="Discord preview">
          <div class="dc-reply"><span>${escapeHTML(sharedLink)}</span></div>
          <div class="dc-msg">
            <div class="dc-avatar" aria-hidden="true"><i class="lucide" data-lucide="bot"></i></div>
            <div class="ub-shrink">
              <div class="dc-name">SwiftBot <span class="dc-app">App</span> <span class="dc-time">Today at ${escapeHTML(now)}</span></div>
              <div class="dc-embed" style="--dc-accent:${color};">
                ${embed.author?.name ? `<div class="dc-embed-author">${escapeHTML(embed.author.name)}</div>` : ''}
                ${embed.title ? `<div class="dc-embed-title">${discordSafeURL(embed.url) ? `<a href="${discordSafeURL(embed.url)}" target="_blank" rel="noopener noreferrer">${escapeHTML(embed.title)}</a>` : escapeHTML(embed.title)}</div>` : ''}
                ${embed.description ? `<div class="dc-embed-desc">${markdown(embed.description)}</div>` : ''}
                ${discordSafeURL(embed.image?.url) ? `<img class="dc-embed-image" src="${discordSafeURL(embed.image.url)}" alt="" loading="lazy">` : ''}
              </div>
              ${buttons ? `<div class="dc-buttons">${buttons}</div>` : ''}
            </div>
          </div>
        </div>`;
    }

    // Reused across dialog opens so the preview doesn't search again.
    let musicPreviewLink = 'https://music.apple.com/nz/album/dawn-beyond/6787450308?i=6787450309';
    async function loadMusicCardPreview(link) {
      const node = document.getElementById('musicPreview');
      if (!node) return;
      node.innerHTML = '<div class="placeholder">Looking up the track…</div>';
      try {
        const response = await SwiftBotAPI.request(`/api/music/preview?url=${encodeURIComponent(link)}`);
        const data = await response.json().catch(() => ({}));
        if (!response.ok) throw new Error(data.message || 'Couldn’t build a preview.');
        if (!document.body.contains(node)) return;
        node.innerHTML = musicCardPreviewHTML(data, link);
        refreshIcons();
      } catch (error) {
        if (document.body.contains(node)) node.innerHTML = `<div class="placeholder">${escapeHTML(error.message || 'Couldn’t build a preview.')}</div>`;
      }
    }
