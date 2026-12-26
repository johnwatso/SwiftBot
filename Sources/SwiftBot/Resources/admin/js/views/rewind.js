    let dashboardRewind = null;
    function rewindBytes(bytes) {
      const value = Number(bytes) || 0;
      if (value < 1024) return `${value} B`;
      const units = ['KB', 'MB', 'GB', 'TB'];
      let scaled = value / 1024;
      let unit = 0;
      while (scaled >= 1024 && unit < units.length - 1) {
        scaled /= 1024;
        unit += 1;
      }
      return `${scaled.toFixed(1)} ${units[unit]}`;
    }

    // Replay durations use the two largest units ("21d 7h", "6mo 26d") so a
    // year of voice doesn't read as "5110h". Same rule as
    // AppModel.replayDuration, which formats the Discord recaps.
    function rwDuration(seconds) {
      const minutes = Math.floor(Math.max(0, seconds || 0) / 60);
      const hours = Math.floor(minutes / 60), days = Math.floor(hours / 24);
      const pair = (major, mu, minor, nu) => minor > 0 ? `${major}${mu} ${minor}${nu}` : `${major}${mu}`;
      if (days >= 365) return pair(Math.floor(days / 365), 'y', Math.floor((days % 365) / 30), 'mo');
      if (days >= 30) return pair(Math.floor(days / 30), 'mo', days % 30, 'd');
      if (days >= 1) return pair(days, 'd', hours % 24, 'h');
      if (hours >= 1) return pair(hours, 'h', minutes % 60, 'm');
      return `${Math.max(minutes, seconds > 0 ? 1 : 0)}m`;
    }

    // ---- Rewind & Replay -------------------------------------------------
    // dashboardRewind (/api/rewind) carries archive status; the Replay for the
    // chosen server and period comes from /api/rewind/replay.
    const rewindState = { guildID: '', period: '', replay: null, recaps: null, phrase: null, loading: false };

    let rewindRequest;
    SwiftBotLifecycle.registerView('rewind', {
      deactivate() {
        rewindRequest?.abort();
        rewindState.closeStory?.();
        rewindState.loading = false;
      }
    });

    function loadRewindReplay() {
      return loadRewind(false);
    }

    async function loadRewind(includeArchive = true) {
      if (currentView !== 'rewind') return;
      const body = document.getElementById('rewindBody');
      rewindRequest?.abort();
      rewindRequest = new AbortController();
      const { signal } = rewindRequest;
      const get = url => SwiftBotAPI.getJSON(url, { signal });
      rewindState.loading = true;
      rewindState.failed = false;
      readNotice(body);
      renderRewindView();
      let stage = includeArchive ? 'Rewind' : 'Replay';
      try {
        if (includeArchive) {
          const archive = await get('/api/rewind');
          if (signal.aborted) return;
          if (!archive) throw new Error('Missing Rewind status');
          dashboardRewind = window.dashboardRewind = archive;
          rewindState.recaps = null;
        }
        if (!dashboardRewind?.isEnabled) {
          rewindState.replay = null;
          return;
        }
        stage = 'Replay';
        const recaps = rewindState.recaps || await get('/api/rewind/recaps');
        if (signal.aborted) return;
        rewindState.recaps = recaps;
        const guilds = recaps?.guilds || [];
        if (!guilds.some(g => g.id === rewindState.guildID)) {
          rewindState.guildID = guilds[0]?.id || dashboardRewind.guilds?.[0]?.id || '';
        }
        rewindState.period ||= String(new Date().getFullYear());
        const { guildID, period } = rewindState;
        const replay = guildID ? await get(`/api/rewind/replay?guild=${encodeURIComponent(guildID)}&period=${encodeURIComponent(period)}`) : null;
        if (!signal.aborted) rewindState.replay = replay;
      } catch (error) {
        if (signal.aborted) return;
        rewindState.failed = true;
        readNotice(body, stage, {
          stale: !!(stage === 'Rewind' ? dashboardRewind : rewindState.replay),
          retry: () => loadRewind(stage === 'Rewind')
        });
      } finally {
        if (!signal.aborted) {
          rewindState.loading = false;
          renderRewindView();
        }
      }
    }

    function rwPeriodLabel(key) {
      if (/^\d{4}$/.test(key)) return key;
      const [y, m] = key.split('-').map(Number);
      return new Date(y, m - 1, 1).toLocaleDateString(undefined, { month: 'long', year: 'numeric' });
    }
    function rwDay(key) {
      if (!key) return '';
      const [y, m, d] = key.split('-').map(Number);
      return new Date(y, m - 1, d).toLocaleDateString(undefined, { weekday: 'long', day: 'numeric', month: 'long' });
    }
    // A day with its year, for spans that can cover several years.
    function rwDate(key) {
      if (!key) return '';
      const [y, m, d] = key.split('-').map(Number);
      return new Date(y, m - 1, d).toLocaleDateString(undefined, { day: 'numeric', month: 'short', year: 'numeric' });
    }
    // A server emoji arrives as Discord's <:name:id> markup: show its picture.
    function rwEmoji(title) {
      const [, animated, name, id] = /^<(a?):(\w+):(\d+)>$/.exec(title) || [];
      return id ? `<img class="rw-emoji" src="https://cdn.discordapp.com/emojis/${id}.${animated ? 'gif' : 'webp'}?size=96" alt=":${name}:">` : escapeHTML(title);
    }
    // The most liked message: its words with server emoji as pictures, or what
    // it was ("a picture") when there's nothing to quote.
    const rwSaid = (m) => m.text ? `“${m.text.split(/(<a?:\w{1,64}:\d{15,22}>)/).map(rwEmoji).join('')}”` : escapeHTML(m.kind);
    const rwCapital = (text) => text.charAt(0).toUpperCase() + text.slice(1);
    const rwOpenMessage = (m) => /^https:\/\/discord\.com\/channels\/[\d/]+$/.test(m.url || '')
      ? ` · <a href="${m.url}" target="_blank" rel="noopener noreferrer">Open in Discord</a>` : '';
    // Who they were in voice with most, once it's an hour or more, as in the DM.
    const rwCompanion = (p) => p.voiceCompanion?.count >= 3600 ? p.voiceCompanion : null;
    // Custom emoji are listed under Server emoji; here they'd only be ":name:".
    const rwPlainEmoji = (r) => (r.topEmoji || []).filter(e => !e.title.startsWith(':'));
    // Same rule as AppModel.replayGrowth: a real increase or nothing.
    function rwGrowth(now, before) {
      const percent = before > 0 ? Math.round((now / before - 1) * 100) : 0;
      return percent >= 5 ? percent : null;
    }
    const rwSince = (month) => month ? ` since ${escapeHTML(month)}` : '';
    const rwHour = (h) => `${h % 12 || 12}${h < 12 ? 'am' : 'pm'}`;

    function renderRewindView() {
      const body = document.getElementById('rewindBody');
      if (!body) return;
      const data = dashboardRewind;
      if (!data) {
        body.innerHTML = rewindState.loading ? '<div class="placeholder">Loading Rewind…</div>' : '';
        return;
      }
      const recaps = rewindState.recaps;
      const guilds = recaps?.guilds || [];

      // Pickers
      const guildSelect = document.getElementById('rewindGuild');
      const periodSelect = document.getElementById('rewindPeriod');
      if (guildSelect) {
        guildSelect.classList.toggle('hidden', guilds.length < 2);
        guildSelect.innerHTML = guilds.map(g => `<option value="${escapeHTML(g.id)}" ${g.id === rewindState.guildID ? 'selected' : ''}>${escapeHTML(g.name)}</option>`).join('');
        guildSelect.onchange = async () => { rewindState.guildID = guildSelect.value; rewindState.replay = null; rewindState.phrase = null; await loadRewindReplay(); };
      }
      if (periodSelect) {
        const months = recaps?.months || [];
        const thisYear = String(new Date().getFullYear());
        const years = [...new Set([thisYear, ...months.map(m => m.slice(0, 4))])].sort().reverse();
        periodSelect.innerHTML = years.map(y => `
          <optgroup label="${y}">
            <option value="${y}" ${rewindState.period === y ? 'selected' : ''}>${y} · whole year</option>
            ${months.filter(m => m.startsWith(y)).map(m => `<option value="${m}" ${rewindState.period === m ? 'selected' : ''}>${rwPeriodLabel(m)}</option>`).join('')}
          </optgroup>`).join('');
        periodSelect.onchange = async () => { rewindState.period = periodSelect.value; rewindState.replay = null; await loadRewindReplay(); };
      }

      const archiveCard = `
        <section class="ub-group">
          <div class="ub-group-head"><h2>Archive</h2></div>
          <div class="ub-group-card glass">
            <div class="ub-row"><div class="ub-row-text"><div class="ub-row-title">Collecting</div><div class="ub-row-desc">${data.isEnabled ? (data.retainsContent ? 'Counting messages and keeping their text for phrase search' : 'Counting messages only (text isn’t kept)') : 'Off'}</div></div><span class="ub-row-value"><span class="ops-dot" data-state="${data.isEnabled ? 'healthy' : 'neutral'}"></span> ${data.isEnabled ? 'On' : 'Off'}</span></div>
            <div class="ub-row"><div class="ub-row-text"><div class="ub-row-title">Messages archived</div><div class="ub-row-desc">${data.earliestDay ? `${escapeHTML(rwDate(data.earliestDay))} → ${escapeHTML(rwDate(data.latestDay))}` : 'Nothing yet'}</div></div><span class="ub-row-value">${Number(data.messageCount || 0).toLocaleString()}</span></div>
            <div class="ub-row"><div class="ub-row-text"><div class="ub-row-title">On disk</div><div class="ub-row-desc">Message text kept ${data.retentionDays ? `for ${data.retentionDays} days` : 'forever'}</div></div><span class="ub-row-value">${rewindBytes(data.diskBytes)}</span></div>
          </div>
          <p class="ub-help settings-host-note"><i class="lucide" data-lucide="laptop"></i> Turning Rewind on, what it keeps and ignored channels are set in the SwiftBot app on the Mac, on purpose: a message archive shouldn’t be switched on remotely.</p>
        </section>`;

      if (!data.isEnabled) {
        body.innerHTML = `
          <div class="rw-hero is-off">
            <div class="rw-hero-kicker">Replay</div>
            <div class="rw-hero-title">Your server’s year, wrapped</div>
            <p>Turn on Rewind in the SwiftBot app to start collecting. Replay then recaps each month and year: who talked most, the busiest day, words of the year, voice time and more. Members get their own with <code>/replay</code>.</p>
          </div>
          ${archiveCard}`;
        refreshIcons();
        return;
      }

      // A cached Play button would be replaced under keyboard focus on re-entry.
      const r = rewindState.loading ? null : rewindState.replay;
      if (!r && rewindState.failed) { body.innerHTML = archiveCard; refreshIcons(); return; }
      if (!r) { body.innerHTML = `<div class="placeholder">${rewindState.loading ? 'Building your Replay…' : 'No Replay available yet.'}</div>${archiveCard}`; refreshIcons(); return; }
      const guildRecap = guilds.find(g => g.id === rewindState.guildID);
      const group = (title, inner, action = '') => `<section class="ub-group"><div class="ub-group-head"><h2>${title}</h2>${action}</div>${inner}</section>`;
      const emptyCard = (text) => `<div class="ub-group-card glass"><div class="ub-row"><div class="ub-row-text"><div class="ub-row-desc">${text}</div></div></div></div>`;
      const ranked = (items, fmt, { clickable = false } = {}) => {
        if (!items?.length) return emptyCard('Nothing yet for this period.');
        const max = Math.max(...items.map(i => i.count), 1);
        return `<div class="ub-list glass">${items.map((item, i) => `
          <div class="ub-item an-rank${clickable && item.id ? ' rw-clickable' : ''}" ${clickable && item.id ? `data-member="${escapeHTML(item.id)}" role="button" tabindex="0"` : ''}>
            <span class="an-rank-n">${i < 3 ? ['🥇', '🥈', '🥉'][i] : i + 1}</span>
            <span class="ub-item-text"><span class="ub-item-title">${escapeHTML(item.title)}${item.signature ? `<span class="rw-sig" title="Says this far more than anyone else">“${escapeHTML(item.signature)}”</span>` : ''}</span><span class="an-bar"><span style="--bar-value:${Math.max(4, Math.round(item.count / max * 100))}%;"></span></span></span>
            <span class="an-rank-count">${fmt(item.count)}</span>
            ${clickable && item.id ? '<i class="lucide ub-item-chevron" data-lucide="chevron-right"></i>' : ''}
          </div>`).join('')}</div>`;
      };
      const unit = r.isYear ? 'month' : 'day';
      const cloud = (items, cls = '') => items?.length ? `<div class="an-cloud ${cls}">${items.map(w => `<span class="an-word" title="${w.count.toLocaleString()} times${w.note ? ` · ${escapeHTML(w.note)}` : ''}">${rwEmoji(w.title)}<em>${w.note ? escapeHTML(w.note) : w.count.toLocaleString()}</em></span>`).join('')}</div>` : '';
      const plainEmoji = rwPlainEmoji(r);
      const periodWord = r.isYear ? 'year' : 'month';
      const highlights = [
        r.busiestDay ? ['calendar-heart', 'Busiest day', rwDay(r.busiestDay), `${r.busiestDayMessages.toLocaleString()} messages`] : null,
        r.peakHour != null ? ['clock', 'Most active', `around ${rwHour(r.peakHour)}`, 'when chat peaks'] : null,
        r.topChannels?.[0] ? ['hash', 'Busiest channel', r.topChannels[0].title, `${r.topChannels[0].count.toLocaleString()} messages`] : null,
        r.topVoiceChannels?.[0] ? ['volume-2', 'Favourite voice', r.topVoiceChannels[0].title, rwDuration(r.topVoiceChannels[0].count)] : null,
        r.topWords?.[0] ? ['quote', `Word of the ${periodWord}`, `“${r.topWords[0].title}”`, `${r.topWords[0].count.toLocaleString()} times${r.topWords[0].note ? ` · ${r.topWords[0].note}` : ''}`] : null,
        r.joins ? ['user-plus', 'New members', `+${r.joins}`, `${r.leaves || 0} left`] : null
      ].filter(Boolean);

      body.innerHTML = `
        <div class="rw-hero">
          <div class="rw-hero-kicker">${escapeHTML(r.guildName)} · Replay</div>
          <div class="rw-hero-title">${escapeHTML(r.periodTitle)}${r.isComplete ? '' : ' <span class="rw-so-far">so far</span>'}</div>
          <div class="rw-hero-stats">
            <div><strong>${r.messages.toLocaleString()}</strong><span>messages</span></div>
            <div><strong>${rwDuration(r.voiceSeconds)}</strong><span>in voice</span></div>
            <div><strong>${r.chattingMembers.toLocaleString()}</strong><span>people chatting</span></div>
            <div><strong>${r.activeDays}</strong><span>active days</span></div>
          </div>
          <div class="rw-hero-actions">
            <button id="rwPlay" class="rw-play" type="button" ${r.messages || r.voiceSeconds ? '' : 'disabled'}><i class="lucide" data-lucide="play"></i> Play Replay</button>
            <button id="rwPost" class="secondary-action rw-hero-secondary" type="button"><i class="lucide" data-lucide="send"></i> ${guildRecap?.channelID ? 'Post to Discord' : 'Set up recap drops'}</button>
          </div>
        </div>
        ${highlights.length ? `<div class="rw-highlights">${highlights.map(([icon, label, value, sub]) => `
          <div class="rw-highlight glass"><i class="lucide" data-lucide="${icon}"></i><span class="rw-hl-label">${label}</span><span class="rw-hl-value">${escapeHTML(value)}</span><span class="rw-hl-sub">${escapeHTML(sub)}</span></div>`).join('')}</div>` : ''}
        ${group(`By ${unit}`, `<div class="ub-group-card glass an-chart-card">${anColumnChart(r.timeline.map(b => ({ label: b.label, messages: b.messages, voice: b.voiceMinutes })), [
            { name: 'messages', color: '#bf5af2', value: b => b.messages }
          ], { height: 150 })}</div>`)}
        <div class="an-grid">
          ${group('Most talkative', ranked(r.topMembers, n => `${n.toLocaleString()} msgs`, { clickable: true }), `<span class="rw-hint">${r.topMembers?.some(m => m.signature) ? 'With the word that’s most them · ' : ''}Click someone for their Replay</span>`)}
          ${group('Most time in voice', ranked(r.topVoiceMembers, rwDuration, { clickable: true }))}
        </div>
        ${r.topWords?.length || plainEmoji.length || r.serverEmoji?.length || r.topMessage || r.topMessagePending ? group('What people said', `<div class="ub-group-card glass an-chart-card">
          ${r.topMessage ? `<div class="ub-row-title">Most liked message</div><div class="rw-quote">${rwCapital(rwSaid(r.topMessage))}</div><div class="ub-row-desc rw-quote-by">${escapeHTML(r.topMessage.author || 'Someone')} · ${r.topMessage.people.toLocaleString()} people reacted${rwOpenMessage(r.topMessage)}</div>`
            : r.topMessagePending ? '<div class="ub-row-title">Most liked message</div><div class="ub-row-desc">SwiftBot is still reading older reactions from Discord. Check back later.</div>' : ''}
          ${r.wordsAreDistinctive ? `<div class="ub-row-desc">What this ${periodWord} talked about more than usual, compared with everything else Rewind has archived. Everyday words score low however often they’re said.</div>` : ''}
          ${r.topWords?.length ? `<div class="ub-row-title">${r.wordsAreDistinctive ? 'Words' : 'Top words'}</div>${cloud(r.topWords)}` : ''}
          ${r.topPhrases?.length ? `<div class="ub-row-title">${r.wordsAreDistinctive ? 'Phrases' : 'Top phrases'}</div>${cloud(r.topPhrases)}` : ''}
          ${plainEmoji.length ? `<div class="ub-row-title">Top emoji</div>${cloud(plainEmoji, 'is-emoji')}` : ''}
          ${r.serverEmoji?.length ? `<div class="ub-row-title">Server emoji</div><div class="ub-row-desc">This server’s own, counted in messages and reactions.</div>${cloud(r.serverEmoji, 'is-emoji')}` : ''}
        </div>`) : ''}
        ${group('Phrase explorer', `<div class="ub-group-card glass an-chart-card">
          ${data.retainsContent ? `
            <form id="rwPhraseForm" class="rw-phrase-form">
              <label class="search-field rw-phrase-search"><i class="lucide" data-lucide="search"></i><input id="rwPhrase" type="search" placeholder="How often has someone said… e.g. gg guys" value="${escapeHTML(rewindState.phrase?.phrase || '')}" autocomplete="off"></label>
              <button class="primary-action" type="submit">Count</button>
            </form>
            <div id="rwPhraseResult">${rwPhraseHTML(rewindState.phrase)}</div>`
          : '<div class="ub-row-desc">Phrase search needs Rewind to keep message text. Switch on “Keep message text” in the SwiftBot app.</div>'}
        </div>`)}
        ${rwRecapDropsHTML(guildRecap)}
        ${archiveCard}
      `;

      body.querySelector('#rwPlay')?.addEventListener('click', () => openReplayStory(r));
      body.querySelector('#rwPost')?.addEventListener('click', () => guildRecap?.channelID ? confirmPostReplay(r, guildRecap) : body.querySelector('#rwDrops')?.scrollIntoView({ behavior: prefersReducedMotion() ? 'instant' : 'smooth', block: 'center' }));
      body.querySelectorAll('[data-member]').forEach(row => {
        const open = () => openPersonalReplay(row.dataset.member);
        row.addEventListener('click', open);
        row.addEventListener('keydown', e => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); open(); } });
      });
      body.querySelector('#rwPhraseForm')?.addEventListener('submit', async (e) => {
        e.preventDefault();
        const q = body.querySelector('#rwPhrase').value.trim();
        if (!q) return;
        const out = body.querySelector('#rwPhraseResult');
        out.innerHTML = '<div class="ub-row-desc">Searching the archive…</div>';
        try {
          const res = await SwiftBotAPI.request(`/api/rewind/phrase?guild=${encodeURIComponent(rewindState.guildID)}&q=${encodeURIComponent(q)}`);
          rewindState.phrase = res.ok ? await res.json() : null;
          out.innerHTML = rwPhraseHTML(rewindState.phrase) || '<div class="ub-row-desc">Couldn’t search right now.</div>';
          refreshIcons();
        } catch { out.innerHTML = '<div class="ub-row-desc">Couldn’t search right now.</div>'; }
      });
      bindRecapDrops(guildRecap);
      refreshIcons();
    }

    function rwPhraseHTML(p) {
      if (!p) return '';
      if (!p.total) return `<div class="rw-phrase-empty">“${escapeHTML(p.phrase)}” has never been said here. Searched ${p.scanned.toLocaleString()} messages.</div>`;
      const fmtDate = (d) => d ? new Date(d).toLocaleDateString(undefined, { day: 'numeric', month: 'short', year: 'numeric' }) : '—';
      const max = Math.max(...p.byUser.map(u => u.count), 1);
      return `
        <div class="rw-phrase-head">
          <div><span class="rw-phrase-big">${p.total.toLocaleString()}</span> ${p.total === 1 ? 'time' : 'times'} <span class="ub-row-desc">${p.messages !== p.total ? `in ${p.messages.toLocaleString()} messages, ` : ''}out of ${p.scanned.toLocaleString()} messages searched</span></div>
          <div class="ub-row-desc">First ${fmtDate(p.firstSeen)} · latest ${fmtDate(p.lastSeen)}${p.topChannel ? ` · mostly in ${escapeHTML(p.topChannel)}` : ''}</div>
        </div>
        ${rwPhraseChart(p.byMonth)}
        <div class="ub-row-title is-followup">Who says it most</div>
        <div class="rw-phrase-users">${p.byUser.map(u => `<div class="rw-phrase-user"><span>${escapeHTML(u.title)}</span><span class="an-bar"><span style="--bar-value:${Math.round(u.count / max * 100)}%;"></span></span><em>${u.count.toLocaleString()}</em></div>`).join('')}</div>`;
    }

    // Months while the phrase spans a year or two; whole years beyond that,
    // so a 2021–2026 archive isn't 60 bars of repeating month names.
    // The archive only lists months the phrase was said in, so gaps are
    // filled with zeros to keep the time axis honest.
    function rwPhraseChart(byMonth) {
      if (!byMonth?.length) return '';
      const counts = Object.fromEntries(byMonth.map(m => [m.title, m.count]));
      const [firstY, firstM] = byMonth[0].title.split('-').map(Number);
      const [lastY, lastM] = byMonth[byMonth.length - 1].title.split('-').map(Number);
      const points = [];
      if (lastY - firstY > 1) {
        for (let y = firstY; y <= lastY; y++) {
          points.push({ label: String(y), count: byMonth.filter(m => m.title.startsWith(`${y}-`)).reduce((sum, m) => sum + m.count, 0) });
        }
      } else {
        for (let y = firstY, mo = firstM; y < lastY || (y === lastY && mo <= lastM); mo === 12 ? (y++, mo = 1) : mo++) {
          const key = `${y}-${String(mo).padStart(2, '0')}`;
          const label = new Date(y, mo - 1, 1).toLocaleDateString(undefined, firstY !== lastY ? { month: 'short', year: '2-digit' } : { month: 'short' });
          points.push({ label, count: counts[key] || 0 });
        }
      }
      if (points.length < 2) return '';
      return anColumnChart(points, [{ name: 'times', color: '#bf5af2', value: b => b.count }], { height: 100 });
    }

    function rwRecapDropsHTML(g) {
      if (!g) return '';
      const recaps = rewindState.recaps || {};
      const sw = (id, label, on, disabled) => `<label class="switch"><input id="${id}" aria-label="${label}" type="checkbox" ${on ? 'checked' : ''} ${disabled ? 'disabled' : ''}><span class="switch-track"><span class="switch-knob"></span></span></label>`;
      const now = new Date();
      const nextMonthly = new Date(now.getFullYear(), now.getMonth() + 1, 1).toLocaleDateString(undefined, { day: 'numeric', month: 'long' });
      const scheduled = g.monthly || g.yearly;
      const progress = recaps.dmProgress && recaps.dmProgress.guildID === g.id ? recaps.dmProgress : null;
      const sending = progress && !progress.finishedAt;
      const deliveries = [g.channelID ? `posted in #${escapeHTML(g.channels.find(c => c.id === g.channelID)?.name || 'channel')}` : '', g.personalDMs ? (g.onlyDMActiveMembers !== false ? 'DMed to active members' : 'DMed to members who participated') : ''].filter(Boolean).join(' and ');
      return `
        <section class="ub-group" id="rwDrops">
          <div class="ub-group-head"><h2>Recap drops</h2></div>
          <div class="ub-group-card glass">
            <div class="ub-row">
              <div class="ub-row-text"><div class="ub-row-title">Monthly Replay</div><div class="ub-row-desc">Last month’s recap on the 1st at 9am${g.monthly ? ` · next on ${nextMonthly}` : ''}.</div></div>
              ${sw('rwDropMonthly', 'Monthly Replay', g.monthly)}
            </div>
            <div class="ub-row">
              <div class="ub-row-text"><div class="ub-row-title">Year Replay</div><div class="ub-row-desc">The whole year’s recap on 1 January at 9am.</div></div>
              ${sw('rwDropYearly', 'Year Replay', g.yearly)}
            </div>
            <div class="ub-row${scheduled ? '' : ' is-dimmed'}">
              <div class="ub-row-text"><div class="ub-row-title">Post the server Replay in</div><div class="ub-row-desc">The server-wide recap everyone sees.</div></div>
              <select id="rwDropChannel" class="field-select rw-picker" data-channel-picker aria-label="Channel for Replay posts"><option value="">Don’t post</option>${g.channels.map(c => `<option value="${escapeHTML(c.id)}" ${c.id === g.channelID ? 'selected' : ''}>#${escapeHTML(c.name)}</option>`).join('')}</select>
            </div>
            <div class="ub-row${scheduled ? '' : ' is-dimmed'}">
              <div class="ub-row-text">
                <div class="ub-row-title">DM members their own Replay</div>
                <div class="ub-row-desc">Eligible members get a personal recap: their messages, voice time, rank and how they compare with the period before. Each DM has a “Stop sending me Replays” button${recaps.dmOptOutCount ? ` · ${recaps.dmOptOutCount} ${recaps.dmOptOutCount === 1 ? 'member has' : 'members have'} turned them off` : ''}.</div>
              </div>
              ${sw('rwDropDMs', 'DM members their own Replay', g.personalDMs)}
            </div>
            <div class="ub-row">
              <div class="ub-row-text">
                <div class="ub-row-title">Only DM active members</div>
                <div class="ub-row-desc">Require at least 10 messages across 3 days in the last 30 days in this server, plus participation in the recap period. Voice alone doesn’t qualify. Applies to scheduled and manual sends. When off, anyone who posted or spent at least a minute in voice during the recap period can receive a DM.</div>
              </div>
              ${sw('rwDropActiveOnly', 'Only DM active members', g.onlyDMActiveMembers !== false)}
            </div>
            ${scheduled && !deliveries ? '<div class="ub-row"><div class="ub-row-text"><div class="ub-row-desc rw-warn">Choose a channel or turn on DMs, or nothing will be sent.</div></div></div>' : ''}
            <div class="ub-row">
              <div class="ub-row-text">
                <div class="ub-row-title">Send ${escapeHTML(rwPeriodLabel(rewindState.period))} DMs now</div>
                <div class="ub-row-desc">${sending ? `Sending… ${progress.processed ?? progress.sent} of ${progress.total}${progress.failed ? ` · ${progress.failed} with DMs closed` : ''}` : progress ? `Last run: ${progress.sent} sent${progress.failed ? `, ${progress.failed} had DMs closed` : ''}, ${escapeHTML(relativeTime(progress.finishedAt))}` : 'Send this period’s personal Replays right away, without waiting for the schedule.'}</div>
                ${sending ? `<span class="an-bar rw-progress"><span style="--bar-value:${Math.round((progress.processed ?? progress.sent) / Math.max(1, progress.total) * 100)}%;"></span></span>` : ''}
              </div>
              <button id="rwSendDMs" class="secondary-action" type="button" ${sending ? 'disabled' : ''}><i class="lucide" data-lucide="mail"></i> Send DMs</button>
            </div>
          </div>
          <p class="ub-help settings-host-note"><i class="lucide" data-lucide="refresh-cw"></i> ${recaps.catchUpAvailable
            ? `Rewind records messages as they’re posted, and catches up nightly at 4am on anything missed while SwiftBot was offline${recaps.lastCatchUpAt ? ` · last catch-up ${escapeHTML(relativeTime(recaps.lastCatchUpAt))}` : ''}.`
            : 'Nightly catch-up needs “Keep message text” switched on in the SwiftBot app; without it, messages posted while SwiftBot is offline aren’t counted.'}</p>
        </section>`;
    }

    function bindRecapDrops(g) {
      if (!g) return;
      const save = async (patch) => {
        const body = { guildID: g.id, channelID: g.channelID, monthly: g.monthly, yearly: g.yearly, personalDMs: g.personalDMs, onlyDMActiveMembers: g.onlyDMActiveMembers !== false, ...patch };
        try {
          await postJSON('/api/rewind/recaps/update', body);
          rewindState.recaps = null;
          await loadRewindReplay();
        } catch (error) {
          setMessage('Couldn’t save recap drops.', 'error');
          renderRewindView();
        }
      };
      document.getElementById('rwDropChannel')?.addEventListener('change', e => save({ channelID: e.target.value }));
      document.getElementById('rwDropMonthly')?.addEventListener('change', e => save({ monthly: e.target.checked }));
      document.getElementById('rwDropYearly')?.addEventListener('change', e => save({ yearly: e.target.checked }));
      document.getElementById('rwDropDMs')?.addEventListener('change', e => save({ personalDMs: e.target.checked }));
      document.getElementById('rwDropActiveOnly')?.addEventListener('change', e => save({ onlyDMActiveMembers: e.target.checked }));
      document.getElementById('rwSendDMs')?.addEventListener('click', () => confirmSendReplayDMs(g));
      // While DMs are going out, refresh progress every few seconds.
      const progress = rewindState.recaps?.dmProgress;
      SwiftBotLifecycle.clearViewTimers('rewind');
      if (progress && !progress.finishedAt && !rewindState.loading && !rewindState.failed) {
        SwiftBotLifecycle.setViewTimeout('rewind', async () => {
          const signal = rewindRequest.signal;
          try {
            const recaps = await SwiftBotAPI.getJSON('/api/rewind/recaps', { signal });
            if (!signal.aborted) {
              rewindState.recaps = recaps;
              renderRewindView();
            }
          } catch {
            if (!signal.aborted) readNotice(document.getElementById('rewindBody'), 'Replay progress', { stale: true, retry: () => loadRewind() });
          }
        }, 3000);
      }
    }

    async function confirmSendReplayDMs(g) {
      const label = rwPeriodLabel(rewindState.period);
      showModal('Send personal Replays?', '<div class="placeholder">Counting who’d get one…</div>', `
        <span id="rwDMHint" class="modal-hint"></span>
        <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
        <button id="rwDMConfirm" class="primary-action" type="button" disabled><i class="lucide" data-lucide="mail"></i> Send</button>
      `);
      refreshIcons();
      let count = 0;
      try {
        const r = await SwiftBotAPI.request(`/api/rewind/recipients?guild=${encodeURIComponent(g.id)}&period=${encodeURIComponent(rewindState.period)}`);
        count = (await r.json()).count || 0;
      } catch {}
      document.getElementById('modalBody').innerHTML = count
        ? `<p class="ub-help">SwiftBot will DM <strong>${count} ${count === 1 ? 'member' : 'members'}</strong> of ${escapeHTML(g.name)} their own <strong>${escapeHTML(label)}</strong> Replay. It sends one at a time, so a big server takes a few minutes. ${g.onlyDMActiveMembers !== false ? 'Only members with at least 10 messages across 3 days in the last 30 days qualify. ' : ''}Members who left the server or turned off Replay DMs are skipped, and each DM has a button to stop future ones.</p>`
        : `<p class="ub-help">No eligible members${g.onlyDMActiveMembers !== false ? ' meet the recent chat activity requirement' : ' participated'} for ${escapeHTML(label)}, so there’s nothing to send.</p>`;
      const confirm = document.getElementById('rwDMConfirm');
      confirm.disabled = !count;
      confirm.addEventListener('click', async () => {
        confirm.disabled = true;
        try {
          await postJSON('/api/rewind/recaps/dm', { guildID: g.id, period: rewindState.period });
          hideModal();
          setMessage(`Sending ${label} Replays to ${count} members…`, 'success');
          rewindState.recaps = null;
          await loadRewindReplay();
        } catch {
          confirm.disabled = false;
          document.getElementById('rwDMHint').textContent = 'A DM run is already in progress.';
        }
      });
    }

    function confirmPostReplay(r, g) {
      const channel = g.channels.find(c => c.id === g.channelID)?.name || 'the recap channel';
      showModal('Post this Replay?', `
        <p class="ub-help">SwiftBot will post the <strong>${escapeHTML(r.periodTitle)}</strong> Replay for ${escapeHTML(r.guildName)} to <strong>#${escapeHTML(channel)}</strong>${r.isComplete ? '' : `. ${escapeHTML(r.periodTitle)} isn’t over yet, so it’s a recap so far`}. Everyone in that channel will see it.</p>
        <div class="rw-post-preview">
          <div class="wf-preview"><div class="wf-preview-where">#${escapeHTML(channel)}</div>
            <div class="wf-message"><span class="wf-avatar is-bot"><i class="lucide" data-lucide="bot"></i></span>
              <div class="wf-message-main"><div class="wf-author">SwiftBot <span class="wf-bot-tag">APP</span></div>
                <div class="wf-embed" style="--embed:#bf5af2;"><div class="wf-embed-main">
                  <div class="wf-embed-title">📼 ${escapeHTML(r.guildName)} · ${escapeHTML(r.periodTitle)} Replay</div>
                  <div class="wf-embed-text">💬 <strong>${r.messages.toLocaleString()}</strong> messages from <strong>${r.chattingMembers}</strong> people<br>🔊 <strong>${rwDuration(r.voiceSeconds)}</strong> in voice${r.busiestDay ? `<br>📅 Busiest day: <strong>${escapeHTML(rwDay(r.busiestDay))}</strong>` : ''}</div>
                  <div class="wf-embed-footer">+ top members, channels, words and games</div>
                </div></div>
              </div>
            </div>
          </div>
        </div>
      `, `
        <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
        <button id="rwPostConfirm" class="primary-action" type="button"><i class="lucide" data-lucide="send"></i> Post</button>
      `);
      refreshIcons();
      document.getElementById('rwPostConfirm').addEventListener('click', async event => {
        const posted = await commitEditor(event.currentTarget,
          () => postJSON('/api/rewind/recaps/post', { guildID: g.id, period: r.periodKey }));
        if (posted) setMessage(`Posted the ${r.periodTitle} Replay to #${channel}.`, 'success');
      });
    }

    // One person's Replay as tiles and facts; used by the admin Rewind page
    // and by the member home.
    function personalReplayHTML(p, { note = '' } = {}) {
      // Same rule as PersonalReplay.topPercent (computed, so not in the JSON).
      const topPercent = p.rank && p.rankedMembers >= 10 ? Math.max(1, Math.ceil(p.rank / p.rankedMembers * 100)) : null;
      const tile = (icon, value, label) => `<div class="rw-me-tile"><i class="lucide" data-lucide="${icon}"></i><strong>${value}</strong><span>${label}</span></div>`;
      const emoji = [p.favouriteEmoji, p.favouriteServerEmoji].filter(Boolean);
      const companion = rwCompanion(p);
      const trend = (percent, what) => percent == null ? '' : `<div><i class="lucide" data-lucide="trending-up"></i> ${percent}% more ${what} than ${escapeHTML(p.previousPeriodTitle || 'before')}</div>`;
      return `
        <div class="rw-me">
          <div class="rw-me-head">
            <span class="rw-me-avatar">${escapeHTML((p.name || '?').charAt(0).toUpperCase())}</span>
            <div><div class="rw-hero-kicker">${escapeHTML(p.guildName)} · ${escapeHTML(p.periodTitle)}</div><div class="rw-me-name">${escapeHTML(p.name)}</div>
            ${p.rank ? `<div class="rw-me-rank">#${p.rank} of ${p.rankedMembers} most talkative${topPercent && topPercent <= 25 ? ` · top ${topPercent}%` : ''}</div>` : ''}</div>
          </div>
          <div class="rw-me-grid">
            ${tile('message-square', p.messages.toLocaleString(), 'messages')}
            ${tile('text', p.words.toLocaleString(), 'words')}
            ${tile('calendar-days', p.activeDays, 'active days')}
            ${tile('volume-2', rwDuration(p.voiceSeconds), `in voice${p.voiceRank ? ` · #${p.voiceRank}` : ''}`)}
            ${p.voiceSessions ? tile('timer', rwDuration(p.longestSessionSeconds), 'longest session') : ''}
          </div>
          <div class="rw-me-facts">
            ${p.busiestDay ? `<div><i class="lucide" data-lucide="flame"></i> Biggest day: <strong>${escapeHTML(rwDay(p.busiestDay))}</strong> · ${p.busiestDayMessages} messages</div>` : ''}
            ${companion ? `<div><i class="lucide" data-lucide="users"></i><span>Mostly with: <strong>${escapeHTML(companion.title)}</strong> · ${rwDuration(companion.count)} together</span></div>` : ''}
            ${p.favouriteVoiceChannel ? `<div><i class="lucide" data-lucide="house"></i> Favourite spot: <strong>${escapeHTML(p.favouriteVoiceChannel)}</strong></div>` : ''}
            ${p.messages ? `<div><i class="lucide" data-lucide="type"></i> About ${Math.round(p.words / Math.max(1, p.messages))} words a message</div>` : ''}
            ${p.topGame ? `<div><i class="lucide" data-lucide="gamepad-2"></i><span>Mostly playing: <strong>${escapeHTML(p.topGame.title)}</strong> · ${rwDuration(p.topGame.count)}${rwSince(p.gamesTrackedFrom)}</span></div>` : ''}
            ${p.rankClimb ? `<div><i class="lucide" data-lucide="trophy"></i><span>${p.rankClimb.from ? `Climbed from ${escapeHTML(p.rankClimb.from)} to` : 'Reached'} <strong>${escapeHTML(p.rankClimb.best)}</strong> in ${escapeHTML(p.rankClimb.game)}${rwSince(p.rankClimb.trackedFrom)}</span></div>` : ''}
            ${emoji.length ? `<div><i class="lucide" data-lucide="smile"></i><span>Favourite emoji: ${emoji.map(e => `${rwEmoji(e.title)} in ${e.count.toLocaleString()} messages`).join(' · ')}</span></div>` : ''}
            ${p.topMessage ? `<div><i class="lucide" data-lucide="heart"></i><span>Most liked message: ${rwSaid(p.topMessage)} · ${p.topMessage.people.toLocaleString()} people reacted${rwOpenMessage(p.topMessage)}</span></div>` : ''}
            ${trend(rwGrowth(p.messages, p.previousMessages), 'messages')}
            ${trend(rwGrowth(p.voiceSeconds, p.previousVoiceSeconds), 'time in voice')}
          </div>
          ${p.signatureWords?.length ? `<div class="rw-me-words">
            <div class="ub-row-title">${p.signatureWords.length > 1 ? 'Words' : 'A word'} that’s very ${escapeHTML((p.name || '').split(' ')[0] || 'them')}</div>
            <div class="ub-row-desc">Said far more than anyone else in ${escapeHTML(p.guildName)} this ${p.periodKey.length === 4 ? 'year' : 'month'}.</div>
            <div class="an-cloud">${[...p.signatureWords, ...(p.signaturePhrases || [])].map(w => `<span class="an-word" title="${w.count.toLocaleString()} times${w.note ? ` · ${escapeHTML(w.note)}` : ''}">${escapeHTML(w.title)}<em>${escapeHTML(w.note || w.count.toLocaleString())}</em></span>`).join('')}</div>
          </div>` : ''}
          ${note ? `<p class="ub-help">${note}</p>` : ''}
        </div>`;
    }

    async function openPersonalReplay(userID) {
      showModal('Replay', '<div class="placeholder">Loading…</div>', '<button class="secondary-action" type="button" data-action="hideModal">Close</button>', { wide: true });
      try {
        const res = await SwiftBotAPI.request(`/api/rewind/member?guild=${encodeURIComponent(rewindState.guildID)}&user=${encodeURIComponent(userID)}&period=${encodeURIComponent(rewindState.period)}`);
        const p = await res.json();
        document.getElementById('modalTitle') && (document.getElementById('modalTitle').textContent = `${p.name}’s Replay`);
        document.getElementById('modalBody').innerHTML = personalReplayHTML(p, {
          note: `This is what ${escapeHTML(p.name)} gets by DM when personal Replays go out. Members can also see theirs any time with <code>/replay</code>, or by signing in here when member sign-in is on.`
        });
        refreshIcons();
      } catch {
        document.getElementById('modalBody').innerHTML = '<div class="placeholder">Couldn’t load this Replay.</div>';
      }
    }

    // Full-screen, swipe-through Replay story.
    function openReplayStory(r) {
      const cards = [];
      const big = (n) => `<div class="rs-big">${n}</div>`;
      cards.push({ tone: 'violet', html: `<div class="rs-kicker">${escapeHTML(r.guildName)}</div><div class="rs-title">${escapeHTML(r.periodTitle)}<br>Replay</div><div class="rs-sub">${r.isComplete ? 'Let’s look back.' : 'So far, anyway.'}</div>` });
      if (r.messages) cards.push({ tone: 'blue', html: `<div class="rs-kicker">You all sent</div>${big(r.messages.toLocaleString())}<div class="rs-sub">messages, from ${r.chattingMembers} people, across ${r.activeDays} days.</div>` });
      if (r.busiestDay) cards.push({ tone: 'orange', html: `<div class="rs-kicker">The busiest day was</div><div class="rs-title">${escapeHTML(rwDay(r.busiestDay))}</div><div class="rs-sub">${r.busiestDayMessages.toLocaleString()} messages${r.peakHour != null ? `, and chat usually peaks around ${rwHour(r.peakHour)}` : ''}.</div>` });
      if (r.topMembers?.length) cards.push({ tone: 'pink', html: `<div class="rs-kicker">Most talkative</div><div class="rs-title">${escapeHTML(r.topMembers[0].title)}</div><div class="rs-sub">${r.topMembers[0].count.toLocaleString()} messages</div><ol class="rs-list" data-after-winner>${r.topMembers.slice(1, 5).map(m => `<li><span>${escapeHTML(m.title)}</span><em>${m.count.toLocaleString()}</em></li>`).join('')}</ol>` });
      if (r.voiceSeconds) cards.push({ tone: 'green', html: `<div class="rs-kicker">Time in voice</div>${big(rwDuration(r.voiceSeconds))}<div class="rs-sub">over ${r.voiceSessions.toLocaleString()} sessions${r.topVoiceMembers?.[0] ? `. <strong>${escapeHTML(r.topVoiceMembers[0].title)}</strong> was there the most, at ${rwDuration(r.topVoiceMembers[0].count)}` : ''}.</div>` });
      if (r.topChannels?.length) cards.push({ tone: 'teal', html: `<div class="rs-kicker">Where it happened</div><div class="rs-title">${escapeHTML(r.topChannels[0].title)}</div><ol class="rs-list" data-after-winner>${r.topChannels.slice(1, 4).map(c => `<li><span>${escapeHTML(c.title)}</span><em>${c.count.toLocaleString()}</em></li>`).join('')}</ol>` });
      if (r.topWords?.length) cards.push({ tone: 'indigo', html: `<div class="rs-kicker">Word of the ${r.isYear ? 'year' : 'month'}</div><div class="rs-title">“${escapeHTML(r.topWords[0].title)}”</div><div class="rs-sub">said ${r.topWords[0].count.toLocaleString()} times${r.topWords[0].note === 'new' ? ', and never before' : r.topWords[0].note ? `, ${escapeHTML(r.topWords[0].note.replace(' usual', ''))} as often as usual` : ''}</div>${rwPlainEmoji(r).length ? `<div class="rs-emoji">${rwPlainEmoji(r).slice(0, 5).map(e => `<span>${escapeHTML(e.title)}</span>`).join('')}</div>` : ''}` });
      if (r.serverEmoji?.length) cards.push({ tone: 'pink', html: `<div class="rs-kicker">Server emoji of the ${r.isYear ? 'year' : 'month'}</div>${big(rwEmoji(r.serverEmoji[0].title))}<div class="rs-sub">used ${r.serverEmoji[0].count.toLocaleString()} times, in messages and reactions.</div>${r.serverEmoji.length > 1 ? `<ol class="rs-list" data-after-winner>${r.serverEmoji.slice(1, 5).map(e => `<li><span>${rwEmoji(e.title)}</span><em>${e.count.toLocaleString()}</em></li>`).join('')}</ol>` : ''}` });
      if (r.topMessage) cards.push({ tone: 'orange', html: `<div class="rs-kicker">Most liked message</div><div class="rs-quote">${rwCapital(rwSaid(r.topMessage))}</div><div class="rs-sub"><strong>${escapeHTML(r.topMessage.author || 'Someone')}</strong> · ${r.topMessage.people.toLocaleString()} people reacted.</div>` });
      if (r.clipsByGame?.length || r.rankChanges?.length) cards.push({ tone: 'red', html: `<div class="rs-kicker">Games</div>${r.clipsByGame?.length ? `<div class="rs-title">${escapeHTML(r.clipsByGame[0].title)}</div><div class="rs-sub">${r.clipsByGame[0].count} clips recorded</div>` : ''}${r.rankChanges?.length ? `<ol class="rs-list">${r.rankChanges.slice(0, 3).map(c => `<li><span>${escapeHTML(c.name)}</span><em>${c.to - c.from >= 0 ? '+' : ''}${(c.to - c.from).toLocaleString()} SR</em></li>`).join('')}</ol>` : ''}` });
      if (r.joins) cards.push({ tone: 'blue', html: `<div class="rs-kicker">New faces</div>${big(`+${r.joins}`)}<div class="rs-sub">people joined the server.</div>` });
      cards.push({ tone: 'violet', html: `<div class="rs-kicker">That was</div><div class="rs-title">${escapeHTML(r.periodTitle)}</div><div class="rs-sub">Members can see their own Replay with <strong>/replay</strong>.</div>` });

      playReplayStory(cards, `${r.periodTitle} Replay`);
    }

    // A member's own Replay as a story.
    function openPersonalStory(p) {
      const big = (n) => `<div class="rs-big">${n}</div>`;
      const first = (p.name || '').split(' ')[0] || 'you';
      const cards = [{ tone: 'violet', html: `<div class="rs-kicker">${escapeHTML(p.guildName)}</div><div class="rs-title">${escapeHTML(first)}’s<br>${escapeHTML(p.periodTitle)}</div><div class="rs-sub">Here’s how you showed up.</div>` }];
      if (p.messages) cards.push({ tone: 'blue', html: `<div class="rs-kicker">You sent</div>${big(p.messages.toLocaleString())}<div class="rs-sub">messages, about ${p.words.toLocaleString()} words, across ${p.activeDays} days.</div>` });
      if (p.rank) cards.push({ tone: 'pink', html: `<div class="rs-kicker">Most talkative</div>${big(`#${p.rank}`)}<div class="rs-sub">out of ${p.rankedMembers} people chatting.</div>` });
      if (p.signatureWords?.length) {
        const w = p.signatureWords[0];
        cards.push({ tone: 'indigo', html: `<div class="rs-kicker">Your word</div><div class="rs-title">“${escapeHTML(w.title)}”</div><div class="rs-sub">${w.count.toLocaleString()} times${w.note === 'only you' ? ', and nobody else said it once' : w.note ? `, ${escapeHTML(w.note.replace(' everyone else', ''))} as often as everyone else` : ''}.</div>${p.signatureWords.length > 1 ? `<ol class="rs-list" data-after-winner>${p.signatureWords.slice(1, 4).map(x => `<li><span>${escapeHTML(x.title)}</span><em>${x.count.toLocaleString()}</em></li>`).join('')}</ol>` : ''}` });
      }
      const [emoji, runnerUp] = [p.favouriteEmoji, p.favouriteServerEmoji].filter(Boolean);
      if (emoji) cards.push({ tone: 'blue', html: `<div class="rs-kicker">Your emoji</div>${big(rwEmoji(emoji.title))}<div class="rs-sub">in ${emoji.count.toLocaleString()} messages.${runnerUp ? ` From the server’s own, it was ${rwEmoji(runnerUp.title)} in ${runnerUp.count.toLocaleString()}.` : ''}</div>` });
      if (p.topMessage) cards.push({ tone: 'teal', html: `<div class="rs-kicker">Your most liked message</div><div class="rs-quote">${rwCapital(rwSaid(p.topMessage))}</div><div class="rs-sub">${p.topMessage.people.toLocaleString()} people reacted.</div>` });
      if (p.busiestDay) cards.push({ tone: 'orange', html: `<div class="rs-kicker">Your biggest day</div><div class="rs-title">${escapeHTML(rwDay(p.busiestDay))}</div><div class="rs-sub">${p.busiestDayMessages.toLocaleString()} messages in one day.</div>` });
      if (p.voiceSeconds) cards.push({ tone: 'green', html: `<div class="rs-kicker">You spent</div>${big(rwDuration(p.voiceSeconds))}<div class="rs-sub">in voice${p.favouriteVoiceChannel ? `, mostly in <strong>${escapeHTML(p.favouriteVoiceChannel)}</strong>` : ''}. Your longest session was ${rwDuration(p.longestSessionSeconds)}.</div>` });
      const companion = rwCompanion(p);
      if (companion) cards.push({ tone: 'pink', html: `<div class="rs-kicker">Mostly with</div><div class="rs-title">${escapeHTML(companion.title)}</div><div class="rs-sub">${rwDuration(companion.count)} together in voice.</div>` });
      if (p.topGame) cards.push({ tone: 'red', html: `<div class="rs-kicker">Mostly playing</div><div class="rs-title">${escapeHTML(p.topGame.title)}</div><div class="rs-sub">for ${rwDuration(p.topGame.count)}${rwSince(p.gamesTrackedFrom)}.</div>` });
      if (p.rankClimb) cards.push({ tone: 'indigo', html: `<div class="rs-kicker">${escapeHTML(p.rankClimb.game)}</div><div class="rs-title">${escapeHTML(p.rankClimb.best)}</div><div class="rs-sub">${p.rankClimb.from ? `You climbed from ${escapeHTML(p.rankClimb.from)}` : 'Your best rank'}${rwSince(p.rankClimb.trackedFrom)}.</div>` });
      const growth = rwGrowth(p.messages, p.previousMessages);
      if (growth && p.previousPeriodTitle) cards.push({ tone: 'teal', html: `<div class="rs-kicker">Compared with ${escapeHTML(p.previousPeriodTitle)}</div>${big(`+${growth}%`)}<div class="rs-sub">more messages.</div>` });
      cards.push({ tone: 'violet', html: `<div class="rs-kicker">That was your</div><div class="rs-title">${escapeHTML(p.periodTitle)}</div><div class="rs-sub">See you in the next one.</div>` });
      playReplayStory(cards, `${first}’s ${p.periodTitle} Replay`);
    }

    function playReplayStory(cards, label) {
      let index = 0, timer = null;
      // Reduced motion: no timed advance; the reader steps through (audit M11).
      const autoAdvance = !prefersReducedMotion();
      // The member portal uses the null route and explicitly closes Replay on exit.
      const owner = SwiftBotLifecycle.getActiveView();
      const cancelAdvance = () => SwiftBotLifecycle.cancelViewTimer(owner, timer);
      const schedule = () => {
        cancelAdvance();
        if (autoAdvance) timer = SwiftBotLifecycle.setViewTimeout(owner, () => go(1), 7000);
      };
      const opener = document.activeElement;
      const overlay = document.createElement('div');
      overlay.className = 'rs-overlay';
      overlay.setAttribute('role', 'dialog');
      overlay.setAttribute('aria-modal', 'true');
      overlay.setAttribute('aria-label', label);
      const render = () => {
        const focused = overlay.contains(document.activeElement) ? document.activeElement.className.split(' ').find(c => /^rs-(prev|next|close)$/.test(c)) : null;
        const card = cards[index];
        overlay.innerHTML = `
          <div class="rs-card rs-${card.tone}">
            <div class="rs-progress">${cards.map((_, i) => `<span class="${i < index ? 'is-done' : i === index ? 'is-now' : ''}"></span>`).join('')}</div>
            <button class="rs-close" type="button" aria-label="Close"><i class="lucide" data-lucide="x"></i></button>
            <div class="rs-content">${card.html}</div>
            <button class="rs-nav rs-prev" type="button" aria-label="Previous" ${index ? '' : 'disabled'}><i class="lucide" data-lucide="chevron-left"></i></button>
            <button class="rs-nav rs-next" type="button" aria-label="Next"><i class="lucide" data-lucide="${index === cards.length - 1 ? 'check' : 'chevron-right'}"></i></button>
          </div>`;
        overlay.querySelector('.rs-close').onclick = close;
        overlay.querySelector('.rs-prev').onclick = () => go(-1);
        overlay.querySelector('.rs-next').onclick = () => go(1);
        refreshIcons();
        // Rebuilding the card replaces its buttons: keep focus on the same one.
        if (focused) {
          const again = overlay.querySelector('.' + focused);
          (again && !again.disabled ? again : overlay.querySelector('.rs-next')).focus();
        }
        schedule();
      };
      const go = (step) => {
        const next = index + step;
        if (next >= cards.length) return close();
        index = Math.max(0, next);
        render();
      };
      const onKey = (e) => {
        if (e.key === 'Tab') return trapFocus(e, overlay);
        if (e.key === 'Escape') close();
        else if (e.key === 'ArrowRight' || e.key === ' ') { e.preventDefault(); go(1); }
        else if (e.key === 'ArrowLeft') go(-1);
      };
      let touchX = null;
      overlay.addEventListener('touchstart', e => { touchX = e.touches[0].clientX; }, { passive: true });
      overlay.addEventListener('touchend', e => {
        if (touchX == null) return;
        const dx = e.changedTouches[0].clientX - touchX;
        if (Math.abs(dx) > 40) go(dx < 0 ? 1 : -1);
        touchX = null;
      });
      overlay.addEventListener('mouseenter', cancelAdvance);
      overlay.addEventListener('mouseleave', schedule);
      rewindState.closeStory = close;
      function close() {
        rewindState.closeStory = null;
        cancelAdvance();
        document.removeEventListener('keydown', onKey);
        overlay.remove();
        const target = opener?.isConnected ? opener : document.getElementById(opener?.id);
        target?.focus({ preventScroll: true });
      }
      document.addEventListener('keydown', onKey);
      document.body.appendChild(overlay);
      render();
      overlay.querySelector('.rs-next')?.focus();
    }
