    // ---- Member home ----
    // A launcher of apps (Replay, Clips); each opens its own view. Everything
    // comes from /api/member/*, which the server scopes to this person.
    const memberContent = document.getElementById('memberContent');
    let memberState = { view: 'home' };
    const MEMBER_APPS = [
      { id: 'replay', title: 'Replay', icon: 'rotate-ccw', gradient: 'rewind' },
      { id: 'clips', title: 'Clips', icon: 'clapperboard', gradient: 'recordings' },
      { id: 'expressions', title: 'Expressions', icon: 'smile', gradient: 'expressions' }
    ];

    function resetMemberHome() {
      if (memberState.view === 'expressions') memberExpressions.stop();
      if (memberState.view === 'replay') rewindState.closeStory?.();
      SwiftBotStore.nextRequestToken('member');
      memberState = { view: 'home', clipLayout: 'games', clipGame: '' };
      memberContent.removeAttribute('aria-busy');
      memberContent.replaceChildren();
      document.getElementById('memberAvatar').removeAttribute('src');
      document.getElementById('memberName').textContent = '';
    }

    function showMemberHome() {
      resetMemberHome();
      try {
        if (localStorage.getItem('swiftbot.member.clipLayout') === 'recent') memberState.clipLayout = 'recent';
      } catch {}
      showSurface('member');
      const name = currentUser.globalName || currentUser.username || 'there';
      document.getElementById('memberName').textContent = name;
      document.getElementById('memberAvatar').src = document.getElementById('sidebarAvatar')?.getAttribute('src') || '';
      const botName = getCachedBotName() || authOptions.botName || 'SwiftBot';
      document.getElementById('memberBotName').textContent = botName;
      document.title = `${name} · ${botName}`;
      openMemberView('home');
    }

    function openMemberView(view) {
      const previous = memberState.view;
      if (memberState.view === 'expressions') memberExpressions.stop();
      if (memberState.view === 'replay') rewindState.closeStory?.();
      SwiftBotStore.nextRequestToken('member');
      memberState.view = view;
      document.getElementById('memberBack').classList.toggle('hidden', view === 'home');
      document.getElementById('memberHome').scrollTop = 0;
      memberContent.removeAttribute('aria-busy');
      memberContent.replaceChildren();
      if (view === 'expressions') return loadMemberExpressions();
      if (view === 'replay') return loadMemberReplay();
      if (view === 'clips') {
        if (memberState.clips) {
          renderMemberClips();
          focusMemberTitle();
        }
        return loadMemberClips();
      }
      renderMemberLauncher();
      if (previous !== 'home') memberContent.querySelector(`[data-member-app="${previous}"]`)?.focus();
    }

    function updateMemberLabels() {
      if (memberState.view !== 'home') return;
      const title = memberState.data?.replay?.periodTitle;
      const count = memberState.clipCount;
      if (title) memberContent.querySelector('[data-member-app=replay] .member-app-sub').textContent =
        title === String(new Date().getFullYear()) ? title + ' so far' : title;
      if (count != null) memberContent.querySelector('[data-member-app=clips] .member-app-sub').textContent =
        count ? plural(count, 'clip') + ' you’re in' : 'No clips yet';
    }

    function renderMemberLauncher() {
      const first = (currentUser.globalName || currentUser.username || '').split(' ')[0];
      memberContent.innerHTML = `
        <section class="member-hero">
          <div>
            <h1>Hi ${escapeHTML(first || 'there')} 👋</h1>
            <p>What would you like to look at?</p>
          </div>
        </section>
        <div class="member-apps">
          ${MEMBER_APPS.map(app => `
            <button class="member-app" type="button" data-member-app="${app.id}">
              <span class="member-app-icon" style="${homeGradientStyle(app.gradient)}"><i class="lucide" data-lucide="${app.icon}"></i></span>
              <span class="member-app-title">${app.title}</span>
              <span class="member-app-sub">${app.id === 'replay' ? 'Your year on the server' : app.id === 'clips' ? 'Clips you’re in' : 'Submit and vote'}</span>
            </button>`).join('')}
        </div>`;
      memberContent.querySelectorAll('[data-member-app]').forEach(b => b.addEventListener('click', () => openMemberView(b.dataset.memberApp)));
      refreshIcons();
      updateMemberLabels();

      // Only update the two labels. Replacing the buttons loses focus and repeats the other read.
      const state = memberState;
      if (state.clipCount == null && !state.countRequest) {
        state.countRequest = SwiftBotAPI.getJSON('/api/member/clips?pageSize=1').then(data => {
          if (state !== memberState || state.clipCount != null) return;
          state.clipCount = data.totalItems;
          updateMemberLabels();
        }).catch(() => {}).finally(() => { state.countRequest = null; });
      }
      if (!state.data && !state.replayRequest) {
        state.replayRequest = SwiftBotAPI.getJSON('/api/member/replay');
        state.replayRequest.then(data => {
          if (state !== memberState || state.view !== 'home' || state.data) return;
          state.data = data;
          updateMemberLabels();
        }).catch(() => { state.replayRequest = null; });
      }
    }

    // Both tabs share one content region. Navigating, signing out or starting another
    // read invalidates the previous result, including any delayed failure.
    async function readMemberPage(name, read, commit, retry) {
      const token = SwiftBotStore.nextRequestToken('member');
      const current = () => SwiftBotStore.isLatestRequest('member', token);
      const cached = !!memberContent.querySelector('h1');
      const retrying = document.activeElement?.closest('#memberContentReadNotice');
      memberContent.setAttribute('aria-busy', 'true');
      readNotice(memberContent);
      if (!cached) memberContent.innerHTML = `<div class="placeholder" role="status">Loading ${name}…</div>`;
      let data;
      try {
        data = await read();
        if (!data) throw new Error('Empty response');
      } catch {
        if (!current()) return;
        if (!cached) memberContent.replaceChildren();
        const notice = readNotice(memberContent, name, { retry, stale: cached });
        memberContent.prepend(notice);
        notice.querySelector('button').focus();
        return;
      } finally {
        if (current()) memberContent.removeAttribute('aria-busy');
      }
      if (!current()) return;
      const focusID = memberContent.contains(document.activeElement) && document.activeElement.id;
      const readingHeading = document.activeElement?.matches('#memberContent h1');
      commit(data);
      if (memberContent.contains(document.activeElement)) return;
      const focus = focusID && document.getElementById(focusID);
      if (focus && memberContent.contains(focus)) focus.focus({ preventScroll: true });
      else if (!cached || retrying || readingHeading) focusMemberTitle();
    }

    function focusMemberTitle() {
      const heading = memberContent.querySelector('h1');
      heading.tabIndex = -1;
      heading.focus({ preventScroll: true });
    }

    function loadMemberExpressions(guild = '') {
      if (memberState.view !== 'expressions') return;
      return readMemberPage('Expressions',
        () => SwiftBotAPI.getJSON('/api/member/expressions?guild=' + encodeURIComponent(guild), { timeoutMs: 15000 }),
        board => memberExpressions.render(board, memberContent, (id = board.guildID) => loadMemberExpressions(id)),
        () => loadMemberExpressions(guild));
    }

    function loadMemberReplay(guild = memberState.data?.guildID, period = memberState.data?.periodKey) {
      const params = new URLSearchParams();
      if (guild) params.set('guild', guild);
      if (period) params.set('period', period);
      // Consume the launcher's initial result once, even if it has already settled.
      const initial = memberState.replayRequest;
      memberState.replayRequest = null;
      return readMemberPage('your Replay',
        () => initial || SwiftBotAPI.getJSON(`/api/member/replay?${params}`),
        data => { memberState.data = data; renderMemberReplay(); },
        () => loadMemberReplay(guild, period));
    }

    function renderMemberReplay() {
      const d = memberState.data;
      const years = d.periods.filter(p => p.length === 4);
      const periodSelect = d.periods.length ? `
        <select id="memberPeriod" class="field-select" aria-label="Period">
          ${years.map(y => `
            <option value="${escapeHTML(y)}" ${d.periodKey === y ? 'selected' : ''}>${escapeHTML(y)} · whole year</option>
            ${d.periods.filter(m => m.length > 4 && m.startsWith(y)).map(m => `<option value="${escapeHTML(m)}" ${d.periodKey === m ? 'selected' : ''}>${escapeHTML(rwPeriodLabel(m))}</option>`).join('')}`).join('')}
        </select>` : '';
      const guildSelect = d.guilds.length > 1 ? `
        <select id="memberGuild" class="field-select" aria-label="Server">
          ${d.guilds.map(g => `<option value="${escapeHTML(g.id)}" ${g.id === d.guildID ? 'selected' : ''}>${escapeHTML(g.name)}</option>`).join('')}
        </select>` : '';

      let body;
      if (!d.rewindEnabled) {
        body = '<div class="ub-empty glass"><div class="ub-empty-title">Replay isn’t switched on yet</div><div class="ub-empty-sub">Once the server’s admins turn on Rewind, your Replay shows up here.</div></div>';
      } else if (!d.replay) {
        body = '<div class="ub-empty glass"><div class="ub-empty-title">Nothing to show yet</div><div class="ub-empty-sub">SwiftBot starts counting from when Rewind was switched on. Check back after you’ve chatted or hung out in voice.</div></div>';
      } else if (!d.replay.messages && !d.replay.voiceSeconds) {
        body = `<div class="ub-empty glass"><div class="ub-empty-title">Quiet ${d.replay.periodTitle.length === 4 ? 'year' : 'month'}</div><div class="ub-empty-sub">SwiftBot didn’t see you chat or join voice in ${escapeHTML(d.replay.periodTitle)}. Try another period.</div></div>`;
      } else {
        body = `<section class="glass member-card">${personalReplayHTML(d.replay)}</section>`;
      }

      memberContent.innerHTML = `
        <section class="member-hero">
          <div>
            <div class="member-kicker">${escapeHTML(d.guilds.find(g => g.id === d.guildID)?.name || '')}</div>
            <h1>Your Replay</h1>
            <p>What you said, where you hung out, and how you stacked up.</p>
          </div>
          <div class="member-controls">
            ${guildSelect}${periodSelect}
            ${d.replay && (d.replay.messages || d.replay.voiceSeconds) ? '<button id="memberPlay" class="primary-action" type="button"><i class="lucide" data-lucide="play"></i> Play my Replay</button>' : ''}
          </div>
        </section>
        ${body}
      `;
      memberContent.querySelector('#memberPeriod')?.addEventListener('change', ({ target }) => {
        const period = target.value;
        target.value = d.periodKey;
        loadMemberReplay(d.guildID, period);
      });
      memberContent.querySelector('#memberGuild')?.addEventListener('change', ({ target }) => {
        const guild = target.value;
        target.value = d.guildID;
        loadMemberReplay(guild, null);
      });
      memberContent.querySelector('#memberPlay')?.addEventListener('click', () => openPersonalStory(d.replay));
      refreshIcons();
    }

    document.getElementById('memberBack')?.addEventListener('click', () => openMemberView('home'));
