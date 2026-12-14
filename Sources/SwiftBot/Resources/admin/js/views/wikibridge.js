    let wikiBridgeData = null;

    async function loadWikiBridge() {
      return readWithNotice('wikiSources', 'Lookup sources', async () => {
        wikiBridgeData = await SwiftBotAPI.getJSON('/api/wikibridge', { channel: 'wikibridge' });
        return wikiBridgeData;
      }, { hasData: () => !!wikiBridgeData, rerender: () => { if (currentView === 'wikibridge') renderWikiBridgeView(); } });
    }

    // ---- Lookup (WikiBridge) ------------------------------------------
    // Same shape as Patchy: status bar, one row per source, and a dialog
    // editor. Cleanup on save mirrors WikiSourceDraft.toSource() natively.
    function wikiHost(url) {
      try { return new URL(url).host.replace(/^www\./, ''); } catch { return ''; }
    }

    // Same list as WikiSource.starters natively.
    const WIKI_STARTERS = [
      { name: 'THE FINALS Wiki', baseURL: 'https://www.thefinals.wiki', apiPath: '/w/api.php', slug: 'finals', sample: 'AKM' },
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

    function wikiSuggestedSlug(source) {
      if (wikiHost(source.baseURL).includes('thefinals.wiki')) return 'finals';
      const slug = String(source.name || '').replace(/ Wiki/g, '').replace(/THE /g, '')
        .toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '');
      return slug ? slug.slice(0, 32) : 'lookup';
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
        baseURL: String(source.baseURL || '').trim(),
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
      if (!/^https?:\/\/[^\s/]+\.[^\s]+/i.test(String(source.baseURL || '').trim())) return 'Enter the wiki’s address, starting with https://.';
      if (!String(source.name || '').trim()) return 'Give the source a name.';
      const triggers = (source.commands || []).map(c => wikiSlashTrigger(c.trigger)).filter(Boolean);
      if (new Set(triggers).size !== triggers.length) return 'Two commands use the same trigger.';
      const taken = new Set((wikiBridgeData.sources || []).filter(s => s.id !== source.id)
        .flatMap(s => (s.commands || []).map(c => c.trigger)));
      const clash = triggers.find(t => taken.has(t));
      return clash ? `${clash} is already used by another source.` : '';
    }

    function wikiRowHTML(source) {
      const tone = /fail|error/i.test(source.lastStatus || '') ? 'critical'
        : (/^ok\b|success/i.test(source.lastStatus || '') ? 'healthy' : 'neutral');
      const triggers = (source.commands || []).filter(c => c.enabled !== false).map(c => c.trigger);
      const week = wikiUsage(source.id)?.lookupsThisWeek || 0;
      const sub = [
        wikiHost(source.baseURL) || source.baseURL,
        triggers.length ? triggers.join(', ') : 'No commands',
        week ? `${week} this week` : ''
      ].filter(Boolean).join(' · ');
      const used = relativeTime(source.lastLookupAt);
      return `
        <div class="ub-item${source.enabled ? '' : ' is-off'}" data-wiki-id="${escapeHTML(source.id)}">
          <button class="ub-item-main" type="button" data-wiki-edit>
            <span class="ub-item-icon" style="--brand:#0c8f73;"><i class="lucide" data-lucide="${source.isPrimary ? 'star' : 'book-open'}"></i></span>
            <span class="ub-item-text">
              <span class="ub-item-title">
                ${escapeHTML(source.name || 'Wiki Source')}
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
            <input class="wiki-enabled" type="checkbox" ${source.enabled ? 'checked' : ''} aria-label="Enable source">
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
      const primary = sources.find(source => source.isPrimary);
      const failing = sources.filter(source => source.enabled && /fail|error/i.test(source.lastStatus || '')).length;
      const state = !wikiBridgeData.enabled ? 'neutral' : (failing ? 'critical' : (enabledCount ? 'healthy' : 'warning'));
      const title = !wikiBridgeData.enabled
        ? 'Lookup is turned off'
        : (failing ? `${failing} source${failing === 1 ? '' : 's'} failing`
          : (enabledCount ? `${enabledCount} of ${sources.length} source${sources.length === 1 ? '' : 's'} on` : 'No sources turned on'));

      top.innerHTML = `
        <div class="ub-status-cell">
          <span class="ub-status-label">Lookup</span>
          <label class="switch"><input id="wikiEnabled" aria-label="Enable Lookup" type="checkbox" ${wikiBridgeData.enabled ? 'checked' : ''}><span class="switch-track"><span class="switch-knob"></span></span></label>
        </div>
        <div class="ub-status-cell ub-status-health">
          <span class="ops-dot" data-state="${state}"></span>
          <span>
            <span class="ub-status-title">${title}</span>
            <span class="ub-status-sub">${primary ? `Primary: ${escapeHTML(primary.name)}` : 'No primary source'}</span>
          </span>
        </div>
      `;
      top.querySelector('#wikiEnabled')?.addEventListener('change', async (e) => {
        await postJSON('/api/wikibridge/state', { enabled: e.target.checked });
        await Promise.all([loadWikiBridge(), loadConfig(), loadOverview()]);
        renderWikiBridgeView();
      });

      addButton.onclick = () => showWikiSourceEditor({
        id: autoNewID(),
        name: '',
        baseURL: '',
        apiPath: '/api.php',
        searchScope: '',
        enabled: true,
        isPrimary: sources.length === 0,
        commands: [],
        formatting: { includeStatBlocks: true, useEmbeds: true, compactMode: false, hiddenEmbedFields: [] },
        parsingRules: [],
        aliases: [],
        lastLookupAt: null,
        lastStatus: 'Never used'
      }, { isNew: true });

      sourcesNode.innerHTML = sources.length
        ? sources.map(wikiRowHTML).join('')
        : `<div class="placeholder">No Lookup sources yet. Use <strong>Add Source</strong> to connect a game wiki.</div>`;

      const settingsNode = document.getElementById('wikiSettings');
      if (settingsNode) {
        settingsNode.innerHTML = `
          <section class="ub-group">
            <div class="ub-group-head"><h2>Settings</h2></div>
            <div class="ub-group-card glass">
              <div class="ub-row">
                <div class="ub-row-text">
                  <div class="ub-row-title">Answer questions in chat</div>
                  <div class="ub-row-desc">When someone asks SwiftBot about an item, it looks it up before answering.</div>
                </div>
                <label class="switch"><input id="wikiAnswers" aria-label="Answer questions" type="checkbox" ${wikiBridgeData.answersQuestions !== false ? 'checked' : ''}><span class="switch-track"><span class="switch-knob"></span></span></label>
              </div>
            </div>
          </section>`;
        settingsNode.querySelector('#wikiAnswers')?.addEventListener('change', async (e) => {
          await postJSON('/api/wikibridge/state', { answersQuestions: e.target.checked });
          await loadWikiBridge();
          renderWikiBridgeView();
        });
      }

      sourcesNode.querySelectorAll('[data-wiki-id]').forEach(row => {
        const sourceID = row.dataset.wikiId;
        row.querySelector('[data-wiki-edit]')?.addEventListener('click', () => {
          const saved = (wikiBridgeData.sources || []).find(s => s.id === sourceID);
          if (saved) showWikiSourceEditor(structuredClone(saved), { isNew: false });
        });
        row.querySelector('.wiki-enabled')?.addEventListener('change', async (e) => {
          await postJSON('/api/wikibridge/source/toggle', { targetID: sourceID, enabled: e.target.checked });
          await Promise.all([loadWikiBridge(), loadConfig(), loadOverview()]);
          renderWikiBridgeView();
        });
      });
      refreshIcons();
    }

    function showWikiSourceEditor(draft, { isNew }) {
      const sourceID = draft.id;
      const footer = isNew
        ? `
          <span id="wikiEditorHint" class="modal-hint"></span>
          <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
          <button id="wikiEditorSave" class="primary-action" type="button">Add Source</button>`
        : `
          <div class="modal-footer-start">
            ${draft.isPrimary ? '' : '<button id="wikiEditorPrimary" class="secondary-action" type="button"><i class="lucide" data-lucide="star"></i> Make Primary</button>'}
            <button id="wikiEditorDelete" class="secondary-action is-destructive" type="button"><i class="lucide" data-lucide="trash-2"></i> Delete</button>
          </div>
          <span id="wikiEditorHint" class="modal-hint"></span>
          <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
          <button id="wikiEditorSave" class="primary-action" type="button">Save</button>`;

      wikiPreview = { query: wikiHost(draft.baseURL).includes('thefinals.wiki') ? 'AKM' : '', data: null, error: '', loading: false };
      showModal(isNew ? 'New Lookup source' : (draft.name || 'Lookup source'), '<div id="wikiEditorBody"></div>', footer, { wide: true });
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

    // The editor's Try it result, reset each time the dialog opens:
    // { query, data: { embed, fields }, error, loading }.
    let wikiPreview = null;
    const wikiFieldKey = (name) => String(name || '').toLowerCase().replace(/[^a-z0-9]/g, '');

    // One lookup against the unsaved draft, like native's Run Test.
    async function runWikiPreview(draft, isNew) {
      readWikiEditorInto(draft);
      const query = String(wikiPreview.query || '').trim();
      if (!query || wikiPreview.loading || !wikiHost(String(draft.baseURL || '').trim())) return;
      Object.assign(wikiPreview, { loading: true, error: '' });
      renderWikiSourceEditor(draft, isNew);
      try {
        wikiPreview.data = await postJSON('/api/wikibridge/source/preview', { source: sanitizeWikiSource(draft), query });
      } catch (error) {
        wikiPreview.data = null;
        wikiPreview.error = requestErrorBody(error)?.error === 'no_result'
          ? `Nothing found for “${query}”. Try the exact page name.`
          : 'The wiki didn’t answer. Check the address, or the API path under Advanced.';
      }
      wikiPreview.loading = false;
      if (!document.getElementById('wikiEditorBody')) return;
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
    }

    function renderWikiSourceEditor(draft, isNew) {
      const root = document.getElementById('wikiEditorBody');
      if (!root) return;
      const rerender = () => {
        readWikiEditorInto(draft);
        renderWikiSourceEditor(draft, isNew);
      };
      const row = (label, html) => `<div class="automation-editor-row"><label>${label}</label><div>${html}</div></div>`;
      const section = (icon, title, body, extra = '') => `
        <div class="automation-editor-section">
          <h3><i class="lucide" data-lucide="${icon}"></i> ${title}${extra}</h3>
          ${body}
        </div>`;
      const toggle = (id, on, title, description) => `
        <label class="ac-toggle">
          <input id="${id}" type="checkbox" ${on ? 'checked' : ''}>
          <span class="ac-toggle-text">
            <span class="ac-toggle-title">${title}</span>
            ${description ? `<span class="ac-toggle-desc">${description}</span>` : ''}
          </span>
        </label>`;
      const input = (id, value, placeholder, extra = '') =>
        `<input id="${id}" class="field-input" value="${escapeHTML(value || '')}" placeholder="${escapeHTML(placeholder || '')}" ${extra}>`;

      const quickStart = isNew && !draft.baseURL && !draft.name ? `
        <div class="wiki-quickstart">
          <span>Popular wikis</span>
          <div class="wiki-starters">
            ${WIKI_STARTERS.map((starter, i) => `<button class="wiki-starter" type="button" data-wiki-starter="${i}">${escapeHTML(starter.name.replace(/ Wiki$/, ''))}</button>`).join('')}
          </div>
        </div>` : '';

      const sourceSection = section('globe', 'Wiki',
        quickStart
        + row('Address', input('weBase', draft.baseURL, 'https://example.fandom.com', 'type="url" autocomplete="off" spellcheck="false"')
          + `<div id="weDetectHint" class="ub-help">${escapeHTML(draft.__detectHint || 'MediaWiki, Fandom and wiki.gg wikis work. Paste one and Lookup finds the rest.')}</div>`)
        + row('Name', input('weName', draft.name, 'e.g. Minecraft Wiki')));

      const commands = draft.commands || [];
      const commandRows = commands.length
        ? `<div class="wiki-grid wiki-grid-commands">
            <span class="wiki-grid-head"></span><span class="wiki-grid-head">Trigger</span><span class="wiki-grid-head">Description</span><span class="wiki-grid-head"></span>
            ${commands.map((c, i) => `
              <input type="checkbox" class="we-cmd-enabled" data-index="${i}" ${c.enabled !== false ? 'checked' : ''} aria-label="Command enabled">
              <input class="field-input we-cmd-trigger" data-index="${i}" value="${escapeHTML(c.trigger || '')}" placeholder="/finals" spellcheck="false">
              <input class="field-input we-cmd-desc" data-index="${i}" value="${escapeHTML(c.description || '')}" placeholder="What it does">
              <button class="icon-btn we-remove" type="button" data-remove-command="${i}" aria-label="Remove command"><i class="lucide" data-lucide="x"></i></button>
            `).join('')}
          </div>`
        : '<div class="ub-help is-leading">No commands yet. Add one, or start from a preset.</div>';
      const commandsSection = section('terminal', 'Commands', `
        ${commandRows}
        <div class="ub-help is-separated">Compare two things with <code>${escapeHTML((commands.find(c => c.enabled !== false)?.trigger) || '/lookup')} akm vs fcar</code>.</div>
        <div class="wiki-actions">
          <button id="weAddCommand" class="secondary-action" type="button"><i class="lucide" data-lucide="plus"></i> Add command</button>
          <span class="wiki-actions-spacer"></span>
          <span class="ub-help is-flush">Presets:</span>
          <button id="wePresetStats" class="secondary-action" type="button">Gaming stats</button>
          <button id="wePresetSearch" class="secondary-action" type="button">Search only</button>
        </div>`);

      const formatting = draft.formatting || {};
      const hidden = new Set((formatting.hiddenEmbedFields || []).map(wikiFieldKey));
      const preview = wikiPreview || {};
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
        : row('Hide fields', input('weHidden', (formatting.hiddenEmbedFields || []).join(', '), 'e.g. price, weight')
          + '<div class="ub-help">Or look something up above and pick fields from the reply.</div>');
      const formattingSection = section('layout-template', 'Replies',
        toggle('weStatBlocks', formatting.includeStatBlocks !== false, 'Include stat blocks', 'Show item stats parsed from the page.')
        + toggle('weCompact', !!formatting.compactMode, 'Compact replies', 'Shorter embeds with fewer fields.')
        + fieldPicker
        + '<div class="ub-help">Replies are always sent as Discord embeds.</div>');

      let previewBody = '';
      if (preview.loading) {
        previewBody = '<div class="placeholder">Looking it up…</div>';
      } else if (preview.error) {
        previewBody = `<div class="wiki-preview-error"><i class="lucide" data-lucide="circle-alert"></i><span>${escapeHTML(preview.error)}</span></div>`;
      } else if (preview.data?.embed) {
        const embed = preview.data.embed;
        const fields = (embed.fields || []).filter(f => !hidden.has(wikiFieldKey(f.name)));
        previewBody = discordMessageHTML({ embeds: [{ ...embed, fields }] });
      }
      const trySection = section('scan-search', 'Try it', `
        <div class="wiki-try">
          <input id="weTryQuery" class="field-input" value="${escapeHTML(preview.query || '')}" placeholder="An item or page, e.g. AKM" spellcheck="false" autocomplete="off" aria-label="Lookup query">
          <button id="weTryRun" class="secondary-action" type="button" disabled>
            <i class="lucide" data-lucide="search"></i> Look up
          </button>
        </div>
        ${previewBody ? `<div class="wiki-preview">${previewBody}</div>` : '<div id="weTryHelp" class="ub-help"></div>'}`);

      const advanced = `
        <details class="automation-editor-section wiki-advanced" ${draft.__advancedOpen ? 'open' : ''}>
          <summary><i class="lucide" data-lucide="sliders-horizontal"></i> Advanced</summary>
          ${row('API path', input('weApi', draft.apiPath, '/api.php', 'spellcheck="false"'))}
          ${row('Search scope', input('weScope', draft.searchScope, 'Optional namespace or category'))}
        </details>`;

      const aliasRows = (draft.aliases || []).map((alias, i) => `
        <input class="field-input we-alias-from" data-index="${i}" value="${escapeHTML(alias.from || '')}" placeholder="ak" spellcheck="false" aria-label="People type">
        <i class="lucide wiki-alias-arrow" data-lucide="arrow-right"></i>
        <input class="field-input we-alias-to" data-index="${i}" value="${escapeHTML(alias.to || '')}" placeholder="AKM" spellcheck="false" aria-label="Opens page">
        <button class="icon-btn we-remove" type="button" data-remove-alias="${i}" aria-label="Remove alias"><i class="lucide" data-lucide="x"></i></button>`).join('');
      const aliasedKeys = new Set((draft.aliases || []).map(a => wikiAliasKey(a.from)));
      const misses = (wikiUsage(draft.id)?.recentMisses || []).filter(m => !aliasedKeys.has(wikiAliasKey(m)));
      const aliasesSection = section('replace', 'Aliases', `
        ${aliasRows ? `<div class="wiki-grid wiki-grid-aliases">${aliasRows}</div>` : '<div class="ub-help is-leading">Nicknames people type, mapped to the page they mean.</div>'}
        ${misses.length ? `
          <div class="wiki-misses">
            <span class="ub-help is-flush">Recent misses:</span>
            ${misses.map(m => `<button class="wiki-field-chip" type="button" data-alias-miss="${escapeHTML(m)}" title="Add an alias for this"><i class="lucide" data-lucide="plus"></i>${escapeHTML(m)}</button>`).join('')}
          </div>` : ''}
        <div class="wiki-actions"><button id="weAddAlias" class="secondary-action" type="button"><i class="lucide" data-lucide="plus"></i> Add alias</button></div>`);

      const usage = wikiUsage(draft.id);
      const topItems = (usage?.topItems || []).slice(0, 3).map(item => item.title).join(', ');
      const statusSection = isNew ? '' : section('activity', 'Status', `
        <div class="ub-editor-stats is-pair">
          <div class="ub-editor-stat"><i class="lucide" data-lucide="clock"></i><span>Last lookup</span><strong title="${escapeHTML(formatTime(draft.lastLookupAt))}">${escapeHTML(relativeTime(draft.lastLookupAt) || 'Never')}</strong></div>
          <div class="ub-editor-stat"><i class="lucide" data-lucide="file-text"></i><span>Result</span><strong>${escapeHTML(draft.lastStatus || 'Never used')}</strong></div>
          <div class="ub-editor-stat"><i class="lucide" data-lucide="chart-column"></i><span>This week</span><strong>${usage?.lookupsThisWeek || 0} lookup${usage?.lookupsThisWeek === 1 ? '' : 's'}</strong></div>
          <div class="ub-editor-stat"><i class="lucide" data-lucide="search"></i><span>Asked for most</span><strong>${escapeHTML(topItems || '—')}</strong></div>
        </div>`);

      root.innerHTML = sourceSection + commandsSection + trySection + formattingSection + aliasesSection + advanced + statusSection;

      const mutate = (change) => () => { readWikiEditorInto(draft); change(); renderWikiSourceEditor(draft, isNew); };
      root.querySelectorAll('[data-wiki-starter]').forEach(btn => btn.addEventListener('click', mutate(() => {
        const starter = WIKI_STARTERS[Number(btn.dataset.wikiStarter)];
        Object.assign(draft, { name: starter.name, baseURL: starter.baseURL, apiPath: starter.apiPath, __detectHint: '' });
        applyWikiPreset(draft, 'stats', starter.slug);
        wikiPreview.query = starter.sample;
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
      // Paste an address and Lookup asks the wiki for its name and API path.
      document.getElementById('weBase')?.addEventListener('change', () => detectWikiSite(draft, isNew));
      document.getElementById('weAddCommand')?.addEventListener('click', mutate(() => {
        draft.commands = [...(draft.commands || []), { id: autoNewID(), trigger: '', endpoint: 'search', description: '', enabled: true }];
      }));
      document.getElementById('wePresetStats')?.addEventListener('click', mutate(() => applyWikiPreset(draft, 'stats')));
      document.getElementById('wePresetSearch')?.addEventListener('click', mutate(() => applyWikiPreset(draft, 'search')));
      root.querySelectorAll('[data-remove-command]').forEach(btn => btn.addEventListener('click', mutate(() => {
        draft.commands.splice(Number(btn.dataset.removeCommand), 1);
      })));
      // Name the source from its address until the name is typed by hand.
      document.getElementById('weBase')?.addEventListener('input', (e) => {
        const name = document.getElementById('weName');
        if (!name || (name.value && name.dataset.auto !== 'true')) return;
        const host = wikiHost(e.target.value.trim());
        const base = host.split('.')[0] || '';
        name.value = base ? `${base.charAt(0).toUpperCase()}${base.slice(1)} Wiki` : '';
        name.dataset.auto = 'true';
      });
      document.getElementById('weName')?.addEventListener('input', (e) => { e.target.dataset.auto = 'false'; });
      root.querySelector('.wiki-advanced')?.addEventListener('toggle', (e) => { draft.__advancedOpen = e.target.open; });
      const tryQuery = document.getElementById('weTryQuery');
      const tryRun = document.getElementById('weTryRun');
      // Live, so typing an address enables Look up without a re-render.
      const syncTry = () => {
        const canTry = !!wikiHost(String(document.getElementById('weBase')?.value || '').trim());
        if (tryRun) tryRun.disabled = !canTry || !String(wikiPreview.query || '').trim() || wikiPreview.loading;
        const help = document.getElementById('weTryHelp');
        if (help) help.textContent = canTry ? 'See the reply Discord would get, using these settings. Nothing is saved.' : 'Enter the wiki’s address first.';
      };
      syncTry();
      tryQuery?.addEventListener('input', () => { wikiPreview.query = tryQuery.value; syncTry(); });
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
        if (wikiPreview?.data) runWikiPreview(draft, isNew);
      }));
      // Assigned, not added: the body element survives each re-render.
      root.oninput = () => updateWikiEditorValidity(draft);
      root.onchange = () => updateWikiEditorValidity(draft);
      updateWikiEditorValidity(draft);
      refreshIcons();
    }

    // Native presets (WikiSourceEditorSheet): one search command plus defaults.
    function applyWikiPreset(draft, kind, slugOverride) {
      const slug = slugOverride || wikiSuggestedSlug(draft);
      const label = draft.name || 'the wiki';
      draft.commands = [{ id: autoNewID(), trigger: `/${slug}`, endpoint: 'search', description: kind === 'stats' ? `Search ${label} stats` : `Search ${label}`, enabled: true }];
      draft.formatting = { ...(draft.formatting || {}), useEmbeds: true, includeStatBlocks: kind === 'stats', compactMode: kind !== 'stats' };
    }

    async function detectWikiSite(draft, isNew) {
      readWikiEditorInto(draft);
      const baseURL = String(draft.baseURL || '').trim();
      if (!wikiHost(baseURL)) return;
      const hint = document.getElementById('weDetectHint');
      if (hint) hint.textContent = 'Checking the wiki…';
      try {
        const site = await postJSON('/api/wikibridge/source/detect', { baseURL, apiPath: draft.apiPath || '' });
        if (!document.getElementById('wikiEditorBody') || String(draft.baseURL || '').trim() !== baseURL) return;
        readWikiEditorInto(draft);
        draft.apiPath = site.apiPath || draft.apiPath;
        const nameField = document.getElementById('weName');
        if (site.siteName && (!draft.name || nameField?.dataset.auto === 'true')) {
          draft.name = /wiki/i.test(site.siteName) ? site.siteName : `${site.siteName} Wiki`;
        }
        if (isNew && !(draft.commands || []).length) applyWikiPreset(draft, 'stats');
        draft.__detectHint = `Found ${site.siteName || 'a MediaWiki'} (API at ${site.apiPath}).`;
      } catch {
        if (!document.getElementById('wikiEditorBody')) return;
        readWikiEditorInto(draft);
        draft.__detectHint = 'Couldn’t find a MediaWiki API at this address. Check it, or set the API path under Advanced.';
      }
      renderWikiSourceEditor(draft, isNew);
    }

    function readWikiEditorInto(draft) {
      const el = (id) => document.getElementById(id);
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
