    // ===== Welcome Flow ================================================

    let welcomeData = null;

    // In the order WelcomeFlowService runs them on a join; Goodbye runs on leave.
    const WELCOME_TEMPLATES = [
      { id: 'safety', title: 'Safety gate', subtitle: 'Skip bots, or hold back welcomes for brand-new accounts.', symbol: 'shield.lefthalf.filled', tint: 'orange', on: 'join' },
      { id: 'publicGreeting', title: 'Public greeting', subtitle: 'Post a welcome in a channel when someone joins.', symbol: 'hand.wave.fill', tint: 'green', on: 'join' },
      { id: 'directMessage', title: 'Welcome DM', subtitle: 'Send the new member a private welcome.', symbol: 'mail', tint: 'blue', on: 'join' },
      { id: 'inviteRoles', title: 'Invite roles', subtitle: 'Give a role based on which invite someone used.', symbol: 'link.badge.plus', tint: 'purple', on: 'join' },
      { id: 'goodbye', title: 'Goodbye', subtitle: 'Post a message when someone leaves.', symbol: 'door.left.hand.open', tint: 'red', on: 'leave' }
    ];
    const WELCOME_TOKENS = ['{userMention}', '{username}', '{server}', '{memberCount}'];

    async function loadWelcomeFlow() {
      welcomeData = await SwiftBotAPI.getJSON('/api/welcome-flow', { channel: 'welcome' });
      return welcomeData;
    }

    function welcomeSettings() {
      return welcomeData?.settings || {};
    }

    function welcomeContext() {
      return welcomeData?.serverContext || { textChannels: [], roles: [] };
    }

    function welcomeRuleEnabled(kind) {
      const s = welcomeSettings();
      if (kind === 'publicGreeting') return !!s.publicWelcomeEnabled;
      if (kind === 'directMessage') return !!s.dmWelcomeEnabled;
      if (kind === 'inviteRoles') return (s.nextStepRules || []).some(r => r.isEnabled && r.roleId);
      if (kind === 'safety') return !!s.skipBots || (s.minAccountAgeDays || 0) > 0;
      if (kind === 'goodbye') return !!s.goodbyeEnabled;
      return false;
    }

    function enableWelcomeRule(kind) {
      const s = welcomeSettings();
      const ctx = welcomeContext();
      const firstChannel = ctx.textChannels?.[0]?.id || '';
      if (kind === 'publicGreeting') {
        s.publicWelcomeEnabled = true;
        if (!s.publicChannelId) s.publicChannelId = firstChannel;
      } else if (kind === 'directMessage') {
        s.dmWelcomeEnabled = true;
      } else if (kind === 'inviteRoles') {
        s.nextStepRules = s.nextStepRules || [];
        if (!s.nextStepRules.length) s.nextStepRules.push(newWelcomeInviteRule());
      } else if (kind === 'safety') {
        s.skipBots = true;
      } else if (kind === 'goodbye') {
        s.goodbyeEnabled = true;
        if (!s.goodbyeChannelId) s.goodbyeChannelId = firstChannel;
      }
    }

    function disableWelcomeRule(kind) {
      const s = welcomeSettings();
      if (kind === 'publicGreeting') s.publicWelcomeEnabled = false;
      if (kind === 'directMessage') s.dmWelcomeEnabled = false;
      if (kind === 'inviteRoles') (s.nextStepRules || []).forEach(r => { r.isEnabled = false; r.updatedAt = isoDateNoMillis(); });
      if (kind === 'safety') { s.skipBots = false; s.minAccountAgeDays = 0; s.accountAgeAction = 'skipWelcome'; }
      if (kind === 'goodbye') s.goodbyeEnabled = false;
    }

    function isoDateNoMillis() {
      return new Date().toISOString().replace(/\.\d{3}Z$/, 'Z');
    }

    function newWelcomeInviteRule() {
      const n = (welcomeSettings().nextStepRules || []).length + 1;
      const now = isoDateNoMillis();
      return { id: autoNewID(), name: `Invite Rule ${n}`, inviteCode: '', roleId: '', isEnabled: true, createdAt: now, updatedAt: now };
    }

    function renderWelcomeFlow() {
      if (!welcomeData) return;
      renderWelcomeRules();
      refreshIcons();
    }

    // The five steps as the journey a member takes: what runs when they
    // join, in order, then what runs when they leave.
    function renderWelcomeRules() {
      const root = document.getElementById('welcomeRules');
      if (!root) return;
      const enabledCount = WELCOME_TEMPLATES.filter(t => welcomeRuleEnabled(t.id)).length;
      const item = (t, index) => {
        const enabled = welcomeRuleEnabled(t.id);
        const canTestGreeting = t.id === 'publicGreeting' && welcomeSettings().publicWelcomeEnabled && welcomeSettings().publicChannelId;
        const badgeLabel = index ? `Step ${index}` : 'On leave';
        return `
          <div class="ub-item${enabled ? '' : ' is-off'}" data-welcome-rule="${t.id}">
            <button class="ub-item-main" type="button" data-welcome-edit>
              <span class="ub-item-icon" style="--brand:${AUTO_TEMPLATE_TINTS[t.tint] || '#3b82f6'};"><i class="lucide" data-lucide="${sfSymbolToLucide(t.symbol)}"></i></span>
              <span class="ub-item-text">
                <span class="ub-item-title">${escapeHTML(t.title)} <span class="badge">${badgeLabel}</span></span>
                <span class="ub-item-sub">${escapeHTML(enabled ? welcomeRuleSubtitle(t.id) : t.subtitle)}</span>
              </span>
              <i class="lucide ub-item-chevron" data-lucide="chevron-right"></i>
            </button>
            ${canTestGreeting ? '<button id="welcomeTest" class="mini-btn auto-inline-action" type="button" title="Posts the saved greeting with SwiftBot as the new member."><i class="lucide" data-lucide="send"></i> Send test</button>' : ''}
            <label class="switch" title="${enabled ? 'On' : 'Off'}">
              <input class="welcome-rule-enabled" type="checkbox" ${enabled ? 'checked' : ''} aria-label="${escapeHTML(t.title)} on">
              <span class="switch-track"><span class="switch-knob"></span></span>
            </label>
          </div>`;
      };
      const join = WELCOME_TEMPLATES.filter(t => t.on === 'join');
      const leave = WELCOME_TEMPLATES.filter(t => t.on === 'leave');
      root.innerHTML = `
        <div id="welcomeTop" class="ub-status glass">
          ${ubStatusCell(`${enabledCount} of ${WELCOME_TEMPLATES.length} steps on`, enabledCount ? 'Runs for every new member' : 'Nothing happens when people join', enabledCount ? 'healthy' : 'neutral')}
          ${ubStatusCell(escapeHTML(welcomeContext().guildName || 'Server'), 'Settings apply to this server')}
          ${ubStatusCell(`${join.length} join · ${leave.length} leave`, 'Ordered member steps')}
        </div>
        <section class="ub-group">
          <div class="ub-group-head"><h2>When someone joins · ${join.length} <span class="ub-group-sub">· in order</span></h2></div>
          <div class="ub-list glass">${join.map((t, i) => item(t, i + 1)).join('')}</div>
        </section>
        <section class="ub-group page-section">
          <div class="ub-group-head"><h2>When someone leaves · ${leave.length}</h2></div>
          <div class="ub-list glass">${leave.map(t => item(t, 0)).join('')}</div>
        </section>`;

      root.querySelector('#welcomeTest')?.addEventListener('click', async (e) => {
        const button = e.currentTarget;
        button.disabled = true;
        showSaveStatus('saving', 'Sending test…');
        try {
          await postJSON('/api/welcome-flow/test', {});
          showSaveStatus('saved', 'Test greeting sent');
        } catch (error) {
          showSaveStatus('error', hostErrorMessage(error, 'Couldn’t send the test.'));
        }
        button.disabled = false;
      });

      root.querySelectorAll('[data-welcome-rule]').forEach(row => {
        const kind = row.dataset.welcomeRule;
        row.querySelector('[data-welcome-edit]')?.addEventListener('click', () => openWelcomeEditor(kind));
        row.querySelector('.welcome-rule-enabled')?.addEventListener('change', async (e) => {
          e.target.checked ? enableWelcomeRule(kind) : disableWelcomeRule(kind);
          try {
            await saveWelcomeFlow();
          } catch (error) {
            setMessage(error.message || 'Welcome Flow could not be saved.', 'error');
          }
          await refreshWelcomeFlow().catch(() => {});
        });
      });
    }

    function welcomeRuleSubtitle(kind) {
      const s = welcomeSettings();
      const ctx = welcomeContext();
      const channelName = id => ctx.textChannels?.find(c => c.id === id)?.name;
      const roleName = id => ctx.roles?.find(r => r.id === id)?.name;
      const style = format => format === 'embed' ? 'embed' : 'message';
      if (kind === 'publicGreeting') {
        const name = channelName(s.publicChannelId);
        const pool = (s.publicMessageTemplatePool || []).length;
        return name ? `Posts ${style(s.publicMessageFormat) === 'embed' ? 'an embed' : 'a message'} in #${name}${pool ? ` · ${pool + 1} variations` : ''}` : 'Choose a channel to post in';
      }
      if (kind === 'directMessage') {
        return s.dmFallbackToChannelEnabled && s.publicWelcomeEnabled ? 'DMs the new member · posts in the greeting channel if DMs are closed' : 'DMs the new member';
      }
      if (kind === 'inviteRoles') {
        const rules = (s.nextStepRules || []).filter(r => r.isEnabled && r.roleId);
        if (rules.length === 1) return `Gives @${roleName(rules[0].roleId) || 'role'}${rules[0].inviteCode ? ` for invite ${rules[0].inviteCode}` : ' to everyone'}`;
        return `${rules.length} invite rules`;
      }
      if (kind === 'safety') {
        const parts = [];
        if (s.skipBots) parts.push('Skips bots');
        if ((s.minAccountAgeDays || 0) > 0) parts.push(`${s.accountAgeAction === 'alertModerators' ? 'Alerts mods about' : 'Skips'} accounts under ${s.minAccountAgeDays} ${s.minAccountAgeDays === 1 ? 'day' : 'days'} old`);
        return parts.join(' · ') || 'No checks';
      }
      if (kind === 'goodbye') {
        const name = channelName(s.goodbyeChannelId);
        return name ? `Posts in #${name}` : 'Choose a channel to post in';
      }
      return '';
    }

    function saveWelcomeFlow() {
      return postJSON('/api/welcome-flow', { settings: welcomeSettings() });
    }

    function refreshWelcomeFlow() {
      return readWithNotice(currentRoute() === 'automations/all' ? 'automationsAllContent' : 'welcomeRules',
        'Welcome Flow', loadWelcomeFlow, {
          hasData: () => !!welcomeData,
          rerender: () => {
            renderWelcomeFlow();
            if (currentRoute() === 'automations/all') updateAutomationsAllTab();
          }
        });
    }

    function openWelcomeEditor(kind) {
      // Editing a step turns it on; Cancel must undo that and any edits.
      const snapshot = structuredClone(welcomeData.settings);
      enableWelcomeRule(kind);
      const title = WELCOME_TEMPLATES.find(t => t.id === kind)?.title || 'Welcome Flow';
      showModal(title, '<div id="welcomeEditorBody"></div>', `
        <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
        <button id="welcomeEditorSave" class="primary-action" type="button">Save</button>
      `, { wide: true });
      modalDismissHandler = () => {
        welcomeData.settings = snapshot;
        renderWelcomeFlow();
      };
      renderWelcomeEditorBody(kind);
      document.getElementById('welcomeEditorSave')?.addEventListener('click', e =>
        commitEditor(e.currentTarget, saveWelcomeFlow, refreshWelcomeFlow));
    }

    function channelSelect(id, selected) {
      const options = `<option value="">-- Pick a text channel --</option>` + (welcomeContext().textChannels || [])
        .map(c => `<option value="${c.id}" ${c.id === selected ? 'selected' : ''}>#${escapeHTML(c.name)}</option>`).join('');
      return `<select id="${id}" class="field-select" data-channel-picker>${options}</select>`;
    }

    function roleSelect(cls, selected, index) {
      const options = `<option value="">-- Pick a role --</option>` + (welcomeContext().roles || [])
        .map(r => `<option value="${r.id}" ${r.id === selected ? 'selected' : ''}>@${escapeHTML(r.name)}</option>`).join('');
      return `<select class="field-select ${cls}" data-index="${index}">${options}</select>`;
    }

    // Discord colour ints → CSS hex for the embed preview.
    function welcomeColorHex(value, fallback) {
      const n = Number.isFinite(value) ? value : fallback;
      return `#${Math.max(0, n).toString(16).padStart(6, '0').slice(-6)}`;
    }

    // Fills the same placeholders as WelcomeFlowService.render with sample
    // values, escaping first so a template can't inject markup.
    function welcomeSampleText(template) {
      const server = welcomeContext().guildName || 'your server';
      return escapeHTML(template || '')
        .replaceAll('{userMention}', '<span class="wf-mention">@Taylor</span>')
        .replaceAll('{username}', 'Taylor')
        .replaceAll('{userId}', '1234567890')
        .replaceAll('{server}', escapeHTML(server))
        .replaceAll('{guildName}', escapeHTML(server))
        .replaceAll('{memberCount}', '128')
        // The Discord markdown people use most in welcomes.
        .replace(/\*\*(.+?)\*\*/g, '<strong>$1</strong>')
        .replace(/__(.+?)__/g, '<u>$1</u>')
        .replace(/(^|[^*])\*([^*\n]+)\*/g, '$1<em>$2</em>')
        .replace(/`([^`\n]+)`/g, '<code>$1</code>')
        .replace(/\n/g, '<br>');
    }

    function welcomePreviewHTML({ format, message, title, footer, showAvatar, showAuthor, color, where }) {
      const body = format === 'embed'
        ? `<div class="wf-embed" style="--embed:${color};">
             <div class="wf-embed-main">
               ${showAuthor ? '<div class="wf-embed-author"><span class="wf-avatar is-small">T</span>Taylor</div>' : ''}
               ${title ? `<div class="wf-embed-title">${welcomeSampleText(title)}</div>` : ''}
               <div class="wf-embed-text">${welcomeSampleText(message) || '<span class="wf-muted">Your message appears here</span>'}</div>
               ${footer ? `<div class="wf-embed-footer">${welcomeSampleText(footer)}</div>` : ''}
             </div>
             ${showAvatar ? '<span class="wf-avatar is-thumb">T</span>' : ''}
           </div>`
        : `<div class="wf-text">${welcomeSampleText(message) || '<span class="wf-muted">Your message appears here</span>'}</div>`;
      return `
        <div class="wf-preview">
          <div class="wf-preview-where">${escapeHTML(where)}</div>
          <div class="wf-message">
            <span class="wf-avatar is-bot"><i class="lucide" data-lucide="bot"></i></span>
            <div class="wf-message-main">
              <div class="wf-author">SwiftBot <span class="wf-bot-tag">APP</span><span class="wf-time">Today at 9:41</span></div>
              ${body}
            </div>
          </div>
        </div>`;
    }

    function renderWelcomeEditorBody(kind) {
      const root = document.getElementById('welcomeEditorBody');
      if (!root) return;
      const s = welcomeSettings();
      const ctx = welcomeContext();
      const section = (icon, title, body, extra = '') => `<div class="automation-editor-section"${extra}><h3><i class="lucide" data-lucide="${icon}"></i> ${title}</h3>${body}</div>`;
      const row = (label, html) => `<div class="automation-editor-row"><label>${label}</label><div>${html}</div></div>`;
      const toggle = (id, checked, title, desc = '') => `
        <label class="ac-toggle"><input id="${id}" type="checkbox" ${checked ? 'checked' : ''}>
          <span class="ac-toggle-text"><span class="ac-toggle-title">${title}</span>${desc ? `<span class="ac-toggle-desc">${desc}</span>` : ''}</span></label>`;
      const segmented = (id, value) => `
        <div class="segmented wf-format" id="${id}" role="radiogroup" aria-label="Message format">
          <button type="button" role="radio" aria-checked="${value !== 'embed'}" data-value="plainText" class="${value !== 'embed' ? 'active' : ''}">Text</button>
          <button type="button" role="radio" aria-checked="${value === 'embed'}" data-value="embed" class="${value === 'embed' ? 'active' : ''}">Embed</button>
        </div>`;
      const tokens = `<div class="wf-tokens"><span>Insert</span>${WELCOME_TOKENS.map(t => `<button type="button" class="cmd-opt wf-token" data-token="${t}">${t}</button>`).join('')}</div>`;
      const channelName = id => ctx.textChannels?.find(c => c.id === id)?.name;

      let html = '';
      if (kind === 'publicGreeting' || kind === 'goodbye') {
        const g = kind === 'goodbye';
        const v = {
          channel: g ? s.goodbyeChannelId : s.publicChannelId,
          format: g ? s.goodbyeMessageFormat : s.publicMessageFormat,
          message: g ? s.goodbyeMessageTemplate : s.publicMessageTemplate,
          title: g ? s.goodbyeEmbedTitleTemplate : s.publicEmbedTitleTemplate,
          footer: g ? s.goodbyeEmbedFooterTemplate : s.publicEmbedFooterTemplate
        };
        const isEmbed = v.format === 'embed';
        const pool = s.publicMessageTemplatePool || [];
        html =
          section('hash', 'Where', row('Channel', channelSelect('wfChannel', v.channel))) +
          section('message-square', 'Message',
            row('Style', segmented('wfFormat', v.format)) +
            `<textarea id="wfMessage" class="field-input wf-template" rows="3">${escapeHTML(v.message || '')}</textarea>` + tokens +
            (g ? '' : `
              <details class="wiki-advanced"${pool.length ? ' open' : ''}>
                <summary><i class="lucide" data-lucide="shuffle"></i> Random variations${pool.length ? ` · ${pool.length}` : ''}</summary>
                <div class="ub-help">One message per line. SwiftBot picks one at random, alongside the message above, so welcomes don’t repeat.</div>
                <textarea id="wfPool" class="field-input wf-template" rows="3" placeholder="Welcome aboard, {userMention}!">${escapeHTML(pool.join('\n'))}</textarea>
              </details>`)) +
          (isEmbed ? section('panel-top', 'Embed',
            row('Title', `<input id="wfTitle" class="field-input wf-template" value="${escapeHTML(v.title || '')}" placeholder="Optional">`) +
            row('Footer', `<input id="wfFooter" class="field-input wf-template" value="${escapeHTML(v.footer || '')}" placeholder="Optional">`) +
            (g ? '' : toggle('wfAvatar', s.publicEmbedShowAvatar !== false, 'Show their avatar') + toggle('wfAuthor', !!s.publicEmbedShowAuthor, 'Show their name above the title'))) : '') +
          section('eye', 'Preview', '<div id="wfPreview"></div>');
      } else if (kind === 'directMessage') {
        html =
          section('mail', 'Message', `<textarea id="wfMessage" class="field-input wf-template" rows="4">${escapeHTML(s.dmMessageTemplate || '')}</textarea>` + tokens) +
          section('life-buoy', 'If their DMs are closed',
            toggle('wfDmFallbackEnabled', !!s.dmFallbackToChannelEnabled, 'Post in the greeting channel instead',
              s.publicWelcomeEnabled && channelName(s.publicChannelId) ? `Posts in #${escapeHTML(channelName(s.publicChannelId))}.` : 'Needs the public greeting turned on, since it posts in that channel.') +
            (s.dmFallbackToChannelEnabled ? `<textarea id="wfDmFallback" class="field-input wf-template" rows="2" placeholder="{userMention}, I couldn't DM you — welcome!">${escapeHTML(s.dmFallbackTemplate || '')}</textarea>` : '')) +
          section('eye', 'Preview', '<div id="wfPreview"></div>');
      } else if (kind === 'inviteRoles') {
        const rules = s.nextStepRules || [];
        html = section('link', 'Rules',
          '<div class="ub-help is-leading">Leave the invite code empty to give the role to everyone who joins.</div>' +
          (rules.length ? `<div class="wf-invite-list">${rules.map((r, i) => `
            <div class="wf-invite-row${r.isEnabled ? '' : ' is-off'}" data-index="${i}">
              <input class="field-input wf-invite-code" data-index="${i}" value="${escapeHTML(r.inviteCode || '')}" placeholder="Any invite" aria-label="Invite code" list="wfInviteCodes" spellcheck="false">
              <i class="lucide wf-invite-arrow" data-lucide="arrow-right"></i>
              ${roleSelect('wf-invite-role', r.roleId, i)}
              <label class="switch" title="${r.isEnabled ? 'On' : 'Off'}"><input class="wf-invite-enabled" data-index="${i}" type="checkbox" ${r.isEnabled ? 'checked' : ''} aria-label="Rule on"><span class="switch-track"><span class="switch-knob"></span></span></label>
              <button class="icon-btn we-remove wf-invite-remove" type="button" aria-label="Remove"><i class="lucide" data-lucide="x"></i></button>
            </div>`).join('')}</div>` : '<div class="placeholder">No rules yet.</div>') +
          `<datalist id="wfInviteCodes">${(welcomeData.invites || []).map(inv => `<option value="${escapeHTML(inv.code)}">${escapeHTML([inv.channelName ? `#${inv.channelName}` : '', `${inv.uses} ${inv.uses === 1 ? 'use' : 'uses'}`].filter(Boolean).join(' · '))}</option>`).join('')}</datalist>` +
          `<div class="wiki-actions"><button class="secondary-action" id="wfInviteAdd" type="button"><i class="lucide" data-lucide="plus"></i> Add rule</button>
            <button class="secondary-action" id="wfInviteRefresh" type="button" title="Read the server’s current invites from Discord"><i class="lucide" data-lucide="refresh-cw"></i> Refresh invites</button>
            <span id="wfInviteHint" class="ub-help is-flush">${(welcomeData.invites || []).length ? `${welcomeData.invites.length} ${welcomeData.invites.length === 1 ? 'invite' : 'invites'} to pick from` : ''}</span></div>`);
      } else if (kind === 'safety') {
        const age = s.minAccountAgeDays || 0;
        html = section('shield', 'Checks',
          toggle('wfSkipBots', !!s.skipBots, 'Skip bots', 'Bots that join get no welcome, DM or roles.') +
          `<div class="automation-editor-row"><label>New accounts</label><div class="patchy-interval"><input id="wfMinAge" aria-label="New accounts minimum age in days" type="number" min="0" max="365" class="field-input" value="${age}"><span>days minimum</span></div></div>` +
          '<div class="ub-help">Discord accounts younger than this are treated as suspicious. Set to 0 to allow everyone.</div>' +
          (age > 0 ? row('When one joins', `<select id="wfAgeAction" class="field-select"><option value="skipWelcome" ${s.accountAgeAction !== 'alertModerators' ? 'selected' : ''}>Skip the welcome quietly</option><option value="alertModerators" ${s.accountAgeAction === 'alertModerators' ? 'selected' : ''}>Skip it and alert moderators</option></select>`) : '') +
          (age > 0 && s.accountAgeAction === 'alertModerators' ? row('Alert channel', channelSelect('wfModAlertChannel', s.modAlertChannelId)) : ''));
      }
      root.innerHTML = html;
      bindWelcomeEditor(kind);
      updateWelcomePreview(kind);
      refreshIcons();
    }

    function updateWelcomePreview(kind) {
      const node = document.getElementById('wfPreview');
      if (!node) return;
      const s = welcomeSettings();
      const channel = id => welcomeContext().textChannels?.find(c => c.id === id)?.name;
      if (kind === 'directMessage') {
        node.innerHTML = welcomePreviewHTML({ format: 'plainText', message: s.dmMessageTemplate, where: 'Direct message to Taylor' });
      } else {
        const g = kind === 'goodbye';
        const id = g ? s.goodbyeChannelId : s.publicChannelId;
        node.innerHTML = welcomePreviewHTML({
          format: g ? s.goodbyeMessageFormat : s.publicMessageFormat,
          message: g ? s.goodbyeMessageTemplate : s.publicMessageTemplate,
          title: g ? s.goodbyeEmbedTitleTemplate : s.publicEmbedTitleTemplate,
          footer: g ? s.goodbyeEmbedFooterTemplate : s.publicEmbedFooterTemplate,
          showAvatar: !g && s.publicEmbedShowAvatar !== false,
          showAuthor: !g && !!s.publicEmbedShowAuthor,
          color: welcomeColorHex(g ? s.goodbyeEmbedColor : s.publicEmbedColor, g ? 14633293 : 5793266),
          where: channel(id) ? `#${channel(id)}` : 'Choose a channel'
        });
      }
      refreshIcons();
    }

    function bindWelcomeEditor(kind) {
      const s = welcomeSettings();
      const byID = id => document.getElementById(id);
      const root = byID('welcomeEditorBody');
      const g = kind === 'goodbye';
      const rerender = () => renderWelcomeEditorBody(kind);
      const preview = () => updateWelcomePreview(kind);

      // Placeholder chips insert into whichever template field was used last.
      let lastField = byID('wfMessage');
      root.querySelectorAll('.wf-template').forEach(el => el.addEventListener('focus', () => { lastField = el; }));
      root.querySelectorAll('.wf-token').forEach(btn => btn.addEventListener('click', () => {
        if (!lastField) return;
        const start = lastField.selectionStart ?? lastField.value.length;
        const end = lastField.selectionEnd ?? start;
        lastField.value = lastField.value.slice(0, start) + btn.dataset.token + lastField.value.slice(end);
        lastField.focus();
        lastField.setSelectionRange(start + btn.dataset.token.length, start + btn.dataset.token.length);
        lastField.dispatchEvent(new Event('input', { bubbles: true }));
      }));

      if (kind === 'publicGreeting' || g) {
        byID('wfChannel').onchange = e => { s[g ? 'goodbyeChannelId' : 'publicChannelId'] = e.target.value; preview(); };
        const format = root.querySelector('#wfFormat');
        if (format) {
          bindChoiceKeys(format);
          format.onclick = event => {
            const choice = event.target.closest('button');
            if (!choice) return;
            s[g ? 'goodbyeMessageFormat' : 'publicMessageFormat'] = choice.dataset.value;
            rerender();
            root.querySelector('#wfFormat .active')?.focus({ preventScroll: true });
          };
        }
        byID('wfMessage').oninput = e => { s[g ? 'goodbyeMessageTemplate' : 'publicMessageTemplate'] = e.target.value; preview(); };
        if (byID('wfPool')) byID('wfPool').oninput = e => { s.publicMessageTemplatePool = e.target.value.split('\n').map(value => value.trim()).filter(Boolean); };
        if (byID('wfTitle')) byID('wfTitle').oninput = e => { s[g ? 'goodbyeEmbedTitleTemplate' : 'publicEmbedTitleTemplate'] = e.target.value; preview(); };
        if (byID('wfFooter')) byID('wfFooter').oninput = e => { s[g ? 'goodbyeEmbedFooterTemplate' : 'publicEmbedFooterTemplate'] = e.target.value; preview(); };
        if (byID('wfAvatar')) byID('wfAvatar').onchange = e => { s.publicEmbedShowAvatar = e.target.checked; preview(); };
        if (byID('wfAuthor')) byID('wfAuthor').onchange = e => { s.publicEmbedShowAuthor = e.target.checked; preview(); };
      } else if (kind === 'directMessage') {
        byID('wfMessage').oninput = e => { s.dmMessageTemplate = e.target.value; preview(); };
        byID('wfDmFallbackEnabled').onchange = e => { s.dmFallbackToChannelEnabled = e.target.checked; rerender(); };
        if (byID('wfDmFallback')) byID('wfDmFallback').oninput = e => { s.dmFallbackTemplate = e.target.value; };
      } else if (kind === 'inviteRoles') {
        byID('wfInviteAdd').onclick = () => { s.nextStepRules = s.nextStepRules || []; s.nextStepRules.push(newWelcomeInviteRule()); rerender(); };
        // Only the invite list is taken from the reload: the open editor is
        // working on welcomeData.settings and must keep its unsaved edits.
        byID('wfInviteRefresh').onclick = async (e) => {
          const button = e.currentTarget;
          button.disabled = true;
          try {
            await postJSON('/api/welcome-flow/invites/refresh', {});
            const data = await SwiftBotAPI.getJSON('/api/welcome-flow');
            if (!button.isConnected) return;
            welcomeData.invites = data.invites || [];
            rerender();
          } catch (error) {
            if (button.isConnected) byID('wfInviteHint').textContent = hostErrorMessage(error, 'Couldn’t read the server’s invites.');
          } finally {
            button.disabled = false;
          }
        };
        root.querySelectorAll('.wf-invite-remove').forEach(btn => btn.onclick = e => { s.nextStepRules.splice(Number(e.currentTarget.closest('[data-index]').dataset.index), 1); rerender(); });
        root.querySelectorAll('.wf-invite-enabled').forEach(el => el.onchange = e => { const r = s.nextStepRules[Number(e.target.dataset.index)]; r.isEnabled = e.target.checked; r.updatedAt = isoDateNoMillis(); e.target.closest('.wf-invite-row').classList.toggle('is-off', !e.target.checked); });
        root.querySelectorAll('.wf-invite-code').forEach(el => el.oninput = e => { const r = s.nextStepRules[Number(e.target.dataset.index)]; r.inviteCode = e.target.value.trim(); r.updatedAt = isoDateNoMillis(); });
        root.querySelectorAll('.wf-invite-role').forEach(el => el.onchange = e => { const r = s.nextStepRules[Number(e.target.dataset.index)]; r.roleId = e.target.value; r.updatedAt = isoDateNoMillis(); });
      } else if (kind === 'safety') {
        byID('wfSkipBots').onchange = e => { s.skipBots = e.target.checked; };
        byID('wfMinAge').onchange = e => { s.minAccountAgeDays = Math.max(0, Math.min(365, parseInt(e.target.value, 10) || 0)); rerender(); };
        if (byID('wfAgeAction')) byID('wfAgeAction').onchange = e => { s.accountAgeAction = e.target.value; rerender(); };
        if (byID('wfModAlertChannel')) byID('wfModAlertChannel').onchange = e => { s.modAlertChannelId = e.target.value; };
      }
    }
