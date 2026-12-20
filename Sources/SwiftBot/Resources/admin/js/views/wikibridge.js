    let wikiBridgeData = null;

    function showWikiChannels() {
      const selected = new Set(wikiBridgeData.inlineChannelIDs || []);
      const channels = new Map((wikiBridgeData.channels || []).map(({ id, name }) => [id, name]));
      for (const id of selected) if (!channels.has(id)) channels.set(id, 'Unavailable channel · ' + id);
      const options = Array.from(channels, ([id, name]) =>
        `<option value="${escapeHTML(id)}" ${selected.has(id) ? 'selected' : ''}>${escapeHTML(name)}</option>`).join('');
      showModal('Inline wiki links', editorSection('hash', 'Text channels', `
        <div class="ub-help">Write [[Monaco]] in a selected channel for a game lookup. Use one link per message. Clear all channels to turn this off.</div>
        ${options ? `<select id="wikiInlineChannels" multiple data-channel-picker aria-label="Inline wiki channels">${options}</select>`
          : '<div class="ub-help">Connect SwiftBot to a server to choose text channels.</div>'}
      `), `
        <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
        <button class="primary-action" type="button" id="wikiInlineSave" ${options ? '' : 'disabled'}>Save</button>`);
      document.getElementById('wikiInlineSave').onclick = event => {
        const inlineChannelIDs = Array.from(document.getElementById('wikiInlineChannels').selectedOptions, option => option.value);
        commitEditor(event.currentTarget, () => postJSON('/api/wikibridge/state', { inlineChannelIDs }), loadWikiBridge);
      };
      refreshIcons();
    }

    async function loadWikiBridge() {
      return readWithNotice('wikiSources', 'Lookup sources', async () => {
        wikiBridgeData = await SwiftBotAPI.getJSON('/api/wikibridge', { channel: 'wikibridge' });
        return wikiBridgeData;
      }, { hasData: () => !!wikiBridgeData, rerender: () => { if (currentView === 'wikibridge') renderWikiBridgeView(); } });
    }

    // ---- Lookup (WikiBridge) ------------------------------------------
    // Same shape as Patchy: status bar, one row per source, and a dialog
    // editor. The wire format keeps older wiki configurations intact.
    function wikiHost(url) {
      try { return new URL(url).host.replace(/^www\./, ''); } catch { return ''; }
    }

    // Keep the bundled starter list in sync with WikiSource.starters.
    const WIKI_STARTERS = [
      { name: 'THE FINALS Wiki', baseURL: 'https://www.thefinals.wiki', apiPath: '/w/api.php', slug: 'finals', sample: 'AKM' },
      { name: 'Call of Duty Wiki', baseURL: 'https://callofduty.fandom.com', apiPath: '/api.php', slug: 'cod', sample: 'Nuketown' },
      { name: 'Minecraft Wiki', baseURL: 'https://minecraft.wiki', apiPath: '/api.php', slug: 'minecraft', sample: 'Diamond Sword' },
      { name: 'Terraria Wiki', baseURL: 'https://terraria.wiki.gg', apiPath: '/api.php', slug: 'terraria', sample: "Night's Edge" },
      { name: 'WARFRAME Wiki', baseURL: 'https://wiki.warframe.com', apiPath: '/api.php', slug: 'warframe', sample: 'Braton' },
      { name: 'Elden Ring Wiki', baseURL: 'https://eldenring.fandom.com', apiPath: '/api.php', slug: 'eldenring', sample: 'Moonveil' },
      { name: 'Deep Rock Galactic Wiki', baseURL: 'https://deeprockgalactic.wiki.gg', apiPath: '/api.php', slug: 'drg', sample: 'Deepcore GK2' }
    ];

    const wikiUsage = (sourceID) => wikiBridgeData?.usage?.[String(sourceID).toUpperCase()] || wikiBridgeData?.usage?.[sourceID] || null;
    const wikiAliasKey = (text) => String(text || '').toLowerCase().replace(/[^\p{L}\p{N}]/gu, '');

    function wikiSlashTrigger(raw) {
      let value = String(raw || '').trim().toLowerCase().split(/\s+/)[0] || '';
      value = value.replace(/^[!/]+/, '').replace(/[^\p{L}\p{N}_-]/gu, '-').replace(/-+/g, '-').replace(/^[-_]+|[-_]+$/g, '');
      return value ? `/${value}` : '';
    }

    function wikiAddress(value) {
      try {
        const raw = String(value || '').trim();
        const url = new URL(raw.includes('://') ? raw : 'https://' + raw);
        if (url.protocol !== 'https:' || url.username || url.password || !url.hostname.includes('.')) return '';
        // Accept a copied article link as well as the home page.
        const path = url.pathname.split(/\/wiki\/|\/(?:w\/)?(?:api|index)\.php/i)[0].replace(/\/+$/, '');
        return url.origin + path;
      } catch { return ''; }
    }

    function wikiStarter(url) {
      return WIKI_STARTERS.find(item => wikiHost(item.baseURL) === wikiHost(url));
    }

    function wikiSuggestedSlug(name) {
      return wikiSlashTrigger(name.replace(/\s+wiki$/i, '').replace(/^the\s+/i, '').replace(/\s+/g, '-'));
    }

    function sanitizeWikiSource(source) {
      const commands = (source.commands || []).map(command => ({
        ...command,
        trigger: wikiSlashTrigger(command.trigger),
        endpoint: String(command.endpoint || '').trim() || 'search',
        description: String(command.description || '').trim()
      })).filter(command => command.trigger);
      const parsingRules = (source.parsingRules || []).map(rule => ({
        ...rule,
        pageType: String(rule.pageType || '').trim(),
        templateName: String(rule.templateName || '').trim()
      })).filter(rule => rule.pageType || rule.templateName);
      const aliases = (source.aliases || []).map(alias => ({
        ...alias,
        from: String(alias.from || '').trim(),
        to: String(alias.to || '').trim()
      })).filter(alias => alias.from && alias.to);
      const hidden = [...new Set((source.formatting?.hiddenEmbedFields || [])
        .map(name => String(name).toLowerCase().replace(/[^a-z0-9]/g, ''))
        .filter(Boolean))];
      const saved = Object.fromEntries(Object.entries(source).filter(([key]) => !key.startsWith('__')));
      return {
        ...saved,
        name: String(source.name || '').trim(),
        baseURL: wikiAddress(source.baseURL),
        apiPath: String(source.apiPath || '').trim() || '/api.php',
        searchScope: String(source.searchScope || '').trim(),
        commands,
        parsingRules,
        aliases,
        // Lookup replies are always embeds, as in the native editor.
        formatting: { ...(source.formatting || {}), useEmbeds: true, hiddenEmbedFields: hidden }
      };
    }

    function wikiValidationIssue(source) {
      if (!wikiAddress(source.baseURL)) return 'Enter an HTTPS wiki address.';
      if (source.__checking) return 'Checking the wiki…';
      if (source.__needsCheck) return 'Check the wiki address or preview a page first.';
      if (!String(source.name || '').trim()) return 'Enter the game name.';
      const triggers = (source.commands || []).map(c => wikiSlashTrigger(c.trigger));
      if (!triggers.length || triggers.some(t => !t)) return 'Enter a Discord command.';
      if (triggers.some(t => t.length > 33)) return 'Use up to 32 characters for each command.';
      if (new Set(triggers).size !== triggers.length) return 'Two commands use the same trigger.';
      const previous = wikiBridgeData.sources.find(s => s.id === source.id);
      const reserved = triggers.find(t => ['/lookup', '/wiki', '/weapon', ...(wikiBridgeData.reservedCommands || [])].includes(t)
        && !previous?.commands.some(c => c.trigger === t));
      if (reserved) return `${reserved} is reserved. Choose another command.`;
      const taken = new Set((wikiBridgeData.sources || []).filter(s => s.id !== source.id)
        .flatMap(s => (s.commands || []).map(c => wikiSlashTrigger(c.trigger))));
      const clash = triggers.find(t => taken.has(t));
      return clash ? `${clash} is already used by another game.` : '';
    }

    function wikiRowHTML(source) {
      const tone = /fail|error/i.test(source.lastStatus || '') ? 'critical'
        : (/^ok\b|success/i.test(source.lastStatus || '') ? 'healthy' : 'neutral');
      const triggers = (source.commands || []).filter(c => c.enabled !== false).map(c => c.trigger);
      const week = wikiUsage(source.id)?.lookupsThisWeek || 0;
      const sub = [
        triggers.length ? triggers.join(', ') : 'No commands',
        `${week} this week`
      ].filter(Boolean).join(' · ');
      const used = relativeTime(source.lastLookupAt);
      return `
        <div class="ub-item${source.enabled ? '' : ' is-off'}" data-wiki-id="${escapeHTML(source.id)}">
          <button class="ub-item-main" type="button" data-wiki-edit>
            <span class="ub-item-icon"><i class="lucide" data-lucide="${source.isPrimary ? 'star' : 'gamepad-2'}"></i></span>
            <span class="ub-item-text">
              <span class="ub-item-title">
                ${escapeHTML((source.name || 'Game').replace(/ Wiki$/i, ''))}
                ${source.isPrimary ? '<span class="badge">Primary</span>' : ''}
              </span>
              <span class="ub-item-sub">${escapeHTML(sub)}</span>
            </span>
            <span class="ub-item-status" title="${escapeHTML(source.lastStatus || '')}">
              <span class="ops-dot" data-state="${tone}"></span>
              <span class="ub-item-status-text">${escapeHTML(source.lastStatus || 'Never used')}</span>
              ${used ? `<span class="ub-item-time">${used}</span>` : ''}
            </span>
            <i class="lucide ub-item-chevron" data-lucide="chevron-right"></i>
          </button>
          <label class="switch" title="${source.enabled ? 'Enabled' : 'Disabled'}">
            <input class="wiki-enabled" type="checkbox" ${source.enabled ? 'checked' : ''} aria-label="Enable ${escapeHTML(source.name)}">
            <span class="switch-track"><span class="switch-knob"></span></span>
          </label>
        </div>`;
    }

    function renderWikiBridgeView() {
      if (!wikiBridgeData) return;
      const top = document.getElementById('wikiTop');
      const sourcesNode = document.getElementById('wikiSources');
      const addButton = document.getElementById('wikiAddSource');
      if (!top || !sourcesNode || !addButton) return;

      const sources = wikiBridgeData.sources || [];
      const enabledCount = sources.filter(source => source.enabled).length;
      const primary = sources.find(source => source.isPrimary && source.enabled);
      const failing = sources.filter(source => source.enabled && /fail|error/i.test(source.lastStatus || '')).length;
      const state = !wikiBridgeData.enabled ? 'neutral' : (failing ? 'critical' : (enabledCount ? 'healthy' : 'warning'));
      const title = !wikiBridgeData.enabled
        ? 'Lookup is turned off'
        : (failing ? `${failing} game${failing === 1 ? '' : 's'} failing`
          : (enabledCount ? `${enabledCount} of ${sources.length} game${sources.length === 1 ? '' : 's'} on` : 'No games enabled'));

      top.innerHTML = `
        <div class="ub-status-cell">
          <span class="ub-status-label">Lookup</span>
          <label class="switch"><input id="wikiEnabled" aria-label="Enable Lookup" type="checkbox" ${wikiBridgeData.enabled ? 'checked' : ''}><span class="switch-track"><span class="switch-knob"></span></span></label>
        </div>
        <div class="ub-status-cell ub-status-health">
          <span class="ops-dot" data-state="${state}"></span>
          <span>
            <span class="ub-status-title">${title}</span>
            <span class="ub-status-sub">${primary ? `Default game · ${escapeHTML(primary.name.replace(/ Wiki$/i, ''))}` : 'Choose a game to get started'}</span>
          </span>
        </div>
      `;
      const save = (input, path, patch) => saveSwitch(input, () => postJSON('/api/wikibridge/' + path, patch),
        () => Promise.all([loadWikiBridge(), loadConfig(), loadOverview()]));
      top.querySelector('#wikiEnabled').onchange = e => save(e.target, 'state', { enabled: e.target.checked });

      addButton.onclick = () => showWikiSourceEditor({
        id: autoNewID(),
        name: '',
        baseURL: '',
        apiPath: '/api.php',
        searchScope: '',
        enabled: true,
        isPrimary: sources.length === 0,
        commands: [{ id: autoNewID(), trigger: '', description: '', endpoint: 'search', enabled: true }],
        __needsCheck: true,
        formatting: { includeStatBlocks: true, useEmbeds: true, compactMode: true, hiddenEmbedFields: [] },
        parsingRules: [],
        aliases: [],
        lastLookupAt: null,
        lastStatus: 'Never used'
      }, { isNew: true });

      sourcesNode.innerHTML = sources.length
        ? sources.map(wikiRowHTML).join('')
        : `<div class="placeholder">Use <strong>Add Game</strong> to connect your first wiki.</div>`;

      const settingsNode = document.getElementById('wikiSettings');
      const routing = !wikiBridgeData.enabled ? 'Turn on Lookup to register game commands.'
        : !enabledCount ? 'Enable a game to start searching.'
        : wikiBridgeData.automaticLookup === false ? 'Automatic search is unavailable. Check whether /lookup is disabled or already in use.'
        : 'Search your game first, then the game most people are playing in your voice channel. If there’s no match, search your primary game.';
      if (settingsNode) {
        const count = wikiBridgeData.inlineChannelIDs?.length || 0;
        settingsNode.innerHTML = `
          <section class="ub-group">
            <div class="ub-group-head"><h2>Discord</h2></div>
            <div class="ub-group-card glass">
              <div class="ub-row">
                <div class="ub-row-text">
                  <div class="ub-row-title">/lookup</div>
                  <div class="ub-row-desc">${routing}</div>
                </div>
              </div>
              <div class="ub-row">
                <div class="ub-row-text">
                  <div class="ub-row-title">Inline wiki links</div>
                  <div class="ub-row-desc">${count ? 'Type [[Monaco]] in ' + (count === 1 ? 'the selected channel' : 'any of the ' + count + ' selected channels') + ' to look up a page.' : 'Choose where SwiftBot should answer links like [[Monaco]]. Off by default.'}</div>
                </div>
                <button type="button" class="secondary-action" id="wikiChannels">Choose channels</button>
              </div>
              <div class="ub-row">
                <div class="ub-row-text">
                  <div class="ub-row-title">Answer questions in chat</div>
                  <div class="ub-row-desc">Let AI replies check one wiki for a game question. Naming a game overrides Discord activity.</div>
                </div>
                <label class="switch"><input id="wikiAnswers" aria-label="Answer questions" type="checkbox" ${wikiBridgeData.answersQuestions !== false ? 'checked' : ''}><span class="switch-track"><span class="switch-knob"></span></span></label>
              </div>
            </div>
          </section>`;
        settingsNode.querySelector('#wikiChannels').onclick = showWikiChannels;
        settingsNode.querySelector('#wikiAnswers').onchange = e => save(e.target, 'state', { answersQuestions: e.target.checked });
      }

      sourcesNode.querySelectorAll('[data-wiki-id]').forEach(row => {
        const sourceID = row.dataset.wikiId;
        row.querySelector('[data-wiki-edit]')?.addEventListener('click', () => {
          const saved = (wikiBridgeData.sources || []).find(s => s.id === sourceID);
          if (saved) showWikiSourceEditor(structuredClone(saved), { isNew: false });
        });
        row.querySelector('.wiki-enabled').onchange = e => save(e.target, 'source/toggle', { targetID: sourceID, enabled: e.target.checked });
      });
      refreshIcons();
    }

    function showWikiSourceEditor(draft, { isNew }) {
      const sourceID = draft.id;
      if (!draft.commands?.length) draft.commands = [{ id: autoNewID(), trigger: wikiSuggestedSlug(draft.name), enabled: true, description: '', endpoint: 'search' }];
      const footer = isNew
        ? `
          <span id="wikiEditorHint" class="modal-hint"></span>
          <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
          <button id="wikiEditorSave" class="primary-action" type="button">Add Game</button>`
        : `
          <div class="modal-footer-start">
            ${draft.isPrimary || !draft.enabled ? '' : '<button id="wikiEditorPrimary" class="secondary-action" type="button"><i class="lucide" data-lucide="star"></i> Make Primary</button>'}
            <button id="wikiEditorDelete" class="secondary-action is-destructive" type="button"><i class="lucide" data-lucide="trash-2"></i> Delete</button>
          </div>
          <span id="wikiEditorHint" class="modal-hint"></span>
          <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
          <button id="wikiEditorSave" class="primary-action" type="button">Save</button>`;

      draft.__preview = { query: wikiStarter(draft.baseURL)?.sample || '' };
      draft.__manualName = draft.__manualCommand = !isNew;
      draft.__checkID = 0;
      showModal(isNew ? 'Add Game' : (draft.name || 'Edit Game'), '<div id="wikiEditorBody"></div>', footer, { wide: true });
      renderWikiSourceEditor(draft, isNew);

      const reload = () => Promise.all([loadWikiBridge(), loadConfig(), loadOverview()]);
      document.getElementById('wikiEditorPrimary')?.addEventListener('click', e =>
        commitEditor(e.currentTarget, () => postJSON('/api/wikibridge/source/primary', { sourceID }), reload));
      bindEditorDelete('wikiEditorDelete', { title: `Delete “${draft.name || 'this source'}”?`, message: 'Its commands are deleted too.' },
        () => postJSON('/api/wikibridge/source/delete', { sourceID }), () => {
          wikiBridgeData.sources = wikiBridgeData.sources.filter(item => item.id !== sourceID);
          if (currentView === 'wikibridge') renderWikiBridgeView();
          return reload();
        });
      document.getElementById('wikiEditorSave')?.addEventListener('click', e => {
        readWikiEditorInto(draft);
        if (wikiValidationIssue(draft)) return;
        commitEditor(e.currentTarget, () => postJSON('/api/wikibridge/source/upsert', { source: sanitizeWikiSource(draft) }), reload);
      });
      refreshIcons();
    }

    const wikiFieldKey = (name) => String(name || '').toLowerCase().replace(/[^a-z0-9]/g, '');

    // One lookup against the unsaved draft, like native's Run Test.
    async function runWikiPreview(draft, isNew) {
      readWikiEditorInto(draft);
      const query = String(draft.__preview.query || '').trim();
      if (!query || draft.__checking || draft.__preview.loading || !wikiAddress(draft.baseURL)) return;
      const result = draft.__preview = { query, loading: true };
      const editor = document.getElementById('wikiEditorBody');
      renderWikiSourceEditor(draft, isNew);
      try {
        result.data = await postJSON('/api/wikibridge/source/preview', { source: sanitizeWikiSource(draft), query });
      } catch (error) {
        result.error = requestErrorBody(error)?.error === 'no_result'
          ? `Nothing found for “${query}”. Try the exact page name.`
          : 'The wiki didn’t answer. Check the address, or the API path under Advanced.';
      }
      if (!editor.isConnected || result !== draft.__preview) return;
      result.loading = false;
      if (result.data?.embed) draft.__needsCheck = false;
      readWikiEditorInto(draft);
      renderWikiSourceEditor(draft, isNew);
    }

    function updateWikiEditorValidity(draft) {
      const button = document.getElementById('wikiEditorSave');
      const hint = document.getElementById('wikiEditorHint');
      if (!button) return;
      const probe = structuredClone(draft);
      readWikiEditorInto(probe);
      editorValidity(button, hint, wikiValidationIssue(probe));
      if (hint && !probe.name && !probe.baseURL) hint.textContent = '';
    }

    function renderWikiSourceEditor(draft, isNew) {
      const root = document.getElementById('wikiEditorBody');
      if (!root) return;
      const input = (id, value, placeholder, extra = '') =>
        `<input id="${id}" class="field-input" value="${escapeHTML(value || '')}" placeholder="${escapeHTML(placeholder || '')}" ${extra}>`;

      const quickStart = isNew && !draft.baseURL && !draft.name ? `
        <div class="wiki-quickstart">
          <span>Popular wikis</span>
          <div class="wiki-starters">
            ${WIKI_STARTERS.map((starter, i) => `<button class="wiki-starter" type="button" data-wiki-starter="${i}">${escapeHTML(starter.name.replace(/ Wiki$/, ''))}</button>`).join('')}
          </div>
        </div>` : '';

      const commands = draft.commands;
      const sourceSection = editorSection('gamepad-2', 'Game wiki',
        quickStart
        + editorRow('Wiki address', input('weBase', draft.baseURL, 'https://example.fandom.com', 'type="url" autocomplete="off" spellcheck="false"')
          + `<div id="weDetectHint" role="status" class="ub-help">${escapeHTML(draft.__detectHint || 'Paste a MediaWiki, Fandom or wiki.gg link.')}</div>`, 'weBase')
        + editorRow('Game name', input('weName', draft.name, 'Minecraft'), 'weName')
        + editorRow('Discord command', input('weCommand', commands[0]?.trigger, '/minecraft', 'spellcheck="false" maxlength="33"'), 'weCommand'));

      const commandRows = commands.map((c, i) => `
        <input type="checkbox" class="we-cmd-enabled" data-index="${i}" ${c.enabled !== false ? 'checked' : ''} aria-label="Enable command ${i + 1}">
        ${i ? `<input class="field-input we-cmd-trigger" data-index="${i}" value="${escapeHTML(c.trigger)}" aria-label="Extra command ${i}" placeholder="/mc">` : '<span>Primary</span>'}
        <input class="field-input we-cmd-desc" data-index="${i}" aria-label="Command description ${i + 1}" value="${escapeHTML(c.description || '')}" placeholder="Search this wiki">
        ${i ? `<button class="icon-btn we-remove" type="button" data-remove-command="${i}" aria-label="Remove command"><i class="lucide" data-lucide="x"></i></button>` : '<span></span>'}`).join('');
      const commandsSection = editorSection('terminal', 'Commands', `
        <div class="wiki-grid wiki-grid-commands">${commandRows}</div>
        <div class="wiki-actions"><button id="weAddCommand" class="secondary-action" type="button"><i class="lucide" data-lucide="plus"></i> Add command</button></div>`);

      const formatting = draft.formatting || {};
      const hidden = new Set((formatting.hiddenEmbedFields || []).map(wikiFieldKey));
      const preview = draft.__preview || {};
      const previewFields = preview.data?.fields || [];
      const fieldPicker = previewFields.length
        ? `<div class="ac-field-label wiki-fields-heading">Fields</div>
          <div class="wiki-field-chips">
            ${previewFields.map(f => `
              <button type="button" class="wiki-field-chip${hidden.has(f.key) ? '' : ' is-on'}" data-field-key="${escapeHTML(f.key)}" aria-pressed="${!hidden.has(f.key)}" title="${escapeHTML(f.value)}">
                <i class="lucide" data-lucide="${hidden.has(f.key) ? 'eye-off' : 'check'}"></i>${escapeHTML(f.name)}
              </button>`).join('')}
          </div>
          <div class="ub-help">Fields from the “${escapeHTML(preview.query)}” reply. Click one to hide it.</div>`
        : editorRow('Hide fields', input('weHidden', (formatting.hiddenEmbedFields || []).join(', '), 'e.g. price, weight')
          + '<div class="ub-help">Or look something up above and pick fields from the reply.</div>');
      const formattingSection = editorSection('layout-template', 'Replies',
        editorToggle('weStatBlocks', formatting.includeStatBlocks !== false, 'Include stat blocks', 'Show item stats parsed from the page.')
        + editorToggle('weCompact', !!formatting.compactMode, 'Compact replies', 'Shorter embeds with fewer fields.')
        + fieldPicker
        + '<div class="ub-help">Replies are always sent as Discord embeds.</div>');

      let previewBody = '';
      if (preview.loading) {
        previewBody = '<div class="placeholder">Looking it up…</div>';
      } else if (preview.error) {
        previewBody = `<div class="wiki-preview-error"><i class="lucide" data-lucide="circle-alert"></i><span>${escapeHTML(preview.error)}</span></div>`;
      } else if (preview.data?.embed) {
        const embed = preview.expanded ? preview.data.details : preview.data.embed;
        const candidates = preview.expanded ? embed.fields : preview.data.overviewCandidates || embed.fields;
        const fields = (candidates || []).filter(f => !hidden.has(wikiFieldKey(f.name))).slice(0, embed.fields?.length || 0);
        previewBody = discordMessageHTML({ embeds: [{ ...embed, fields }] });
        if (preview.data.details && JSON.stringify(preview.data.details) !== JSON.stringify(preview.data.embed)) {
          previewBody += `<button class="secondary-action" id="weCardView" type="button">${preview.expanded ? 'Overview' : 'Details'}</button>`;
        }
      }
      const trySection = editorSection('scan-search', 'Discord preview', `
        <div class="wiki-try">
          <input id="weTryQuery" class="field-input" value="${escapeHTML(preview.query || '')}" placeholder="Search for a page" spellcheck="false" autocomplete="off" aria-label="Lookup query">
          <button id="weTryRun" class="secondary-action" type="button" disabled>
            <i class="lucide" data-lucide="search"></i> Preview
          </button>
        </div>
        ${previewBody ? `<div class="wiki-preview">${previewBody}</div>` : '<div id="weTryHelp" class="ub-help"></div>'}`);

      const advanced = `
        <details class="automation-editor-section wiki-advanced" ${draft.__advancedOpen ? 'open' : ''}>
          <summary><i class="lucide" data-lucide="sliders-horizontal"></i> Advanced</summary>
          ${commandsSection}
          ${formattingSection}
          ${editorRow('API path', input('weApi', draft.apiPath, '/api.php', 'spellcheck="false"'))}
          ${editorRow('Search scope', input('weScope', draft.searchScope, 'Optional namespace or category'))}
        </details>`;

      const aliasRows = (draft.aliases || []).map((alias, i) => `
        <input class="field-input we-alias-from" data-index="${i}" value="${escapeHTML(alias.from || '')}" placeholder="nether" spellcheck="false" aria-label="People type">
        <i class="lucide wiki-alias-arrow" data-lucide="arrow-right"></i>
        <input class="field-input we-alias-to" data-index="${i}" value="${escapeHTML(alias.to || '')}" placeholder="The Nether" spellcheck="false" aria-label="Opens page">
        <button class="icon-btn we-remove" type="button" data-remove-alias="${i}" aria-label="Remove alias"><i class="lucide" data-lucide="x"></i></button>`).join('');
      const aliasedKeys = new Set((draft.aliases || []).map(a => wikiAliasKey(a.from)));
      const misses = (wikiUsage(draft.id)?.recentMisses || []).filter(m => !aliasedKeys.has(wikiAliasKey(m)));
      const aliasesSection = editorSection('replace', 'Aliases', `
        ${aliasRows ? `<div class="wiki-grid wiki-grid-aliases">${aliasRows}</div>` : '<div class="ub-help is-leading">Nicknames people type, mapped to the page they mean.</div>'}
        ${misses.length ? `
          <div class="wiki-misses">
            <span class="ub-help is-flush">Recent misses:</span>
            ${misses.map(m => `<button class="wiki-field-chip" type="button" data-alias-miss="${escapeHTML(m)}" title="Add an alias for this"><i class="lucide" data-lucide="plus"></i>${escapeHTML(m)}</button>`).join('')}
          </div>` : ''}
        <div class="wiki-actions"><button id="weAddAlias" class="secondary-action" type="button"><i class="lucide" data-lucide="plus"></i> Add alias</button></div>`);

      const usage = wikiUsage(draft.id);
      const topItems = (usage?.topItems || []).slice(0, 3).map(item => item.title).join(', ');
      const statusSection = isNew ? '' : editorSection('activity', 'Status', `
        <div class="ub-editor-stats is-pair">
          <div class="ub-editor-stat"><i class="lucide" data-lucide="clock"></i><span>Last lookup</span><strong title="${escapeHTML(formatTime(draft.lastLookupAt))}">${escapeHTML(relativeTime(draft.lastLookupAt) || 'Never')}</strong></div>
          <div class="ub-editor-stat"><i class="lucide" data-lucide="file-text"></i><span>Result</span><strong>${escapeHTML(draft.lastStatus || 'Never used')}</strong></div>
          <div class="ub-editor-stat"><i class="lucide" data-lucide="chart-column"></i><span>This week</span><strong>${usage?.lookupsThisWeek || 0} lookup${usage?.lookupsThisWeek === 1 ? '' : 's'}</strong></div>
          <div class="ub-editor-stat"><i class="lucide" data-lucide="search"></i><span>Asked for most</span><strong>${escapeHTML(topItems || '—')}</strong></div>
        </div>`);

      root.innerHTML = sourceSection + trySection + (isNew ? '' : aliasesSection) + advanced + statusSection;

      bindWikiSourceEditor(root, draft, isNew);
      if (draft.__checking) detectWikiSite(draft, root);
    }

    function bindWikiSourceEditor(root, draft, isNew) {
      const mutate = (change) => () => { readWikiEditorInto(draft); change(); renderWikiSourceEditor(draft, isNew); };
      root.querySelector('#weCardView')?.addEventListener('click', mutate(() => { draft.__preview.expanded = !draft.__preview.expanded; }));
      root.querySelectorAll('[data-wiki-starter]').forEach(btn => btn.addEventListener('click', mutate(() => {
        const starter = WIKI_STARTERS[Number(btn.dataset.wikiStarter)];
        Object.assign(draft, { name: starter.name.replace(/ Wiki$/i, ''), baseURL: starter.baseURL, apiPath: starter.apiPath, __detectHint: '' });
        draft.__checkID++;
        draft.__needsCheck = draft.__checking = false;
        draft.commands[0].trigger = '/' + starter.slug;
        draft.__detectHint = 'Ready to preview. You can change the name and command.';
        draft.__preview = { query: starter.sample };
      })));
      document.getElementById('weAddAlias')?.addEventListener('click', mutate(() => {
        draft.aliases = [...(draft.aliases || []), { id: autoNewID(), from: '', to: '' }];
      }));
      root.querySelectorAll('[data-remove-alias]').forEach(btn => btn.addEventListener('click', mutate(() => {
        draft.aliases.splice(Number(btn.dataset.removeAlias), 1);
      })));
      root.querySelectorAll('[data-alias-miss]').forEach(btn => btn.addEventListener('click', mutate(() => {
        draft.aliases = [...(draft.aliases || []), { id: autoNewID(), from: btn.dataset.aliasMiss, to: '' }];
      })));
      const base = root.querySelector('#weBase');
      const name = root.querySelector('#weName');
      const command = root.querySelector('#weCommand');
      const api = root.querySelector('#weApi');
      const check = () => {
        const key = [base.value, api.value].join('|');
        if (key === draft.__lastCheck) return;
        draft.__lastCheck = key;
        detectWikiSite(draft, root);
      };
      base.oninput = () => {
        draft.__checkID++;
        draft.__lastCheck = '';
        draft.__checking = false;
        draft.__needsCheck = true;
        draft.__preview = { query: '' };
        root.querySelector('.wiki-preview')?.remove();
        root.querySelector('#weTryQuery').value = '';
        root.querySelector('#weDetectHint').textContent = 'Enter the address to check this wiki.';
        if (!draft.__manualName) name.value = '';
        if (!draft.__manualCommand) command.value = '';
        api.value = wikiStarter(wikiAddress(base.value))?.apiPath || '/api.php';
        if (wikiAddress(base.value)) {
          const id = draft.__checkID;
          SwiftBotLifecycle.setViewTimeout('wikibridge', () => { if (base.isConnected && draft.__checkID === id) check(); }, 350);
        }
      };
      base.onchange = check;
      api.oninput = () => {
        draft.__checkID++;
        draft.__lastCheck = '';
        draft.__checking = false;
        draft.__needsCheck = true;
      };
      api.onchange = check;
      name.oninput = () => {
        draft.__manualName = true;
        if (!draft.__manualCommand) command.value = wikiSuggestedSlug(name.value);
      };
      command.oninput = () => { draft.__manualCommand = true; };
      document.getElementById('weAddCommand')?.addEventListener('click', mutate(() => {
        draft.commands = [...(draft.commands || []), { id: autoNewID(), trigger: '', endpoint: 'search', description: '', enabled: true }];
      }));
      root.querySelector('.wiki-advanced')?.addEventListener('toggle', (e) => { draft.__advancedOpen = e.target.open; });
      const tryQuery = document.getElementById('weTryQuery');
      const tryRun = document.getElementById('weTryRun');
      // Live, so typing an address enables Look up without a re-render.
      const syncTry = () => {
        const canTry = !!wikiAddress(base.value);
        if (tryRun) tryRun.disabled = draft.__checking || !canTry || !String(draft.__preview.query || '').trim() || draft.__preview.loading;
        const help = document.getElementById('weTryHelp');
        if (help) help.textContent = canTry ? 'See the reply Discord would get, using these settings. Nothing is saved.' : 'Enter the wiki’s address first.';
      };
      syncTry();
      tryQuery?.addEventListener('input', () => {
        draft.__preview = { query: tryQuery.value };
        root.querySelector('.wiki-preview')?.remove();
        syncTry();
      });
      document.getElementById('weBase')?.addEventListener('input', syncTry);
      tryQuery?.addEventListener('keydown', (e) => {
        if (e.key !== 'Enter') return;
        e.preventDefault();
        runWikiPreview(draft, isNew);
      });
      tryRun?.addEventListener('click', () => runWikiPreview(draft, isNew));
      root.querySelectorAll('[data-field-key]').forEach(chip => chip.addEventListener('click', mutate(() => {
        const key = chip.dataset.fieldKey;
        const keys = new Set((draft.formatting.hiddenEmbedFields || []).map(wikiFieldKey));
        if (keys.has(key)) keys.delete(key); else keys.add(key);
        draft.formatting.hiddenEmbedFields = [...keys];
      })));
      // Stat blocks and compact mode change the reply itself, so refresh it.
      ['weStatBlocks', 'weCompact'].forEach(id => document.getElementById(id)?.addEventListener('change', () => {
        if (draft.__preview?.data) runWikiPreview(draft, isNew);
      }));
      // Assigned, not added: the body element survives each re-render.
      root.oninput = () => updateWikiEditorValidity(draft);
      root.onchange = () => updateWikiEditorValidity(draft);
      updateWikiEditorValidity(draft);
      refreshIcons();
    }

    // A new address or dialog invalidates the previous request. Fill only
    // untouched controls so a slow wiki never takes focus or replaces edits.
    async function detectWikiSite(draft, root) {
      const base = root.querySelector('#weBase');
      const baseURL = wikiAddress(base.value);
      if (!baseURL) return;
      const id = ++draft.__checkID;
      const hint = root.querySelector('#weDetectHint');
      const path = root.querySelector('#weApi');
      const starter = wikiStarter(baseURL);
      draft.__checking = true;
      hint.textContent = 'Checking the wiki…';
      root.querySelector('#weTryRun').disabled = true;
      updateWikiEditorValidity(draft);
      const current = () => base.isConnected && id === draft.__checkID;
      try {
        const site = await postJSON('/api/wikibridge/source/detect', { baseURL, apiPath: path.value.trim() || '/api.php' });
        if (!current()) return;
        if (!site.siteName || !site.apiPath) throw new Error('Unknown wiki');
        const name = root.querySelector('#weName');
        const game = (starter?.name || site.siteName).replace(/\s+wiki$/i, '');
        if (!draft.__manualName) name.value = game;
        if (!draft.__manualCommand) root.querySelector('#weCommand').value = starter ? '/' + starter.slug : wikiSuggestedSlug(name.value);
        base.value = baseURL;
        path.value = site.apiPath;
        const query = root.querySelector('#weTryQuery');
        if (!query.value && starter) {
          query.value = starter.sample;
          query.dispatchEvent(new Event('input'));
        }
        draft.__needsCheck = false;
        draft.__detectHint = `Connected to ${site.siteName}.`;
      } catch {
        if (!current()) return;
        draft.__lastCheck = '';
        draft.__needsCheck = true;
        draft.__detectHint = 'Could not connect. Check the link or try a custom API path in Advanced.';
      }
      if (!current()) return;
      draft.__checking = false;
      hint.textContent = draft.__detectHint;
      root.querySelector('#weTryRun').disabled = !draft.__preview.query.trim() || !!draft.__preview.loading;
      updateWikiEditorValidity(draft);
    }

    function readWikiEditorInto(draft) {
      const el = (id) => document.getElementById(id);
      if (el('weCommand') && draft.commands[0]) draft.commands[0].trigger = el('weCommand').value;
      if (el('weName')) draft.name = el('weName').value;
      if (el('weBase')) draft.baseURL = el('weBase').value;
      if (el('weApi')) draft.apiPath = el('weApi').value;
      if (el('weScope')) draft.searchScope = el('weScope').value;
      draft.formatting = { ...(draft.formatting || {}) };
      if (el('weStatBlocks')) draft.formatting.includeStatBlocks = el('weStatBlocks').checked;
      if (el('weCompact')) draft.formatting.compactMode = el('weCompact').checked;
      if (el('weHidden')) draft.formatting.hiddenEmbedFields = el('weHidden').value.split(',').map(v => v.trim()).filter(Boolean);
      const each = (selector, apply) => document.querySelectorAll(selector).forEach(node => apply(Number(node.dataset.index), node));
      each('.we-cmd-enabled', (i, n) => { if (draft.commands[i]) draft.commands[i].enabled = n.checked; });
      each('.we-cmd-trigger', (i, n) => { if (draft.commands[i]) draft.commands[i].trigger = n.value; });
      each('.we-cmd-desc', (i, n) => { if (draft.commands[i]) draft.commands[i].description = n.value; });
      each('.we-alias-from', (i, n) => { if (draft.aliases?.[i]) draft.aliases[i].from = n.value; });
      each('.we-alias-to', (i, n) => { if (draft.aliases?.[i]) draft.aliases[i].to = n.value; });
    }
