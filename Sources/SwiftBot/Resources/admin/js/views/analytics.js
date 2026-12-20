let analyticsSeries = 'voice';
const { anColumnChart, renderAnalyticsView, loadAnalytics } = (() => {
    let dashboardAnalytics = null;
    // Round axis maximum and step: 0, 10, 20, 30 rather than 0, 9.5, 19…
    function anNiceScale(max, tickCount = 4) {
      if (max <= 0) return { max: 4, step: 1 };
      const rough = max / tickCount;
      const magnitude = Math.pow(10, Math.floor(Math.log10(rough)));
      const step = [1, 2, 2.5, 5, 10].map(m => m * magnitude).find(s => s >= rough) || 10 * magnitude;
      return { max: Math.ceil(max / step) * step, step };
    }

    function anCompact(n) {
      return Math.abs(n) >= 10000 ? `${Math.round(n / 1000)}k` : Math.abs(n) >= 1000 ? `${(n / 1000).toFixed(1).replace(/\.0$/, '')}k` : `${n}`;
    }

    // Column chart for one or two series, with a y-axis and gridlines.
    // Bars keep a sensible width instead of filling their slot; values show
    // above the bars when there are few of them, and on hover otherwise.
    function anColumnChart(buckets, series, { height = 160, highlight = -1, labelEvery } = {}) {
      const values = buckets.flatMap(b => series.map(sr => sr.value(b)));
      const scale = anNiceScale(Math.max(0, ...values));
      const ticks = [];
      for (let v = 0; v <= scale.max + 1e-9; v += scale.step) ticks.push(v);
      const showValues = buckets.length <= 12;
      const narrow = typeof window !== 'undefined' && window.innerWidth <= 520;
      const every = labelEvery || (buckets.length > 14 ? Math.ceil(buckets.length / (narrow ? 4 : 7)) : 1);
      const pct = (v) => (v / scale.max) * 100;
      return `
        <div class="an-chart" style="--chart-h:${height}px;">
          <div class="an-yaxis">${ticks.map(t => `<span style="--tick:${pct(t)}%;">${anCompact(t)}</span>`).join('')}</div>
          <div class="an-plot">
            ${ticks.map(t => `<span class="an-gridline${t === 0 ? ' is-base' : ''}" style="--tick:${pct(t)}%;"></span>`).join('')}
            <div class="an-cols" style="--cols:${buckets.length};">
              ${buckets.map((b, i) => `
                <div tabindex="0" class="an-col${i === highlight ? ' is-highlight' : ''}" data-tooltip="${escapeHTML(b.label)} · ${series.map(sr => `${escapeHTML(sr.value(b).toLocaleString())} ${escapeHTML(sr.name)}`).join(' · ')}">
                  ${series.map(sr => {
                    const v = sr.value(b);
                    return `<span class="an-col-bar${series.length > 1 ? ' is-paired' : ''}" style="--h:${pct(v)}%;--c:${sr.color};">${showValues && v ? `<em>${escapeHTML(anCompact(v))}</em>` : ''}</span>`;
                  }).join('')}
                </div>`).join('')}
            </div>
          </div>
        </div>
        <div class="an-cols-axis${buckets.length > 14 ? ' is-dense' : ''}" style="--cols:${buckets.length};">
          ${buckets.map((b, i) => {
            const last = buckets.length - 1;
            // Always label the last column; skip a regular label that would crowd it.
            const show = i === last || (i % every === 0 && last - i >= (narrow ? every : Math.ceil(every / 2)));
            return `<span>${show ? escapeHTML(b.label) : ''}</span>`;
          }).join('')}
        </div>`;
    }

    // anDuration / anTrend are provided by /js/utils.js.

    // A small line per tracked player, from Game Tracker's rank readings.
    function anSparkline(points) {
      if (points.length < 2) return '';
      const w = 160, h = 36, pad = 3;
      const scores = points.map(p => p.score);
      const min = Math.min(...scores), max = Math.max(...scores), span = Math.max(1, max - min);
      const t0 = new Date(points[0].date).getTime(), t1 = new Date(points[points.length - 1].date).getTime();
      const xs = points.map(p => pad + (w - 2 * pad) * ((new Date(p.date).getTime() - t0) / Math.max(1, t1 - t0)));
      const ys = points.map(p => h - pad - (h - 2 * pad) * ((p.score - min) / span));
      const d = xs.map((x, i) => `${i ? 'L' : 'M'}${x.toFixed(1)} ${ys[i].toFixed(1)}`).join(' ');
      const up = scores[scores.length - 1] >= scores[0];
      return `<svg class="an-spark" viewBox="0 0 ${w} ${h}" preserveAspectRatio="none" aria-hidden="true"><path d="${d}" fill="none" stroke="${up ? '#30d158' : '#ff453a'}" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/></svg>`;
    }

    // Community analytics over the chosen period: who's around, when, and
    // what they use. Bot health lives on the Overview and the event feed on
    // Activity, so neither is here.
    function renderAnalyticsView() {
      document.querySelectorAll('#analyticsPeriod [data-period]').forEach(btn => {
        btn.classList.toggle('active', btn.dataset.period === analyticsPeriod);
        btn.setAttribute('aria-pressed', String(btn.dataset.period === analyticsPeriod));
        if (!btn.dataset.bound) {
          btn.dataset.bound = 'true';
          btn.addEventListener('click', () => loadAnalytics(btn.dataset.period));
        }
      });
      bindChoiceKeys(document.getElementById('analyticsPeriod'));
      if (!dashboardAnalytics) return;
      const data = dashboardAnalytics;
      const community = data.community || {};
      const p = data.period;
      const updated = document.getElementById('analyticsUpdated');
      if (updated) updated.textContent = `Updated ${relativeTime(data.generatedAt) || 'just now'}`;
      const body = document.getElementById('analyticsBody');
      const pulse = document.getElementById('analyticsPulse');
      if (!body || !pulse) return;
      if (!p) {
        pulse.innerHTML = '';
        body.innerHTML = '<div class="placeholder">Analytics are waiting for activity.</div>';
        return;
      }
      const t = p.totals;
      const net = t.joins - t.leaves;

      const stat = (label, value, detail) => `
        <article class="an-stat glass">
          <div class="an-stat-label">${label}</div>
          <div class="an-stat-value" title="${escapeHTML(String(value))}">${value}</div>
          <div class="an-stat-detail">${detail}</div>
        </article>`;
      pulse.innerHTML = [
        stat('Voice time', anDuration(t.voiceSeconds), `${p.label} ${anTrend(t.voiceSeconds, t.previousVoiceSeconds)}`),
        stat('Voice sessions', t.voiceSessions.toLocaleString(), `avg ${anDuration(t.averageSessionSeconds)} ${anTrend(t.voiceSessions, t.previousVoiceSessions)}`),
        p.messagesAvailable ? stat('Messages', t.messages.toLocaleString(), `${p.label} ${anTrend(t.messages, t.previousMessages)}`) : '',
        stat('Commands', t.commands.toLocaleString(), t.failedCommands ? `${t.failedCommands} failed` : 'none failed'),
        stat('New members', `${net >= 0 ? '+' : ''}${net}`, `${t.joins} joined · ${t.leaves} left`)
      ].join('');

      const group = (title, inner, action = '') => `
        <section class="ub-group">
          <div class="ub-group-head"><h2>${title}</h2>${action}</div>
          ${inner}
        </section>`;
      const emptyCard = (text) => `<div class="ub-group-card glass"><div class="ub-row"><div class="ub-row-text"><div class="ub-row-desc">${text}</div></div></div></div>`;
      const rankedList = (items, unit, emptyText, fmt = (n) => n.toLocaleString()) => {
        if (!items?.length) return emptyCard(emptyText);
        const max = Math.max(...items.map(i => i.count), 1);
        return `<div class="ub-list glass">${items.map((item, i) => `
          <div class="ub-item an-rank">
            <span class="an-rank-n">${i + 1}</span>
            <span class="ub-item-text">
              <span class="ub-item-title">${escapeHTML(item.title)}${item.badge || ''}</span>
              <span class="an-bar"><span style="--bar-value:${Math.max(4, Math.round(item.count / max * 100))}%;"></span></span>
            </span>
            <span class="an-rank-count">${fmt(item.count)}${unit ? ` ${unit(item.count)}` : ''}</span>
          </div>`).join('')}</div>`;
      };

      // Activity chart with a series switch.
      const seriesDefs = {
        voice: { name: 'voice sessions', color: 'var(--accent, #0a84ff)', value: b => b.voiceSessions },
        messages: { name: 'messages', color: '#30d158', value: b => b.messages },
        commands: { name: 'commands', color: '#bf5af2', value: b => b.commands }
      };
      if (!p.messagesAvailable && analyticsSeries === 'messages') analyticsSeries = 'voice';
      const seriesTabs = Object.entries(seriesDefs)
        .filter(([id]) => id !== 'messages' || p.messagesAvailable)
        .map(([id, def]) => `<button type="button" data-series="${id}" aria-pressed="${analyticsSeries === id}" class="${analyticsSeries === id ? 'active' : ''}">${def.name.replace(/^./, c => c.toUpperCase())}</button>`).join('');
      const hours = analyticsSeries === 'messages' ? p.hourlyMessages : p.hourlyVoice;
      const maxHour = Math.max(...hours, 0);
      const peakIndex = hours.indexOf(maxHour);
      const hourLabel = (h) => `${h % 12 || 12}${h < 12 ? 'am' : 'pm'}`;
      const busiest = p.buckets.reduce((best, b) => seriesDefs[analyticsSeries].value(b) > seriesDefs[analyticsSeries].value(best) ? b : best, p.buckets[0]);

      const inVoice = community.inVoice || [];
      const since = (d) => anDuration((Date.now() - new Date(d).getTime()) / 1000);

      const highlights = [
        p.streak ? `<div class="an-highlight"><i class="lucide" data-lucide="flame"></i><span><strong>${escapeHTML(p.streak.name)}</strong> has been in voice ${p.streak.days} days in a row</span></div>` : '',
        busiest && seriesDefs[analyticsSeries].value(busiest) ? `<div class="an-highlight"><i class="lucide" data-lucide="calendar-check"></i><span>Busiest ${p.period === '365d' ? 'month' : 'day'}: <strong>${escapeHTML(busiest.label)}</strong> · ${seriesDefs[analyticsSeries].value(busiest).toLocaleString()} ${seriesDefs[analyticsSeries].name}</span></div>` : '',
        maxHour ? `<div class="an-highlight"><i class="lucide" data-lucide="clock"></i><span>Most active around <strong>${hourLabel(peakIndex)}</strong></span></div>` : ''
      ].filter(Boolean).join('');

      const voiceUsers = (p.topVoiceUsers || []).map(u => ({ title: u.name, count: u.seconds, badge: u.inVoiceNow ? ' <span class="badge an-live">In voice</span>' : '' }));
      const textChannels = p.messagesAvailable && p.messageChannels?.length ? p.messageChannels : (community.topChannels || []);
      const words = p.topWords?.length ? `<div class="an-cloud">${p.topWords.map(w => `<span class="an-word" title="${w.count.toLocaleString()} times">${escapeHTML(w.title)}<em>${w.count.toLocaleString()}</em></span>`).join('')}</div>` : '';
      const emoji = p.topEmoji?.length ? `<div class="an-cloud is-emoji">${p.topEmoji.map(e => `<span class="an-word" title="${e.count.toLocaleString()} times">${escapeHTML(e.title)}<em>${e.count.toLocaleString()}</em></span>`).join('')}</div>` : '';

      body.innerHTML = `
        ${group(`Activity · ${escapeHTML(p.label)}`, `
          <div class="ub-group-card glass an-chart-card">
            <div class="an-chart-head"><div class="segmented an-series" role="group" aria-label="Chart series">${seriesTabs}</div></div>
            ${anColumnChart(p.buckets, [seriesDefs[analyticsSeries]], { height: 170 })}
            <div class="an-chart-head is-followup"><span class="ub-row-title">By hour of day</span>${maxHour ? `<span class="ub-row-desc">Peak around ${hourLabel(peakIndex)}</span>` : ''}</div>
            ${maxHour ? anColumnChart(
                hours.map((count, h) => ({ label: hourLabel(h), count })),
                [{ name: analyticsSeries === 'messages' ? 'messages' : 'voice sessions', color: seriesDefs[analyticsSeries].color, value: b => b.count }],
                { height: 110, highlight: peakIndex, labelEvery: 6 }
              )
              : '<div class="ub-row-desc">Nothing yet for this period.</div>'}
            ${highlights ? `<div class="an-highlights">${highlights}</div>` : ''}
          </div>`)}
        ${!p.messagesAvailable ? `
          <div class="ub-notice glass" style="--notice:#0a84ff;"><i class="lucide" data-lucide="message-square"></i>
            <span><strong>${p.rewindEnabled ? 'Message stats appear as Rewind archives messages.' : 'Turn on Rewind to see message stats.'}</strong><br>Rewind keeps daily message counts, so Analytics can show messages, top posters and busiest channels. <button type="button" class="cmd-row-link" data-open-view="rewind">Open Rewind</button></span>
          </div>` : ''}
        ${group(`In voice right now${inVoice.length ? ` · ${inVoice.length}` : ''}`, inVoice.length ? `
          <div class="ub-list glass">${inVoice.map(v => `
            <div class="ub-item an-voice">
              <span class="gt-avatar" aria-hidden="true">${escapeHTML((v.username || '?').charAt(0).toUpperCase())}</span>
              <span class="ub-item-text"><span class="ub-item-title">${escapeHTML(v.username)}</span><span class="ub-item-sub">🔊 ${escapeHTML(v.channelName)}</span></span>
              <span class="an-rank-count">for ${since(v.since)}</span>
            </div>`).join('')}</div>` : emptyCard('Nobody’s in voice right now.'))}
        <div class="an-grid">
          ${group('Top voice users', rankedList(voiceUsers, null, 'No voice sessions in this period.', anDuration))}
          ${group('Voice channels', rankedList(p.voiceChannels, null, 'No voice sessions in this period.', (m) => anDuration(m * 60)))}
          ${p.messagesAvailable ? group('Top posters', rankedList(p.topPosters, n => n === 1 ? 'message' : 'messages', 'No messages in this period.')) : ''}
          ${group('Busiest text channels', rankedList(textChannels, n => p.messagesAvailable ? (n === 1 ? 'message' : 'messages') : (n === 1 ? 'command' : 'commands'), 'No channel activity yet.'))}
          ${group('Top commands', rankedList(p.topCommands, n => n === 1 ? 'use' : 'uses', 'No commands in this period.'))}
          ${group('Most active with commands', rankedList(p.topCommandUsers, n => n === 1 ? 'command' : 'commands', 'Nobody ran a command in this period.'))}
        </div>
        ${words || emoji ? group('What people are saying', `<div class="ub-group-card glass an-chart-card">${words ? `<div class="ub-row-title">Most used words</div>${words}` : ''}${emoji ? `<div class="ub-row-title">Most used emoji</div>${emoji}` : ''}</div>`) : ''}
        ${group('Member growth', `
          <div class="ub-group-card glass an-chart-card">
            <div class="an-chart-head">
              <span class="ub-row-title">${net >= 0 ? '+' : ''}${net} members</span>
              <span class="an-legend"><span style="--c:#30d158;"></span>Joined ${t.joins}<span style="--c:#ff453a;"></span>Left ${t.leaves}</span>
            </div>
            ${t.joins || t.leaves ? anColumnChart(p.buckets, [
              { name: 'joined', color: '#30d158', value: b => b.joins },
              { name: 'left', color: '#ff453a', value: b => b.leaves }
            ], { height: 110 }) : '<div class="ub-row-desc">No joins or leaves recorded in this period. Counting started with this version of SwiftBot.</div>'}
          </div>`)}
        <div class="an-grid">
          ${(p.rankSeries || []).length ? group('Ranked progress', `<div class="ub-list glass">${p.rankSeries.map(series => {
            const first = series.points[0], last = series.points[series.points.length - 1];
            const change = last.score - first.score;
            return `
              <div class="ub-item an-rank">
                <span class="ub-item-text">
                  <span class="ub-item-title">${escapeHTML(series.name)}</span>
                  <span class="ub-item-sub">${escapeHTML(series.game)}${last.rankName ? ` · ${escapeHTML(last.rankName)}` : ''}</span>
                </span>
                ${anSparkline(series.points)}
                <span class="an-rank-count"><strong>${last.score.toLocaleString()}</strong><br>${change ? `<span class="${change > 0 ? 'an-up' : 'an-down'}">${change > 0 ? '+' : ''}${change.toLocaleString()}</span>` : 'no change'}</span>
              </div>`;
          }).join('')}</div>`) : ''}
          ${(p.clipsByGame || []).length ? group('Clips recorded', rankedList([...p.clipsByGame].sort((a, b) => (b.count || 0) - (a.count || 0)), n => n === 1 ? 'clip' : 'clips', '')) : ''}
        </div>
        ${(data.insights || []).length ? group('Insights', `<div class="ub-list glass">${data.insights.map(item => `
          <div class="ub-item an-insight">
            <span class="ub-item-icon" style="--brand:#a855f7;"><i class="lucide" data-lucide="sparkles"></i></span>
            <span class="ub-item-text"><span class="ub-item-title">${escapeHTML(item.title)}</span><span class="ub-item-sub">${escapeHTML(item.body)}</span></span>
          </div>`).join('')}</div>`) : ''}
      `;
      if (body.querySelector('.an-series')) bindChoiceKeys(body.querySelector('.an-series'));
      body.querySelectorAll('[data-series]').forEach(btn => btn.addEventListener('click', () => { analyticsSeries = btn.dataset.series; renderAnalyticsView(); body.querySelector('[data-series].active')?.focus({ preventScroll: true }); }));
      body.querySelectorAll('[data-open-view]').forEach(btn => btn.addEventListener('click', () => selectView(btn.dataset.openView)));
      refreshIcons();
    }

    let analyticsPeriod = (() => {
      try { const v = localStorage.getItem('swiftbot.analytics.period'); return ['7d', '30d', '365d'].includes(v) ? v : '7d'; } catch { return '7d'; }
    })();
    let analyticsRequest;
    async function loadAnalytics(period = analyticsPeriod) {
      const pulse = document.getElementById('analyticsPulse');
      analyticsRequest?.abort();
      analyticsRequest = new AbortController();
      const { signal } = analyticsRequest;
      readNotice(pulse, 'analytics');
      try {
        const data = await SwiftBotAPI.getJSON(`/api/analytics?period=${encodeURIComponent(period)}`, {
          channel: 'analytics', signal, fallbackError: 'Analytics unavailable'
        });
        if (signal.aborted) return;
        if (!data || (data.period && data.period.period !== period)) throw new Error('Unexpected analytics period');
        dashboardAnalytics = window.dashboardAnalytics = data;
        analyticsPeriod = period;
        try { localStorage.setItem('swiftbot.analytics.period', period); } catch {}
        readNotice(pulse);
        renderAnalyticsView();
        return data;
      } catch (error) {
        if (signal.aborted || error.stale) return;
        readNotice(pulse, 'analytics', { stale: !!dashboardAnalytics, retry: () => loadAnalytics(period) });
      }
    }

    return { anColumnChart, renderAnalyticsView, loadAnalytics };
})();
