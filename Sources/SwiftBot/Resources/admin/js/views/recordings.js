    let mediaLibraryData = null;
    const mediaGameDetails = new Map();

    let selectedMediaItemID = null;
    let mediaViewMode = 'library';
    // 'recent' (clips by day) or 'games' (poster wall, then one game's clips).
    let mediaLibraryLayout = (() => {
      try { return localStorage.getItem('swiftbot.media.layout') === 'games' ? 'games' : 'recent'; } catch { return 'recent'; }
    })();
    const activeMediaPlayback = { sessionID: '', itemID: '', started: false, completed: false, lastSentSeconds: 0 };
    const defaultMediaFilters = () => ({ source: '', dateRange: 'all', game: '', person: '', page: 1, pageSize: 24 });
    let mediaFilterState = defaultMediaFilters();

    let mediaAccessToken = null;
    let mediaAccessTokenExpiresAt = 0;
    let mediaAccessTokenPromise = null;

    function clearMediaAccess() {
      cancelLibraryRead();
      mediaLibraryData = null;
      mediaFilterState = defaultMediaFilters();
      mediaWatchItem = selectedMediaItemID = null;
      mediaViewMode = 'library';
      mediaSuggestionSearch = '';
      mediaGameDetails.clear();
      mediaDurationCache.clear();
      mediaAccessToken = null;
      mediaAccessTokenExpiresAt = 0;
      mediaAccessTokenPromise = null;
    }

    async function ensureMediaAccessToken() {
      const now = Date.now();
      // Refresh 30s before actual expiry to avoid races on long URLs.
      if (mediaAccessToken && mediaAccessTokenExpiresAt - now > 30_000) {
        return mediaAccessToken;
      }
      if (mediaAccessTokenPromise) return mediaAccessTokenPromise;
      const pending = (async () => {
        try {
          const data = await SwiftBotAPI.getJSON('/api/media/access-token');
          if (pending !== mediaAccessTokenPromise) return null;
          mediaAccessToken = data.token || null;
          mediaAccessTokenExpiresAt = data.expiresAt ? new Date(data.expiresAt).getTime() : 0;
          return mediaAccessToken;
        } catch (_) {
          return null;
        }
      })();
      mediaAccessTokenPromise = pending;
      try { return await pending; }
      finally { if (mediaAccessTokenPromise === pending) mediaAccessTokenPromise = null; }
    }

    function mediaAccessQuery() {
      return mediaAccessToken ? `&token=${encodeURIComponent(mediaAccessToken)}` : '';
    }

    let activeMediaHls = null;

    function destroyActiveMediaHls() {
      if (!activeMediaHls) return;
      try { activeMediaHls.destroy(); } catch (_) {}
      activeMediaHls = null;
    }

    // mediaMP4URL is provided by /js/utils.js.

    function mediaDownloadURL(item) {
      return `/api/media/download?id=${encodeURIComponent(mediaTokenFromURL(item.streamURL))}${mediaAccessQuery()}`;
    }

    let mediaHlsLibraryPromise = null;
    function loadMediaHlsLibrary() {
      if (window.Hls) return Promise.resolve(window.Hls);
      if (!mediaHlsLibraryPromise) mediaHlsLibraryPromise = new Promise((resolve, reject) => {
        const script = document.createElement('script');
        script.src = '/assets/hls.min.js';
        script.onload = () => resolve(window.Hls);
        script.onerror = () => { mediaHlsLibraryPromise = null; script.remove(); reject(new Error('Streaming player unavailable')); };
        document.head.appendChild(script);
      });
      return mediaHlsLibraryPromise;
    }

    function recordingPlaybackPosition(video) {
      return video._requestedPosition ?? ((video._recordingOffset || 0) + (Number.isFinite(video.currentTime) ? video.currentTime : 0));
    }

    function recordingPlaybackNote(video, text, retry) {
      const main = video.closest('.media-watch-main');
      (main || video.closest('.media-stage, #modalBody'))?.querySelector('.media-playback-note')?.remove();
      if (!text || !video.isConnected) return;
      const el = document.createElement('div');
      el.className = 'media-playback-note';
      el.setAttribute('role', 'status');
      el.textContent = text;
      if (retry) {
        const button = document.createElement('button');
        button.className = 'secondary-action';
        button.type = 'button';
        button.textContent = 'Try again';
        button.addEventListener('click', retry, { once: true });
        el.appendChild(button);
      }
      (main ? video.closest('.media-stage') : video).after(el);
    }

    function readRecordingDuration(video, item, response) {
      const duration = Number(response.headers.get('X-SwiftBot-Duration'));
      if (!Number.isFinite(duration) || duration <= 0) return;
      video._recordingDuration = duration;
      rememberRecordingDuration(item, duration);
      video.dispatchEvent(new Event('recordingtimelinechange'));
    }

    // Keep the current player intact until AVFoundation publishes the new seek window.
    async function prepareRecordingSeek(playlist, level, signal) {
      const master = await SwiftBotAPI.request(playlist, { signal });
      if (!master.ok) throw new Error('Stream unavailable');
      const paths = (await master.text()).split(/\r?\n/).filter(line => line && !line.startsWith('#'));
      if (!paths.length) throw new Error('Missing rendition');
      const path = paths[Math.min(level >= 0 ? level : 0, paths.length - 1)];
      const rendition = new URL(path, new URL(playlist, location.href));
      if (rendition.origin !== location.origin || rendition.pathname !== '/api/media/hls-segment') throw new Error('Invalid stream');
      for (;;) {
        signal.throwIfAborted();
        const ready = await SwiftBotAPI.request(rendition, { signal });
        if (ready.ok) return master;
        if (ready.status !== 503) throw new Error('Encoding failed');
        await new Promise((resolve, reject) => {
          const timer = setTimeout(done, 500);
          function done() { signal.removeEventListener('abort', aborted); resolve(); }
          function aborted() { clearTimeout(timer); reject(signal.reason); }
          signal.addEventListener('abort', aborted, { once: true });
          if (signal.aborted) aborted();
        });
      }
    }

    function seekBufferedRecording(video, position) {
      const target = position - video._recordingOffset;
      for (let i = 0; i < video.seekable.length; i++) {
        if (target >= video.seekable.start(i) && target < video.seekable.end(i) - 0.05) {
          video.currentTime = target;
          return true;
        }
      }
      return false;
    }

    // AVFoundation encodes a new HLS timeline from the requested source offset.
    // Original playback remains an error fallback, rather than the seek path.
    async function attachRecordingPlayer(video, item) {
      if (!video || !item) return;
      destroyActiveMediaHls();
      const request = new AbortController();
      let hls = null, usingHls = false, fellBack = false, pendingOriginalPosition = null, pendingResume = false;
      let streamRequest = null, sequence = 0, seekTimer = null, desiredPosition = null, desiredResume = false, changingSource = false;
      const valid = () => video.isConnected && !request.signal.aborted;
      const id = mediaTokenFromURL(item.streamURL);
      video._recordingOffset = 0;
      const note = (text, retry) => recordingPlaybackNote(video, text, retry);
      const cancelSeek = () => {
        clearTimeout(seekTimer);
        streamRequest?.abort();
        sequence++;
      };
      const queuePosition = (position, resume) => {
        desiredPosition = video._requestedPosition = position;
        desiredResume = resume;
      };
      const playOriginal = (position, message) => {
        if (!valid()) return;
        if (fellBack) {
          if (pendingOriginalPosition !== null) { pendingOriginalPosition = position; video._requestedPosition = position; }
          else video.currentTime = position;
          return;
        }
        pendingResume = desiredPosition !== null ? desiredResume : !video.paused;
        pendingOriginalPosition = position;
        video._requestedPosition = position;
        desiredPosition = null; cancelSeek();
        fellBack = true; usingHls = false; hls?.destroy(); hls = null;
        video._recordingOffset = 0;
        note(message); video.pause();
        ensureMediaAccessToken().then(() => {
          if (!valid()) return;
          video.src = mediaMP4URL(item); video.load();
        });
      };
      const fallback = () => {
        if (fellBack) return;
        playOriginal(recordingPlaybackPosition(video), 'Adaptive streaming is unavailable. Playing the original recording.');
      };
      video.addEventListener('loadedmetadata', () => {
        if (!valid() || pendingOriginalPosition === null) return;
        const duration = Number.isFinite(video.duration) ? video.duration : pendingOriginalPosition;
        video.currentTime = Math.max(0, Math.min(pendingOriginalPosition, duration - 0.05));
        pendingOriginalPosition = null; video._requestedPosition = null;
        video.dispatchEvent(new Event('recordingtimelinechange'));
        if (pendingResume) video.play().catch(() => {});
      }, { signal: request.signal });

      const isCurrent = serial => valid() && serial === sequence && !fellBack;
      const startHls = async (playlist, offset, position, resume, serial) => {
        const current = () => isCurrent(serial);
        const native = !!video.canPlayType('application/vnd.apple.mpegurl');
        const Hls = native ? null : await loadMediaHlsLibrary();
        if (!current()) return;
        if (!native && !Hls?.isSupported()) { fallback(); return; }
        const level = hls?.currentLevel >= 0 ? hls.currentLevel : 0;
        hls?.destroy(); hls = null;
        changingSource = true; video.pause(); video._recordingOffset = offset;
        const relative = Math.max(0, position - offset);
        video.addEventListener('loadedmetadata', () => {
          if (!current()) return;
          video.currentTime = relative;
          const shouldResume = desiredPosition !== null ? desiredResume : resume;
          changingSource = false; video._requestedPosition = null; desiredPosition = null;
          video.dispatchEvent(new Event('recordingtimelinechange'));
          if (shouldResume) video.play().catch(() => {});
        }, { once: true, signal: streamRequest?.signal || request.signal });
        video.addEventListener('loadeddata', () => { if (current()) note(''); },
          { once: true, signal: streamRequest?.signal || request.signal });
        if (native) { video.src = playlist; video.load(); }
        else {
          hls = new Hls({ startPosition: relative, startLevel: level, enableWorker: false,
            maxBufferLength: 20, maxMaxBufferLength: 30, backBufferLength: 30,
            liveSyncDurationCount: 100000, liveMaxLatencyDurationCount: Infinity });
          hls.on(Hls.Events.ERROR, (_, data) => { if (current() && data.fatal) fallback(); });
          hls.attachMedia(video); hls.loadSource(playlist);
        }
      };
      const restartStream = async (position, resume) => {
        streamRequest?.abort(); streamRequest = new AbortController();
        const serial = ++sequence;
        const offset = Math.max(0, Math.floor(position / 2) * 2);
        queuePosition(position, resume);
        note('Preparing playback from this point on the recording’s Mac…');
        try {
          await ensureMediaAccessToken();
          if (!isCurrent(serial)) return;
          const signal = AbortSignal.any([request.signal, streamRequest.signal, AbortSignal.timeout(45000)]);
          const playlist = `/api/media/hls-segment?id=${encodeURIComponent(id)}&seg=seek-${offset}-master.m3u8${mediaAccessQuery()}`;
          const master = await prepareRecordingSeek(playlist, hls?.currentLevel, signal);
          if (!isCurrent(serial)) return;
          readRecordingDuration(video, item, master);
          await startHls(playlist, offset, position, desiredResume, serial);
        } catch {
          if (!isCurrent(serial)) return;
          desiredPosition = null; video._requestedPosition = null;
          video.dispatchEvent(new Event('recordingtimelinechange'));
          note('The Mac couldn’t prepare playback from this point. ', () => restartStream(position, resume));
        }
      };
      video._seekRecording = position => {
        if (!valid()) return;
        if (usingHls) {
          if (desiredPosition === null && seekBufferedRecording(video, position)) return;
          const resume = desiredPosition !== null ? desiredResume : !video.paused;
          queuePosition(position, resume);
          cancelSeek();
          // Coalesce drag events into one seek instead of starting many encoders.
          seekTimer = setTimeout(() => restartStream(position, desiredResume), 180);
        } else if (fellBack) playOriginal(position, '');
        else if (video.readyState >= 1) video.currentTime = position;
        else {
          queuePosition(position, !video.paused);
        }
      };
      video._setPlaybackIntent = resume => {
        if (desiredPosition === null) return false;
        desiredResume = resume;
        video.dispatchEvent(new Event('recordingtimelinechange'));
        return true;
      };
      video._playbackIntent = () => desiredPosition !== null ? desiredResume : !video.paused;
      video.addEventListener('play', () => { if (desiredPosition !== null) desiredResume = true; }, { signal: request.signal });
      video.addEventListener('pause', () => { if (desiredPosition !== null && !changingSource) desiredResume = false; }, { signal: request.signal });
      video.addEventListener('ended', () => {
        const position = recordingPlaybackPosition(video);
        if (usingHls && valid() && desiredPosition === null && video._recordingDuration > position + 0.25) restartStream(position, true);
      }, { signal: request.signal });
      const playback = { destroy: () => {
        request.abort(); cancelSeek();
        hls?.destroy(); hls = null; video._disposePlayback = null;
        video._seekRecording = null; video._setPlaybackIntent = null; video._playbackIntent = null; video._requestedPosition = null; video._recordingOffset = 0;
        if (activeMediaHls === playback) activeMediaHls = null;
      } };
      activeMediaHls = playback; video._disposePlayback = playback.destroy;
      video.addEventListener('error', () => {
        if (!valid()) return;
        if (usingHls && !fellBack) fallback();
        else note('This recording couldn’t play. Check that its Mac and recordings folder are available. ', () => attachRecordingPlayer(video, item));
      }, { signal: request.signal });
      await ensureMediaAccessToken();
      if (!valid()) return;
      let quality = 'original', preparing = false;
      try {
        ({ quality, preparing } = await SwiftBotAPI.getJSON(`/api/media/playback?id=${encodeURIComponent(id)}${mediaAccessQuery()}`,
          { signal: request.signal, timeoutMs: 10000 }));
      } catch {}
      if (!valid() || fellBack) return;
      note('');
      if (quality === 'hls') {
        usingHls = true;
        if (desiredPosition !== null) { await restartStream(desiredPosition, desiredResume); return; }
        note('Preparing the stream on the recording’s Mac…');
        const serial = sequence;
        try {
          const playlist = `/api/media/hls?id=${encodeURIComponent(id)}${mediaAccessQuery()}`;
          const response = await SwiftBotAPI.request(playlist, { signal: AbortSignal.any([request.signal, AbortSignal.timeout(15000)]) });
          if (!isCurrent(serial)) return;
          if (!response.ok) throw new Error('Stream unavailable');
          readRecordingDuration(video, item, response);
          await startHls(playlist, 0, 0, false, serial);
        } catch { if (isCurrent(serial)) fallback(); }
      } else {
        if (desiredPosition !== null) { playOriginal(desiredPosition, ''); return; }
        video.src = mediaMP4URL(item, quality || 'original'); video.load();
        if (preparing) note('Playing the original while its lighter copy is prepared.');
      }
    }

    function gameInitials(name) {
      const cleaned = String(name || '').trim();
      if (!cleaned) return '?';
      const parts = cleaned.split(/\s+/).filter(Boolean);
      if (!parts.length) return cleaned.slice(0, 2).toUpperCase();
      const initials = parts.map(part => part[0]).slice(0, 2).join('');
      return initials.toUpperCase();
    }

    function gameColor(name) {
      const text = String(name || '');
      let hash = 0;
      for (let i = 0; i < text.length; i += 1) {
        hash = (hash << 5) - hash + text.charCodeAt(i);
        hash |= 0;
      }
      const hue = Math.abs(hash) % 360;
      return `hsl(${hue}, 62%, 52%)`;
    }

    function mediaTokenFromURL(url) {
      try {
        const token = new URL(url, window.location.origin).searchParams.get('id');
        return token || '';
      } catch {
        return '';
      }
    }

    function formatFileSize(value) {
      const size = Number(value || 0);
      if (!Number.isFinite(size) || size <= 0) return '0 B';
      const units = ['B', 'KB', 'MB', 'GB', 'TB'];
      let current = size;
      let unitIndex = 0;
      while (current >= 1024 && unitIndex < units.length - 1) {
        current /= 1024;
        unitIndex += 1;
      }
      const precision = current >= 100 || unitIndex === 0 ? 0 : 1;
      return `${current.toFixed(precision)} ${units[unitIndex]}`;
    }

    let mediaLibraryRequest, initialLibraryRead;

    // The palette and a direct visit can race for the same first page.
    function ensureMediaLibrary() {
      if (mediaLibraryData) return Promise.resolve(mediaLibraryData);
      if (!initialLibraryRead) {
        const read = loadMediaLibrary().finally(() => {
          if (initialLibraryRead === read) initialLibraryRead = null;
        });
        initialLibraryRead = read;
      }
      return initialLibraryRead;
    }

    function cancelLibraryRead() {
      mediaLibraryRequest?.abort();
      initialLibraryRead = null;
    }


    async function loadMediaLibrary(filters = mediaFilterState) {
      mediaLibraryRequest?.abort();
      const request = mediaLibraryRequest = new AbortController();
      const params = new URLSearchParams();
      for (const key of ['source', 'dateRange', 'game', 'person', 'page', 'pageSize']) {
        if (filters[key]) params.set(key, filters[key]);
      }
      let data;
      try {
        await ensureMediaAccessToken();
        request.signal.throwIfAborted();
        data = await SwiftBotAPI.getJSON(`/api/media?${params}`, {
          signal: request.signal, fallbackError: 'Media library unavailable'
        });
        request.signal.throwIfAborted();
        if (!Array.isArray(data?.items)) throw new Error('Media library unavailable');
      } catch (error) {
        if (request.signal.aborted) throw Object.assign(new Error('Library read cancelled'), { stale: true });
        throw error;
      } finally {
        if (mediaLibraryRequest === request) mediaLibraryRequest = null;
      }
      mediaFilterState = { ...filters };
      mediaLibraryData = data;
      mediaFilterState.source = data.selectedSourceID || '';
      mediaFilterState.dateRange = data.selectedDateRange || 'all';
      mediaFilterState.page = data.page || 1;
      mediaFilterState.pageSize = data.pageSize || 24;
      mediaFilterState.game = data.selectedGame || '';
      if (!selectedMediaItemID && data.items && data.items.length > 0) {
        selectedMediaItemID = data.items[0].id;
      }
      if (mediaViewMode !== 'player' && selectedMediaItemID && !(data.items || []).some(item => item.id === selectedMediaItemID)) {
        selectedMediaItemID = data.items?.[0]?.id || null;
      }
      return data;
    }

    // Only commit filters once their rows arrive. Retry repeats the same GET.
    function refreshMediaLibrary(changes = {}, { scroll = false } = {}) {
      const filters = { ...mediaFilterState, ...changes };
      return readWithNotice('mediaControls', 'recordings', () => loadMediaLibrary(filters), {
        hasData: () => !!mediaLibraryData,
        rerender() {
          if (currentView !== 'recordings') return;
          renderRecordingsView();
          if (scroll) document.querySelector('#appShell .content')?.scrollTo({ top: 0 });
        }
      }).catch(() => {}); // readWithNotice owns the retry and error text.
    }

    function loadMediaGameDetails(name) {
      if (!name || mediaGameDetails.has(name)) return;
      const session = currentUser;
      mediaGameDetails.set(name, { state: 'loading' });
      SwiftBotAPI.getJSON(`/api/media/game-details?game=${encodeURIComponent(name)}${mediaAccessQuery()}`)
        .then(data => session === currentUser && mediaGameDetails.set(name, { state: 'ready', ...data }))
        .catch(() => session === currentUser && mediaGameDetails.set(name, { state: 'unavailable' }))
        .finally(() => {
          if (session !== currentUser) return;
          if (currentView === 'recordings' && mediaViewMode !== 'player' && mediaFilterState.game === name) renderRecordingsView();
          if (memberState.view === 'clips' && memberState.clipGame === name && memberState.clips) renderMemberClips();
          // An open player's details card: add the genres now they're here.
          const details = mediaGameDetails.get(name);
          const genres = details?.state === 'ready' ? (details.genres || []).slice(0, 3).join(' · ') : '';
          document.querySelectorAll('.clip-game').forEach(button => {
            if (button.dataset.clipOpenGame !== name || !genres || button.querySelector('.media-subtle')) return;
            button.querySelector('.clip-game-text')?.insertAdjacentHTML('beforeend', `<span class="media-subtle">${escapeHTML(genres)}</span>`);
          });
        });
    }

    function createPlaybackSession(itemID) {
      return `media-${itemID}-${Date.now()}-${Math.random().toString(36).slice(2, 10)}`;
    }

    function sendMediaPlaybackEvent(payload) {
      return SwiftBotAPI.postJSON('/api/media/playback', payload, { csrfToken, keepalive: true }).catch(() => null);
    }

    function flushActiveMediaPlayback(video, eventName = 'progress') {
      if (!activeMediaPlayback.sessionID || !video) return;
      const watchedSeconds = Math.max(0, Math.floor(recordingPlaybackPosition(video)));
      if (watchedSeconds <= activeMediaPlayback.lastSentSeconds && eventName !== 'completed') return;
      activeMediaPlayback.lastSentSeconds = Math.max(activeMediaPlayback.lastSentSeconds, watchedSeconds);
      sendMediaPlaybackEvent({
        sessionID: activeMediaPlayback.sessionID,
        itemID: activeMediaPlayback.itemID,
        event: eventName,
        watchedSeconds
      });
    }

    function mediaPreviewAllowed() {
      if (mediaViewMode !== 'library') return false;
      const activePlayer = document.querySelector('#mediaPanels video:not(.hover-preview)');
      if (activePlayer && !activePlayer.paused && !activePlayer.ended) return false;
      return true;
    }

    let exportWarning = '';
    let exportRequest;
    SwiftBotLifecycle.registerView('recordings', {
      async activate() {
        // Export readiness is optional footer text. Never block library reads on it.
        const request = exportRequest = new AbortController();
        try {
          const status = await SwiftBotAPI.getJSON('/api/media/export-status', { signal: request.signal });
          if (request.signal.aborted) return;
          exportWarning = status?.installed === false ? ' · Exports need ffmpeg' : '';
          const note = document.querySelector('#mediaPanels [data-export-warning]');
          if (note) note.textContent = exportWarning;
        } catch {} // A failed probe says nothing about installation.
      },
      deactivate() {
        exportRequest?.abort();
        exportWarning = '';
        cancelLibraryRead();
        mediaLibraryLoading = false;
        readNotice(document.getElementById('mediaControls'));
        const panels = document.getElementById('mediaPanels');
        flushActiveMediaPlayback(panels.querySelector('#mediaPlayer'));
        releaseVideos(panels);
      }
    });

    // Fully stops videos before their elements are replaced. A <video> that's
    // just removed from the page keeps downloading (and can keep playing)
    // until it's garbage-collected, fighting the clip you actually opened.
    function releaseVideos(container) {
      container?._disposeSuggestions?.();
      if (container) container._disposeSuggestions = container._disposeSuggestionDurations = null;
      container?._disposeComments?.();
      if (container) container._disposeComments = null;
      container?.querySelectorAll('video').forEach(video => {
        video._disposePlayback?.();
        video._disposeControls?.();
        // A released player no longer owns its clip. Re-entry must attach a fresh source.
        delete video.dataset.itemID;
        if (video._hoverTimer) { SwiftBotLifecycle.cancelViewTimer('recordings', video._hoverTimer); video._hoverTimer = null; }
        try { video.pause(); } catch {}
        video.removeAttribute('src');
        try { video.load(); } catch {}
      });
    }

    function stopHoverPreview(video) {
      if (!video) return;
      if (video._hoverTimer) {
        SwiftBotLifecycle.cancelViewTimer('recordings', video._hoverTimer);
        video._hoverTimer = null;
      }
      video.pause();
      video.removeAttribute('src');
      video.load();
      video.style.display = 'none';
      video.dataset.active = 'false';
    }

    window.addEventListener('beforeunload', () => {
      flushActiveMediaPlayback(document.querySelector('#mediaPanels video'), 'progress');
    });

    function loadMemberClips({ append = false, game = memberState.clipGame } = {}) {
      const previous = memberState.clips;
      const page = append ? previous.page + 1 : 1;
      const params = new URLSearchParams({ page: String(page), pageSize: '24' });
      if (game) params.set('game', game);
      const more = document.getElementById('memberMoreClips');
      if (more) more.disabled = true;
      return readMemberPage('your clips', () => SwiftBotAPI.getJSON(`/api/member/clips?${params}`), data => {
        if (append) data.items = [...previous.items, ...data.items];
        memberState.clips = data;
        memberState.clipGame = game;
        if (!game) memberState.clipCount = data.totalItems;
        renderMemberClips();
        if (append) memberContent.querySelector(`[data-clip-index="${previous.items.length}"]`)?.focus();
      }, () => loadMemberClips({ append, game })).finally(() => {
        if (more?.isConnected) more.disabled = false;
      });
    }

    function openMemberGame(game) {
      document.getElementById('memberHome').scrollTop = 0;
      return loadMemberClips({ game });
    }

    // A game's page header, shared by admin Recordings and member Clips: the
    // game's art blurred into a backdrop, poster, title, stats, the Steam
    // blurb trimmed to a few lines, and who shows up in its clips most.
    function gameHeroHTML(name, { clipCount = 0, totalBytes = 0, latestAt = null, items = [], forMember = false, artQuery = '' } = {}) {
      const details = mediaGameDetails.get(name);
      const ready = details?.state === 'ready';
      const doc = ready ? new DOMParser().parseFromString(details.description || '', 'text/html') : null;
      const description = doc?.body.textContent?.trim() || '';
      const meta = ready ? [...(details.genres || []).slice(0, 3), ...(details.developers || []).slice(0, 1)] : [];
      const reviews = ready && Number.isFinite(details.positivePercent) && details.reviewCount > 0;
      const appID = ready && /^\d+$/.test(details.appID || '') ? details.appID : null;
      const art = `/api/media/game-art?game=${encodeURIComponent(name)}${artQuery}`;
      // Who appears most in the clips loaded so far.
      const counts = new Map();
      items.forEach(item => (item.people || []).forEach(p => {
        if (forMember && p.id === currentUser?.id) return;
        const entry = counts.get(p.id) || { ...p, n: 0 };
        entry.n += 1;
        counts.set(p.id, entry);
      }));
      const regulars = [...counts.values()].sort((a, b) => b.n - a.n).slice(0, 5);
      const facts = [
        `${clipCount} ${clipCount === 1 ? 'clip' : 'clips'}${forMember ? ' you’re in' : ''}`,
        !forMember && totalBytes ? formatFileSize(totalBytes) : '',
        latestAt ? `last one ${relativeTime(latestAt)}` : '',
        reviews ? `${details.positivePercent}% positive on Steam` : ''
      ].filter(Boolean);
      return `
        <section class="game-hero" style="--poster-tint:${gameColor(name)};">
          <div class="game-hero-backdrop" aria-hidden="true"><img src="${art}" alt="" data-fallback="next-sibling"><span></span></div>
          <div class="game-hero-body">
            <span class="media-poster is-hero">
              <span class="media-poster-art" style="--poster-tint:${gameColor(name)};">
                <img src="${art}" alt="" data-fallback="next-sibling">
                <span class="media-poster-fallback"><strong>${escapeHTML(gameInitials(name))}</strong><span>${escapeHTML(name)}</span></span>
              </span>
            </span>
            <div class="game-hero-info">
              ${meta.length ? `<div class="game-hero-meta">${meta.map(escapeHTML).join(' · ')}</div>` : details?.state === 'loading' || !details ? '<div class="game-hero-meta" role="status">Loading game details…</div>' : ''}
              <h2>${escapeHTML(name)}</h2>
              <div class="game-hero-facts">
                <span>${facts.map(escapeHTML).join('<span class="game-hero-dot">·</span>')}</span>
                ${regulars.length ? `
                  <span class="game-hero-regulars" title="${escapeHTML(regulars.map(p => `${p.name} (${p.n})`).join(', '))}">
                    <span class="game-hero-dot">·</span>${forMember ? 'usually with' : 'usually'}
                    ${clipPeopleHTML(regulars, 5).replace('member-people', 'member-people game-hero-people')}
                  </span>` : ''}
              </div>
              ${description ? `<p class="game-hero-desc">${escapeHTML(description)}</p>` : ''}
              <div class="game-hero-actions">
                ${items.length ? '<button class="primary-action" type="button" data-play-latest><i class="lucide" data-lucide="play"></i> Play latest</button>' : ''}
                ${appID ? `<a class="game-hero-link" href="https://store.steampowered.com/app/${appID}/" target="_blank" rel="noopener noreferrer">View on Steam <i class="lucide" data-lucide="arrow-up-right"></i></a>` : ''}
              </div>
            </div>
          </div>
        </section>`;
    }

    // Lets a long description expand in place.
    function bindGameHero(container, onPlayLatest) {
      container?.querySelector('[data-play-latest]')?.addEventListener('click', onPlayLatest);
      const desc = container?.querySelector('.game-hero-desc');
      if (desc && desc.scrollHeight > desc.clientHeight + 4) {
        desc.insertAdjacentHTML('afterend', '<button class="game-hero-more" type="button">More</button>');
        const more = desc.nextElementSibling;
        more.addEventListener('click', () => {
          const open = desc.classList.toggle('is-open');
          more.textContent = open ? 'Less' : 'More';
        });
      }
    }

    // A row of the newest clips above the poster wall.
    function latestClipsStripHTML(items, { thumbQuery = '', title = 'Latest' } = {}) {
      const latest = items.slice(0, 10);
      if (!latest.length) return '';
      return `
        <section class="ub-group">
          <div class="ub-group-head"><h2>${title}</h2></div>
          <div class="media-strip latest-strip">
            ${latest.map((item, index) => `
              <button class="media-strip-item" type="button" data-latest-index="${index}" title="${escapeHTML(item.gameName)}">
                <span class="media-thumb">
                  <img src="${escapeHTML(localMediaURL(item.thumbnailURL, thumbQuery))}" alt="" loading="lazy" data-fallback="next-sibling">
                  <span class="media-thumb-fallback"><i class="lucide" data-lucide="film"></i></span>
                  <span class="media-play"><i class="lucide" data-lucide="play"></i></span>
                </span>
                <span class="media-strip-label">${escapeHTML(item.gameName)}</span>
                <span class="media-subtle">${escapeHTML(relativeTime(item.modifiedAt))}</span>
              </button>`).join('')}
          </div>
        </section>`;
    }

    // "Today · 15:04" for cards in a single grid.
    function clipWhenLabel(value) {
      const date = new Date(value);
      const today = new Date();
      const yesterday = new Date(today.getTime() - 86400000);
      const day = date.toDateString() === today.toDateString() ? 'Today'
        : date.toDateString() === yesterday.toDateString() ? 'Yesterday'
        : date.toLocaleDateString(undefined, { day: 'numeric', month: 'short', ...(date.getFullYear() !== today.getFullYear() ? { year: 'numeric' } : {}) });
      return `${day} · ${date.toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' })}`;
    }

    // Under the video in both players: the game, when, how long, and who was
    // in it. `forMember` swaps "you" in for the signed-in person.
    function clipDetailsHTML(item, { forMember = false, forWatch = false } = {}) {
      const when = new Date(item.modifiedAt);
      const details = mediaGameDetails.get(item.gameName);
      const genres = details?.state === 'ready' ? (details.genres || []).slice(0, 3).join(' · ') : '';
      const people = (item.people || []).slice().sort((a, b) =>
        (b.id === item.recordedByID) - (a.id === item.recordedByID) || a.name.localeCompare(b.name));
      const chip = (p) => {
        const isMe = forMember && p.id === currentUser?.id;
        return `
          <span class="clip-person${p.id === item.recordedByID ? ' is-recorder' : ''}">
            <span class="clip-person-avatar">${escapeHTML((p.name || '?').charAt(0).toUpperCase())}</span>
            <span class="clip-person-name">${isMe ? 'You' : escapeHTML(p.name)}</span>
            ${p.id === item.recordedByID ? '<span class="clip-person-tag">Recorded</span>' : ''}
          </span>`;
      };
      const gameHTML = `
          <button class="clip-game" type="button" data-clip-open-game="${escapeHTML(item.gameName)}" title="See all ${escapeHTML(item.gameName)} clips">
            <span class="clip-game-art" style="--poster-tint:${gameColor(item.gameName)};">
              <img src="/api/media/game-art?game=${encodeURIComponent(item.gameName)}${forMember ? '' : mediaAccessQuery()}" alt="" loading="lazy" data-fallback="next-sibling">
              <span class="media-poster-fallback"><strong>${escapeHTML(gameInitials(item.gameName))}</strong></span>
            </span>
            <span class="clip-game-text">
              <span class="clip-kicker">Game</span>
              <span class="clip-game-name">${escapeHTML(item.gameName || 'Unknown game')}</span>
              ${genres ? `<span class="media-subtle">${escapeHTML(genres)}</span>` : ''}
            </span>
            <i class="lucide clip-game-chevron" data-lucide="chevron-right"></i>
          </button>`;
      const peopleHTML = people.length ? `<div class="clip-people-list">${people.map(chip).join('')}</div>`
        : `<div class="media-subtle">SwiftBot couldn’t tell who was in this one.${forMember ? '' : ' Set who records this folder under <strong>Who records</strong> so it can.'}</div>`;
      if (forWatch) return `
        <section class="clip-details">
          <div class="media-watch-summary">
            ${gameHTML}
            <div class="media-watch-actions">
              ${item.streamURL && item.available !== false ? `<a class="secondary-action" data-media-download href="${escapeHTML(mediaDownloadURL(item))}" download="${escapeHTML(item.fileName || 'recording')}"><i class="lucide" data-lucide="download"></i> Download</a>` : ''}
              <button class="secondary-action" type="button" data-clip-fix-match><i class="lucide" data-lucide="wand-sparkles"></i> Fix Match</button>
            </div>
          </div>
          ${recordingWatchMetadataHTML(item)}
          ${item.gameMatch ? `<div class="media-watch-match">Fixed · the filename says ${escapeHTML(item.detectedGameName || 'nothing')}</div>` : ''}
          <div class="clip-people"><div class="clip-kicker">In this clip</div>${peopleHTML}</div>
        </section>`;
      return `
        <section class="clip-details">
          ${gameHTML}
          ${forMember ? '' : `
            <div class="clip-match">
              ${item.gameMatch ? `<span>Fixed · the filename says ${escapeHTML(item.detectedGameName || 'nothing')}</span>` : ''}
              <button class="secondary-action" type="button" data-clip-fix-match><i class="lucide" data-lucide="wand-sparkles"></i> Fix Match</button>
            </div>`}
          <div class="clip-when">
            ${forWatch && (!item.modifiedAt || !Number.isFinite(when.getTime())) ? '<span>Date unavailable</span>' : `
              <span><i class="lucide" data-lucide="calendar"></i>${escapeHTML(when.toLocaleDateString(undefined, { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' }))}</span>
              <span><i class="lucide" data-lucide="clock"></i>${escapeHTML(when.toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' }))}</span>`}
            <span class="clip-length hidden"><i class="lucide" data-lucide="timer"></i><span data-clip-length></span></span>
          </div>
          <div class="clip-people">
            <div class="clip-kicker">In this clip</div>
            ${peopleHTML}
          </div>
        </section>`;
    }

    // Fills in the length once the video knows it, and loads the game's
    // genres if they aren't cached yet.
    function bindClipDetails(container, video, item, onOpenGame) {
      if (!container) return;
      container._clipBinding = { video, onOpenGame };
      const showLength = () => {
        const seconds = video._recordingDuration || video.duration;
        if (!Number.isFinite(seconds) || seconds <= 0) return;
        const m = Math.floor(seconds / 60);
        const sec = Math.round(seconds % 60);
        const node = container.querySelector('[data-clip-length]');
        if (node) {
          node.textContent = m ? `${m}m ${String(sec).padStart(2, '0')}s` : `${sec}s`;
          node.closest('.clip-length')?.classList.remove('hidden');
        }
      };
      // Already loaded when the details are redrawn under a playing video.
      if (video?.readyState >= 1) showLength();
      else video?.addEventListener('loadedmetadata', showLength, { once: true });
      video?.addEventListener('recordingtimelinechange', showLength, { once: true });
      container.querySelector('[data-clip-open-game]')?.addEventListener('click', () => onOpenGame(item.gameName));
      container.querySelector('[data-clip-fix-match]')?.addEventListener('click', () => openFixMatch(item));
      loadMediaGameDetails(item.gameName);
    }

    // Fix Match: file a clip under the right game when its filename names
    // the wrong one. Picks from the library's games, Steam, or a typed name;
    // optionally for every clip detected as the same game, new ones included.
    //
    // With `wholeGame`, `item` is just { gameName } and the fix moves every
    // clip filed under that game, and future ones detected the same way.
    function openFixMatch(item, { wholeGame = false } = {}) {
      const detected = item.detectedGameName || item.gameName;
      const canApplyToAll = !wholeGame && detected && detected !== 'Unlabeled';
      const libraryGames = (mediaLibraryData?.gameSummaries?.map(g => g.name) || mediaLibraryData?.games || [])
        .filter(g => g && g !== 'Unlabeled' && g !== item.gameName);
      let selection = null;
      let searchTimer = null;
      let searchRequest;

      const row = (game, sub) => `
        <div class="ub-item">
          <button class="ub-item-main" type="button" aria-pressed="false" data-fix-name="${escapeHTML(game.name)}" data-fix-app="${escapeHTML(game.steamAppID || '')}">
            <span class="ub-item-icon" style="--icon-fill:${gameColor(game.name)};">${escapeHTML(gameInitials(game.name))}</span>
            <span class="ub-item-text">
              <span class="ub-item-title">${escapeHTML(game.name)}</span>
              ${sub ? `<span class="ub-item-sub">${escapeHTML(sub)}</span>` : ''}
            </span>
          </button>
        </div>`;

      showModal('Fix Match', `
        <p class="ub-help">${wholeGame
          ? `Move every clip filed under <strong>${escapeHTML(item.gameName)}</strong> to the right game. New clips detected the same way follow.`
          : `Filed under <strong>${escapeHTML(item.gameName || 'Unknown game')}</strong>${item.gameMatch ? ` · the filename says <strong>${escapeHTML(detected)}</strong>` : ''}.`} Search for the right game, or type its name.</p>
        <input id="fixMatchSearch" class="field-input" type="search" placeholder="Search games" autocomplete="off" spellcheck="false" aria-label="Search games">
        <div id="fixMatchResults" class="ub-list fix-match-results" role="group" aria-label="Games"></div>
        ${canApplyToAll ? `
          <label class="fix-match-scope">
            <input id="fixMatchAll" type="checkbox" ${item.gameMatch === 'detected' ? 'checked' : ''}>
            <span>Use for every clip detected as <strong>${escapeHTML(detected)}</strong>, including new ones</span>
          </label>` : ''}`,
        `${!wholeGame && item.gameMatch ? '<button id="fixMatchReset" class="secondary-action" type="button">Use Detected Game</button>' : ''}
         <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
         <button id="fixMatchSave" class="primary-action" type="button" disabled>Save</button>`);

      const input = document.getElementById('fixMatchSearch');
      const results = document.getElementById('fixMatchResults');
      const save = document.getElementById('fixMatchSave');

      const bindRows = () => {
        results.querySelectorAll('[data-fix-name]').forEach(button => button.addEventListener('click', () => {
          results.querySelectorAll('[aria-pressed="true"]').forEach(b => b.setAttribute('aria-pressed', 'false'));
          button.setAttribute('aria-pressed', 'true');
          selection = { name: button.dataset.fixName, steamAppID: button.dataset.fixApp || null };
          save.disabled = false;
        }));
      };

      const render = (steamGames, searching) => {
        const term = input.value.trim();
        const lower = term.toLowerCase();
        const fromLibrary = libraryGames.filter(g => !lower || g.toLowerCase().includes(lower)).slice(0, 8);
        const steam = (steamGames || []).filter(g => !fromLibrary.some(name => name.toLowerCase() === g.name.toLowerCase()));
        let html = '';
        if (term && !fromLibrary.some(g => g.toLowerCase() === lower)) {
          html += row({ name: term }, 'Use this name');
        }
        if (fromLibrary.length) {
          html += '<div class="ub-group-label">In your recordings</div>' + fromLibrary.map(name => row({ name })).join('');
        }
        if (steam.length) {
          html += '<div class="ub-group-label">Steam</div>' + steam.map(g => row(g)).join('');
        } else if (searching) {
          html += '<div class="ub-group-label">Searching Steam…</div>';
        }
        results.innerHTML = html || '<div class="ub-help">Type a game’s name to search.</div>';
        selection = null;
        save.disabled = true;
        bindRows();
      };

      const cancelSearch = () => {
        SwiftBotLifecycle.cancelViewTimer('recordings', searchTimer);
        searchRequest?.abort();
      };
      modalDismissHandler = cancelSearch;
      input.addEventListener('input', () => {
        cancelSearch();
        const term = input.value.trim();
        render([], term.length >= 2);
        if (term.length < 2) return;
        const request = new AbortController();
        searchRequest = request;
        searchTimer = SwiftBotLifecycle.setViewTimeout('recordings', async () => {
          const games = await SwiftBotAPI.getJSON(`/api/media/game-search?q=${encodeURIComponent(term)}`, {
            signal: request.signal
          }).catch(() => []);
          if (!request.signal.aborted && input.isConnected) render(Array.isArray(games) ? games : [], false);
        }, 300);
      });

      const submit = async (gameName, steamAppID) => {
        cancelSearch();
        save.disabled = true;
        try {
          await postJSON('/api/media/game-match', wholeGame ? {
            fromGame: item.gameName,
            gameName,
            steamAppID
          } : {
            itemID: item.id,
            gameName,
            steamAppID,
            applyToDetected: gameName
              ? !!document.getElementById('fixMatchAll')?.checked
              : item.gameMatch === 'detected'
          });
          hideModal();
          if (wholeGame) {
            // Follow the clips to their new game page; the server drops
            // trademark marks the same way.
            mediaFilterState.game = gameName.replace(/[®™©]/g, '').split(/\s+/).filter(Boolean).join(' ');
            mediaFilterState.page = 1;
          }
          await loadMediaLibrary();
          if (currentView !== 'recordings') return;
          // The player keeps playing through library refreshes, so redraw
          // just its details and title rather than the whole page.
          const details = document.querySelector('#mediaPanels .clip-details');
          let updated = (mediaLibraryData?.items || []).find(i => i.id === item.id);
          // A recommendation can be outside the library's current filters/page.
          // After Fix Match, read its authoritative metadata without restarting
          // the video or guessing the game's resolved alias on a reset.
          if (!updated && mediaViewMode === 'player' && mediaWatchItem?.id === item.id) {
            updated = await findRecordingWatchItem(item.id, gameName);
            if (currentView !== 'recordings' || mediaViewMode !== 'player' || selectedMediaItemID !== item.id) return;
          }
          if (mediaViewMode === 'player' && details && updated) {
            const { video, onOpenGame } = details._clipBinding || {};
            const forWatch = !!details.closest('.media-watch-main');
            if (forWatch) mediaWatchItem = updated;
            details.outerHTML = clipDetailsHTML(updated, { forWatch });
            bindClipDetails(document.querySelector('#mediaPanels .clip-details'), video, updated, onOpenGame);
            const title = document.querySelector('#mediaHeader .section-mini-title');
            if (title) title.textContent = updated.gameName || 'Recording';
            if (forWatch) {
              bindRecordingWatchActions(document.getElementById('mediaPanels'), updated);
              loadRecordingSuggestions(updated);
            }
            refreshIcons();
          } else {
            renderRecordingsView();
          }
        } catch {
          setMessage('Couldn’t fix that recording’s game.', 'error');
          save.disabled = !selection;
        }
      };

      save.addEventListener('click', () => selection && submit(selection.name, selection.steamAppID));
      document.getElementById('fixMatchReset')?.addEventListener('click', () => submit('', null));
      render([], false);
      input.focus();
    }

    // "Recorded by" for each folder: whose voice channel decides who's in its
    // clips. Without one, a clip only gets people when one channel was busy.
    function openWhoRecords(sources, members) {
      const options = (selected) => [`<option value="">Not set</option>`].concat(
        members.map(m => `<option value="${escapeHTML(m.id)}" ${selected === m.id ? 'selected' : ''}>${escapeHTML(m.name)}</option>`)
      ).join('');
      showModal('Who records', `
        <p class="ub-help">Pick who records into each folder. A clip’s people are whoever was in that person’s voice channel while it was recording. That’s also how members find the clips they’re in.</p>
        <div class="ub-list">
          ${sources.map(source => `
            <div class="ub-item">
              <span class="ub-item-icon" style="--brand:${getTintHex('orange')};"><i class="lucide" data-lucide="folder-open"></i></span>
              <span class="ub-item-text">
                <span class="ub-item-title">${escapeHTML(source.sourceName)}</span>
                <span class="ub-item-sub">${escapeHTML(source.nodeName)} · ${source.itemCount} ${source.itemCount === 1 ? 'recording' : 'recordings'}</span>
              </span>
              <select class="field-select who-records-select" data-source="${escapeHTML(source.id)}" aria-label="Recorded by">${options(source.ownerID || '')}</select>
            </div>`).join('')}
        </div>`, '<button class="primary-action" type="button" data-action="hideModal">Done</button>', { wide: true });
      document.querySelectorAll('.who-records-select').forEach(select => select.addEventListener('change', async () => {
        select.disabled = true;
        try {
          await postJSON('/api/media/source-owner', { sourceID: select.dataset.source, userID: select.value });
          const source = sources.find(s => s.id === select.dataset.source);
          if (source) source.ownerID = select.value || null;
        } catch {
          setMessage('Couldn’t save who records that folder.', 'error');
        }
        select.disabled = false;
      }));
      modalDismissHandler = () => { if (currentView === 'recordings') return refreshMediaLibrary(); };
      refreshIcons();
    }

    // Everyone else who was there (you're in all of your own clips).
    function othersInClip(people) {
      return (people || []).filter(p => p.id !== currentUser?.id);
    }

    function memberPeopleHTML(people, limit = 4) {
      return clipPeopleHTML(othersInClip(people), limit);
    }

    // Small stacked initials for who was in a clip.
    function clipPeopleHTML(people, limit = 4) {
      if (!people?.length) return '';
      const shown = people.slice(0, limit);
      return `<span class="member-people" title="${escapeHTML(people.map(p => p.name).join(', '))}">
        ${shown.map(p => `<span class="member-person">${escapeHTML((p.name || '?').charAt(0).toUpperCase())}</span>`).join('')}
        ${people.length > limit ? `<span class="member-person is-more">+${people.length - limit}</span>` : ''}
      </span>`;
    }

    // Same look as admin Recordings: a poster wall of games (Steam/Twitch
    // art), a game page with its details, and clips grouped by day.
    function renderMemberClips() {
      const d = memberState.clips;
      const content = document.getElementById('memberContent');
      const summaries = d.gameSummaries || [];
      const layout = memberState.clipLayout;
      const showingWall = layout === 'games' && !memberState.clipGame;
      const clipsLabel = (n) => `${n} ${n === 1 ? 'clip' : 'clips'}`;
      const posterArt = (name) => `
        <span class="media-poster-art" style="--poster-tint:${gameColor(name)};">
          <img src="/api/media/game-art?game=${encodeURIComponent(name)}" alt="" loading="lazy" data-fallback="next-sibling">
          <span class="media-poster-fallback"><strong>${escapeHTML(gameInitials(name))}</strong><span>${escapeHTML(name)}</span></span>
        </span>`;
      const dayLabel = (value) => {
        const date = new Date(value);
        const today = new Date();
        const yesterday = new Date(today.getTime() - 86400000);
        if (date.toDateString() === today.toDateString()) return 'Today';
        if (date.toDateString() === yesterday.toDateString()) return 'Yesterday';
        return date.toLocaleDateString(undefined, { weekday: 'long', day: 'numeric', month: 'long', ...(date.getFullYear() !== today.getFullYear() ? { year: 'numeric' } : {}) });
      };
      const card = (item, index) => {
        const clock = new Date(item.modifiedAt).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' });
        return `
          <button class="media-card" type="button" data-clip-index="${index}">
            <span class="media-thumb">
              <img src="${escapeHTML(localMediaURL(item.thumbnailURL))}" alt="" loading="lazy" data-fallback="next-sibling">
              <span class="media-thumb-fallback"><i class="lucide" data-lucide="film"></i></span>
              <span class="media-play"><i class="lucide" data-lucide="play"></i></span>
            </span>
            <span class="media-card-text">
              <span class="media-card-title">${escapeHTML(memberState.clipGame ? clipWhenLabel(item.modifiedAt) : item.gameName)}</span>
              <span class="media-card-meta">
                <span>${escapeHTML(memberState.clipGame ? relativeTime(item.modifiedAt) : clock)}</span>
                ${memberPeopleHTML(item.people, 3).replace('member-people', 'member-people media-meta-people')}
              </span>
            </span>
          </button>`;
      };
      const groups = [];
      d.items.forEach((item, index) => {
        const key = new Date(item.modifiedAt).toDateString();
        let group = groups.find(g => g.key === key);
        if (!group) { group = { key, label: dayLabel(item.modifiedAt), entries: [] }; groups.push(group); }
        group.entries.push([item, index]);
      });

      if (memberState.clipGame) loadMediaGameDetails(memberState.clipGame);
      const summary = summaries.find(g => g.name === memberState.clipGame);
      const hero = memberState.clipGame ? `
        <div><button id="memberAllGames" class="secondary-action" type="button"><i class="lucide" data-lucide="chevron-left"></i> ${layout === 'games' ? 'All games' : 'All clips'}</button></div>
        ${gameHeroHTML(memberState.clipGame, { clipCount: d.totalItems || 0, latestAt: summary?.latestAt || d.items[0]?.modifiedAt, items: d.items, forMember: true })}` : '';

      const empty = `
        <div class="ub-empty glass"><div class="ub-empty-title">No clips yet</div><div class="ub-empty-sub">When someone records while you’re in voice with them, the clip shows up here.</div></div>`;
      const body = showingWall
        ? (summaries.length ? `
          ${latestClipsStripHTML(d.items)}
          <div class="ub-group-head media-wall-head"><h2>Games</h2></div>
          <div class="media-poster-grid">
            ${summaries.map(game => `
              <button class="media-poster" type="button" data-clip-game="${escapeHTML(game.name)}" title="${escapeHTML(game.name)}">
                ${posterArt(game.name)}
                <span class="media-badge is-count">${game.clipCount}</span>
                <span class="media-card-text">
                  <span class="media-card-title">${escapeHTML(game.name)}</span>
                  <span class="media-subtle">${clipsLabel(game.clipCount)}${game.latestAt ? ` · ${escapeHTML(relativeTime(game.latestAt))}` : ''}</span>
                </span>
              </button>`).join('')}
          </div>` : empty)
        : (d.items.length ? (memberState.clipGame ? `
          <section class="ub-group">
            <div class="ub-group-head"><h2>Clips</h2></div>
            <div class="media-grid">${d.items.map((item, index) => card(item, index)).join('')}</div>
          </section>` : groups.map(group => `
          <section class="ub-group">
            <div class="ub-group-head"><h2>${escapeHTML(group.label)}</h2></div>
            <div class="media-grid">${group.entries.map(([item, index]) => card(item, index)).join('')}</div>
          </section>`).join('')) : empty);

      content.innerHTML = `
        <section class="member-hero">
          <div>
            <h1>Your clips</h1>
            <p>Clips recorded while you were in voice with whoever was recording.</p>
          </div>
          <div class="segmented media-layout-toggle" role="group" aria-label="Clips view">
            <button type="button" data-clip-layout="games" class="${layout === 'games' ? 'active' : ''}" aria-pressed="${layout === 'games'}"><i class="lucide" data-lucide="library"></i> Games</button>
            <button type="button" data-clip-layout="recent" class="${layout === 'recent' ? 'active' : ''}" aria-pressed="${layout === 'recent'}"><i class="lucide" data-lucide="calendar-days"></i> Recent</button>
          </div>
        </section>
        <div class="media-library">
          ${hero}
          ${body}
          ${!showingWall && d.page < d.totalPages ? '<div class="member-more"><button id="memberMoreClips" class="secondary-action" type="button">Show more</button></div>' : ''}
          ${showingWall && summaries.length ? '<div class="media-footer"><span class="media-subtle">Artwork from Steam and Twitch</span></div>' : ''}
        </div>
      `;
      content.querySelectorAll('[data-clip-game]').forEach(b => b.addEventListener('click', () => openMemberGame(b.dataset.clipGame)));
      content.querySelector('#memberAllGames')?.addEventListener('click', () => openMemberGame(''));
      bindChoiceKeys(content.querySelector('.media-layout-toggle'));
      content.querySelectorAll('[data-clip-layout]').forEach(b => b.addEventListener('click', async () => {
        if (b.dataset.clipLayout === memberState.clipLayout) return;
        memberState.clipLayout = b.dataset.clipLayout;
        try { localStorage.setItem('swiftbot.member.clipLayout', memberState.clipLayout); } catch {}
        if (memberState.clipGame) await openMemberGame(''); else renderMemberClips();
        content.querySelector('[data-clip-layout].active')?.focus({ preventScroll: true });
      }));
      content.querySelectorAll('[data-clip-index]').forEach(b => b.addEventListener('click', () => openMemberClip(d.items[Number(b.dataset.clipIndex)])));
      content.querySelectorAll('[data-latest-index]').forEach(b => b.addEventListener('click', () => openMemberClip(d.items[Number(b.dataset.latestIndex)])));
      bindGameHero(content.querySelector('.game-hero'), () => d.items[0] && openMemberClip(d.items[0]));
      content.querySelector('#memberMoreClips')?.addEventListener('click', () => loadMemberClips({ append: true }));
      refreshIcons();
    }

    function recordingCommentsHTML() {
      return `<section class="recording-comments" aria-label="Recording comments">
        <div class="recording-comments-head"><h2>Comments <span data-comment-count class="media-subtle"></span></h2><button type="button" class="secondary-action" data-comments-refresh>Refresh</button></div>
        <div class="recording-comments-list"></div>
        <form class="hidden"><label><span>Leave a comment</span><textarea name="comment" placeholder="Leave a comment…" aria-label="Leave a comment" maxlength="2000" required></textarea></label>
          <div class="recording-comments-actions"><button type="submit" class="primary-action">Post comment</button></div>
        </form>
        <p class="recording-comments-status" role="status" aria-live="polite">Loading comments…</p>
      </section>`;
    }

    function bindRecordingComments(container, item) {
      const section = container.querySelector('.recording-comments');
      if (!section) return;
      if (!item.streamURL) {
        section.querySelector('[role="status"]').textContent = 'Comments aren’t available for this recording.';
        section.querySelector('[data-comments-refresh]').disabled = true;
        return;
      }
      const form = section.querySelector('form');
      const input = form.querySelector('textarea');
      const submit = form.querySelector('button');
      const refresh = section.querySelector('[data-comments-refresh]');
      const status = section.querySelector('[role="status"]');
      const list = section.querySelector('.recording-comments-list');
      const token = mediaTokenFromURL(item.streamURL);
      if (!token) { status.textContent = 'Comments aren’t available for this recording.'; refresh.disabled = true; return; }
      const endpoint = `/api/media/comments?id=${encodeURIComponent(token)}`;
      let comments = [], request = null, generation = 0, pending = false, retryID = null, retryText = null;
      function render() {
        section.querySelector('[data-comment-count]').textContent = comments.length ? `(${comments.length})` : '';
        list.innerHTML = comments.length ? comments.map(comment => {
          const date = new Date(comment.createdAt);
          const time = Number.isFinite(date.getTime()) ? date.toLocaleString(undefined, {dateStyle: 'medium', timeStyle: 'short'}) : '';
          return `<article class="recording-comment"><span class="recording-comment-avatar" aria-hidden="true">${escapeHTML((comment.authorName || '?').charAt(0))}</span><div class="recording-comment-body"><div class="recording-comment-meta"><strong>${escapeHTML(comment.authorName)}</strong><time class="media-subtle" datetime="${escapeHTML(comment.createdAt)}">${escapeHTML(time)}</time></div><p class="recording-comment-text">${escapeHTML(comment.text)}</p></div></article>`;
        }).join('') : '<div class="media-subtle">No comments yet.</div>';
      }
      container._disposeComments = () => { ++generation; request?.abort(); };
      function errorMessage(error) {
        if (error.status === 401) return 'Sign in again to view or leave comments.';
        if (error.status === 403) return 'You don’t have permission to comment on this recording.';
        return error.payload?.message || 'Comments couldn’t be loaded or saved. Try again.';
      }
      async function load() {
        if (pending) return;
        request?.abort(); request = new AbortController();
        const version = ++generation;
        refresh.disabled = true; status.textContent = 'Loading comments…';
        try {
          const data = await SwiftBotAPI.getJSON(endpoint, { signal: request.signal });
          if (!section.isConnected || version !== generation) return;
          comments = data.comments || []; render();
          form.classList.toggle('hidden', !data.canComment);
          status.textContent = data.canComment ? '' : 'Comments are read-only for your account.';
        } catch (error) {
          if (section.isConnected && version === generation && error.name !== 'AbortError') status.textContent = errorMessage(error);
        } finally { if (section.isConnected && version === generation) refresh.disabled = false; }
      }
      refresh.addEventListener('click', load);
      form.addEventListener('submit', async event => {
        event.preventDefault();
        const text = input.value.trim();
        if (pending || !text) return;
        if (retryText !== text) {
          // Local HTTP hostnames may not expose randomUUID; getRandomValues
          // keeps retry IDs available on that supported sign-in path too.
          const bytes = crypto.getRandomValues(new Uint8Array(16));
          bytes[6] = (bytes[6] & 15) | 64; bytes[8] = (bytes[8] & 63) | 128;
          const hex = Array.from(bytes, value => value.toString(16).padStart(2, '0')).join('');
          retryID = `${hex.slice(0,8)}-${hex.slice(8,12)}-${hex.slice(12,16)}-${hex.slice(16,20)}-${hex.slice(20)}`;
          retryText = text;
        }
        pending = true; request?.abort(); ++generation;
        submit.disabled = true; refresh.disabled = true; input.disabled = true; status.textContent = 'Saving comment…';
        try {
          const comment = await postJSON(endpoint, { id: retryID, text });
          if (!section.isConnected) return;
          if (!comments.some(existing => existing.id === comment.id)) comments.push(comment);
          render(); input.value = ''; retryID = null; retryText = null; status.textContent = 'Comment saved.';
        } catch (error) { if (section.isConnected) status.textContent = errorMessage(error); }
        finally { pending = false; if (section.isConnected) { submit.disabled = false; refresh.disabled = false; input.disabled = false; } }
      });
      load();
    }

    function openMemberClip(item) {
      showModal(item.gameName, `
        <video class="member-video" controls playsinline autoplay></video>
        ${clipDetailsHTML(item, { forMember: true })}
        ${recordingCommentsHTML()}`, '', { wide: true });
      const video = document.querySelector('#modalBody .member-video');
      bindRecordingComments(document.getElementById('modalBody'), item);
      attachRecordingPlayer(video, item);
      bindClipDetails(document.querySelector('#modalBody .clip-details'), video, item, (game) => {
        hideModal();
        memberState.clipLayout = 'games';
        openMemberGame(game);
      });
      modalDismissHandler = () => {
        releaseVideos(document.getElementById('modalBody'));
        destroyActiveMediaHls();
      };
    }

    // The selected item survives filtered/paginated library refreshes while watching.
    let mediaWatchItem = null;
    let mediaSuggestionRequest = null;
    let mediaSuggestionSearch = '';
    let mediaSuggestionSearchTimer = null;
    const mediaDurationCache = new Map();

    function recordingLabel(item) {
      return item.fileName || item.relativePath?.split('/').pop() || item.gameName || 'Recording';
    }

    function recordingDurationKey(item) { return `${item.id}|${item.modifiedAt}|${item.sizeBytes}`; }

    function rememberRecordingDuration(item, duration) {
      const key = recordingDurationKey(item);
      if (!mediaDurationCache.has(key) && mediaDurationCache.size >= 200) mediaDurationCache.delete(mediaDurationCache.keys().next().value);
      mediaDurationCache.set(key, duration);
    }

    function recordingDurationLabel(seconds) {
      if (!Number.isFinite(seconds) || seconds <= 0) return '';
      const total = Math.floor(seconds), hours = Math.floor(total / 3600), minutes = Math.floor(total / 60) % 60;
      return `${hours ? `${hours}:${String(minutes).padStart(2, '0')}` : Math.floor(total / 60)}:${String(total % 60).padStart(2, '0')}`;
    }

    function recordingPlayerControlsHTML() {
      return `<div class="media-watch-controls hidden" role="group" aria-label="Playback controls">
        <input type="range" data-player-seek aria-label="Playback position" min="0" max="0" step="0.1" value="0" disabled>
        <div class="media-watch-controls-row">
          <button type="button" data-player-toggle aria-label="Play" title="Play / pause (Space)"><span data-player-play-icon><i class="lucide" data-lucide="play"></i></span><span data-player-pause-icon class="hidden"><i class="lucide" data-lucide="pause"></i></span></button>
          <button type="button" data-player-back aria-label="Back 10 seconds" title="Back 10 seconds (J)" disabled><i class="lucide" data-lucide="rotate-ccw"></i></button>
          <button type="button" data-player-forward aria-label="Forward 10 seconds" title="Forward 10 seconds (L)" disabled><i class="lucide" data-lucide="rotate-cw"></i></button>
          <span class="media-watch-time" data-player-time>0:00 / 0:00</span>
          <button type="button" data-player-mute aria-label="Mute" title="Mute (M)"><span data-player-sound-icon><i class="lucide" data-lucide="volume-2"></i></span><span data-player-muted-icon class="hidden"><i class="lucide" data-lucide="volume-x"></i></span></button>
          <input type="range" data-player-volume aria-label="Volume" min="0" max="1" step="0.05" value="1">
          <button type="button" data-player-fullscreen aria-label="Enter fullscreen" title="Fullscreen (F)"><i class="lucide" data-lucide="maximize"></i></button>
        </div>
      </div>`;
    }

    // Enhance the native player only after controls are bound. Fullscreen keeps
    // this whole stage; iPhone can still use its native fullscreen player.
    function bindRecordingPlayerControls(video, item) {
      const stage = video.closest('.media-stage');
      const controls = stage?.querySelector('.media-watch-controls');
      if (!controls) return;
      video._disposeControls?.();
      const events = new AbortController();
      const listen = (target, event, handler) => target.addEventListener(event, handler, { signal: events.signal });
      const seek = controls.querySelector('[data-player-seek]');
      const volume = controls.querySelector('[data-player-volume]');
      const toggle = controls.querySelector('[data-player-toggle]');
      const mute = controls.querySelector('[data-player-mute]');
      const fullscreen = controls.querySelector('[data-player-fullscreen]');
      let dragging = false;
      const timeline = () => {
        const ranges = video.seekable;
        const offset = video._recordingOffset || 0;
        const available = ranges.length ? offset + ranges.end(ranges.length - 1) : 0;
        const duration = video._recordingDuration || (Number.isFinite(video.duration) && video.duration > 0 ? offset + video.duration : available);
        return { ranges, duration, end: duration };
      };
      const time = seconds => recordingDurationLabel(seconds) || '0:00';
      const update = () => {
        const { duration, end } = timeline();
        const position = recordingPlaybackPosition(video);
        if (!dragging) { seek.max = String(end); seek.value = String(Math.min(position, end)); }
        seek.disabled = end <= 0;
        seek.setAttribute('aria-valuetext', `${time(Number(seek.value))} of ${time(duration)}`);
        let buffered = position;
        for (let i = 0; i < video.buffered.length; i++) {
          if ((video._recordingOffset || 0) + video.buffered.start(i) <= position + 0.1 && (video._recordingOffset || 0) + video.buffered.end(i) >= position) buffered = (video._recordingOffset || 0) + video.buffered.end(i);
        }
        seek.style.setProperty('--played', `${end > 0 ? 100 * Number(seek.value) / end : 0}%`);
        seek.style.setProperty('--buffered', `${end > 0 ? Math.min(100, 100 * buffered / end) : 0}%`);
        controls.querySelector('[data-player-time]').textContent = `${time(dragging ? Number(seek.value) : position)} / ${time(duration)}`;
        controls.querySelector('[data-player-back]').disabled = end <= 0 || position <= 0;
        controls.querySelector('[data-player-forward]').disabled = end <= 0 || position >= end - 0.05;
        const playing = video._playbackIntent ? video._playbackIntent() : !video.paused;
        toggle.setAttribute('aria-label', playing ? 'Pause' : 'Play');
        controls.querySelector('[data-player-play-icon]').classList.toggle('hidden', playing);
        controls.querySelector('[data-player-pause-icon]').classList.toggle('hidden', !playing);
        const silent = video.muted || video.volume === 0;
        mute.setAttribute('aria-label', silent ? 'Unmute' : 'Mute');
        controls.querySelector('[data-player-sound-icon]').classList.toggle('hidden', silent);
        controls.querySelector('[data-player-muted-icon]').classList.toggle('hidden', !silent);
        volume.value = String(video.muted ? 0 : video.volume);
        volume.style.setProperty('--played', `${100 * Number(volume.value)}%`);
        fullscreen.setAttribute('aria-label', document.fullscreenElement === stage ? 'Exit fullscreen' : 'Enter fullscreen');
      };
      const setPosition = target => {
        const { duration } = timeline();
        if (duration <= 0 || !Number.isFinite(target)) return;
        const position = Math.max(0, Math.min(target, Math.max(0, duration - 0.05)));
        if (video._seekRecording) video._seekRecording(position);
        else video.currentTime = position;
        update();
      };
      const playPause = () => {
        if (video._setPlaybackIntent?.(!video._playbackIntent())) { update(); return; }
        if (video.paused) video.play().catch(() => setMessage('This recording isn’t ready to play yet. Try again shortly.', 'error'));
        else video.pause();
      };
      const toggleMute = () => { const silent = video.muted || video.volume === 0; if (video.volume === 0) video.volume = 1; video.muted = !silent; update(); };
      const toggleFullscreen = async () => {
        try {
          if (document.fullscreenElement === stage) await document.exitFullscreen();
          else if (stage.requestFullscreen) await stage.requestFullscreen();
          else if (video.webkitEnterFullscreen) video.webkitEnterFullscreen();
        } catch { setMessage('Fullscreen is unavailable in this browser view. Open the page in your browser to use fullscreen.', 'error'); }
      };
      listen(toggle, 'click', playPause);
      listen(controls.querySelector('[data-player-back]'), 'click', () => setPosition(recordingPlaybackPosition(video) - 10));
      listen(controls.querySelector('[data-player-forward]'), 'click', () => setPosition(recordingPlaybackPosition(video) + 10));
      listen(seek, 'pointerdown', () => { dragging = true; });
      listen(seek, 'input', () => setPosition(Number(seek.value)));
      listen(seek, 'change', () => { setPosition(Number(seek.value)); dragging = false; update(); });
      listen(window, 'pointerup', () => { dragging = false; update(); });
      listen(window, 'pointercancel', () => { dragging = false; update(); });
      listen(volume, 'input', () => { video.volume = Number(volume.value); video.muted = video.volume === 0; update(); });
      listen(mute, 'click', toggleMute);
      listen(fullscreen, 'click', toggleFullscreen);
      listen(document, 'fullscreenchange', update);
      listen(video, 'keydown', event => {
        if (event.altKey || event.ctrlKey || event.metaKey) return;
        const key = event.key.toLowerCase();
        if (key === ' ' || key === 'k') playPause();
        else if (key === 'arrowleft' || key === 'j') setPosition(recordingPlaybackPosition(video) - (key === 'j' ? 10 : 5));
        else if (key === 'arrowright' || key === 'l') setPosition(recordingPlaybackPosition(video) + (key === 'l' ? 10 : 5));
        else if (key === 'home') setPosition(0);
        else if (key === 'end') setPosition(timeline().end);
        else if (key === 'm') toggleMute();
        else if (key === 'f') toggleFullscreen();
        else return;
        event.preventDefault();
      });
      ['loadedmetadata', 'durationchange', 'progress', 'timeupdate', 'play', 'pause', 'ended', 'volumechange', 'emptied', 'seeked', 'recordingtimelinechange'].forEach(event => listen(video, event, update));
      fullscreen.disabled = !stage.requestFullscreen && !video.webkitEnterFullscreen;
      let probe = null, probeTimer = null;
      const releaseProbe = () => { clearTimeout(probeTimer); if (probe) { probe.removeAttribute('src'); probe.load(); probe = null; } };
      const fullDuration = mediaDurationCache.get(recordingDurationKey(item));
      if (fullDuration) video._recordingDuration = fullDuration;
      else {
        probe = document.createElement('video'); probe.preload = 'metadata'; probe.muted = true;
        listen(probe, 'loadedmetadata', () => {
          // The owner's full timeline takes precedence over a late local probe.
          if (!video._recordingDuration && Number.isFinite(probe?.duration) && probe.duration > 0) {
            video._recordingDuration = probe.duration;
            rememberRecordingDuration(item, probe.duration);
            video.dispatchEvent(new Event('recordingtimelinechange'));
          }
          releaseProbe();
        });
        listen(probe, 'error', releaseProbe);
        probeTimer = setTimeout(releaseProbe, 15000);
        ensureMediaAccessToken().then(() => { if (!events.signal.aborted && probe) probe.src = mediaMP4URL(item); });
      }
      video._disposeControls = () => { video._disposeControls = null; events.abort(); releaseProbe(); video.controls = true; controls.classList.add('hidden'); };
      update();
      controls.classList.remove('hidden');
      video.controls = false;
    }

    function recordingWatchMetadataHTML(item) {
      const when = new Date(item.modifiedAt);
      const validDate = item.modifiedAt && Number.isFinite(when.getTime());
      const size = Number.isFinite(item.sizeBytes) ? formatFileSize(item.sizeBytes) : 'Size unavailable';
      const serverName = (item.nodeName || '').trim();
      const locationLabel = serverName ? `Located on ${serverName}` : 'Server unavailable';
      return `
        <div class="media-watch-meta">
          <div class="clip-when">
            <span><i class="lucide" data-lucide="calendar"></i>${validDate ? escapeHTML(when.toLocaleDateString(undefined, { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' })) : 'Date unavailable'}</span>
            ${validDate ? `<span>${escapeHTML(when.toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' }))}</span>` : ''}
            <span class="clip-length hidden"><i class="lucide" data-lucide="timer"></i><span data-clip-length></span></span>
            <span>${escapeHTML(size)}</span>
          </div>
          <div class="media-watch-location">
            <i class="lucide" data-lucide="monitor"></i><span>${escapeHTML(locationLabel)}</span>
          </div>
        </div>`;
    }

    function bindRecordingWatchActions(panels, item) {
      const download = panels.querySelector('[data-media-download]');
      if (download && !download.dataset.bound) {
        download.dataset.bound = 'true';
        download.addEventListener('click', async (event) => {
          event.preventDefault();
          await ensureMediaAccessToken();
          if (!download.isConnected) return;
          const link = document.createElement('a');
          link.href = mediaDownloadURL(item);
          link.download = item.fileName || 'recording';
          document.body.appendChild(link);
          link.click();
          link.remove();
        });
      }
    }

    function recordingSuggestions(selected, candidates) {
      const game = (selected.gameName || '').trim().toLowerCase();
      return [...new Map(candidates.filter(item => item.id !== selected.id).map(item => [item.id, item])).values()]
        .sort((a, b) => Number((b.gameName || '').trim().toLowerCase() === game && !!game) - Number((a.gameName || '').trim().toLowerCase() === game && !!game)
          || (Date.parse(b.modifiedAt) || 0) - (Date.parse(a.modifiedAt) || 0))
        .slice(0, 10);
    }

    function renderRecordingSuggestions(selected, candidates, { loading = false, failed = false } = {}) {
      const panels = document.getElementById('mediaPanels');
      const list = panels?.querySelector('.media-suggestions-list');
      if (!list || mediaWatchItem?.id !== selected.id || mediaViewMode !== 'player') return;
      panels._disposeSuggestionDurations?.();
      const term = mediaSuggestionSearch.trim().toLowerCase();
      const matches = candidates.filter(item => !term || [item.fileName, item.relativePath, item.gameName, item.nodeName, item.sourceName].filter(Boolean).join(' ').toLowerCase().includes(term));
      const others = recordingSuggestions(selected, matches);
      list.innerHTML = others.map(item => {
        const duration = recordingDurationLabel(mediaDurationCache.get(recordingDurationKey(item)));
        const date = Number.isFinite(Date.parse(item.modifiedAt)) ? relativeTime(item.modifiedAt) : 'Date unavailable';
        return `
          <button class="media-suggestion" type="button" data-media-switch="${escapeHTML(item.id)}" title="${escapeHTML(recordingLabel(item))}" ${item.available === false ? 'disabled' : ''}>
            <span class="media-thumb">
              ${item.thumbnailURL ? `<img src="${escapeHTML(localMediaURL(item.thumbnailURL, mediaAccessQuery()))}" alt="" loading="lazy" decoding="async" data-fallback="next-sibling">` : ''}
              <span class="media-thumb-fallback"><i class="lucide" data-lucide="film"></i></span>
              <span class="media-badge${duration ? '' : ' hidden'}" data-media-duration>${duration}</span>
            </span>
            <span class="media-suggestion-text"><span class="media-suggestion-title">${escapeHTML(recordingLabel(item).replace(/\.[a-z0-9]{2,5}$/i, ''))}</span><span class="media-subtle">${escapeHTML(item.gameName || 'Unknown game')}</span><span class="media-suggestion-meta"><span>${escapeHTML(date)}</span>${Number.isFinite(item.sizeBytes) ? `<span>${escapeHTML(formatFileSize(item.sizeBytes))}</span>` : ''}</span>${item.available === false ? '<span class="media-subtle">Source offline</span>' : ''}</span>
          </button>`;
      }).join('') || `<div class="media-subtle" role="status">${loading ? 'Finding recordings…' : failed ? 'Suggestions couldn’t load. Browse the library or try again later.' : term ? 'No recordings match your search.' : 'No other recordings yet.'}</div>`;
      list.querySelectorAll('[data-media-switch]').forEach(button => button.addEventListener('click', () => {
        const item = others.find(entry => entry.id === button.dataset.mediaSwitch);
        if (!item || item.available === false) return;
        flushActiveMediaPlayback(panels.querySelector('#mediaPlayer'), 'progress');
        mediaWatchItem = item;
        selectedMediaItemID = item.id;
        renderRecordingsView();
        panels.querySelector('#mediaPlayer')?.focus({ preventScroll: true });
        document.querySelector('#appShell .content')?.scrollTo({ top: 0, behavior: prefersReducedMotion() ? 'instant' : 'smooth' });
      }));
      bindRecordingSuggestionDurations(panels, others);
      refreshIcons();
    }

    // Duration isn't in the library payload. Read real media metadata only for
    // visible rows, two at a time, and release every probe on navigation.
    function bindRecordingSuggestionDurations(panels, items) {
      let disposed = false, running = 0;
      const queue = [], probes = new Set();
      const observer = new IntersectionObserver(entries => {
        entries.filter(entry => entry.isIntersecting).forEach(entry => {
          observer.unobserve(entry.target);
          const item = items.find(item => item.id === entry.target.dataset.mediaSwitch);
          if (item) queue.push({ item, row: entry.target });
        });
        pump();
      });
      const pump = () => {
        while (!disposed && running < 2 && queue.length) {
          const { item, row } = queue.shift();
          if (item.available === false || !item.streamURL || mediaDurationCache.has(recordingDurationKey(item))) continue;
          const probe = document.createElement('video');
          probe.preload = 'metadata';
          probe.muted = true;
          running++;
          let timer;
          const finish = () => {
            if (!probes.delete(finish)) return;
            clearTimeout(timer);
            const duration = probe.duration;
            probe.removeEventListener('loadedmetadata', finish);
            probe.removeEventListener('error', finish);
            probe.removeAttribute('src');
            probe.load();
            running--;
            if (!disposed && row.isConnected && Number.isFinite(duration) && duration > 0) {
              rememberRecordingDuration(item, duration);
              const badge = row.querySelector('[data-media-duration]');
              badge.textContent = recordingDurationLabel(duration);
              badge.classList.remove('hidden');
            }
            pump();
          };
          probes.add(finish);
          probe.addEventListener('loadedmetadata', finish);
          probe.addEventListener('error', finish);
          timer = setTimeout(finish, 10000);
          probe.src = mediaMP4URL(item);
        }
      };
      panels.querySelectorAll('[data-media-switch]').forEach(row => observer.observe(row));
      panels._disposeSuggestionDurations = () => {
        disposed = true;
        observer.disconnect();
        queue.length = 0;
        [...probes].forEach(finish => finish());
      };
    }

    async function findRecordingWatchItem(itemID, gameName) {
      const params = new URLSearchParams({ pageSize: '96', dateRange: 'all' });
      const game = gameName.replace(/[®™©]/g, '').split(/\s+/).filter(Boolean).join(' ');
      if (game) params.set('game', game);
      for (let page = 1; currentView === 'recordings' && mediaViewMode === 'player' && selectedMediaItemID === itemID; page++) {
        params.set('page', String(page));
        const data = await SwiftBotAPI.getJSON(`/api/media?${params}`, { timeoutMs: 10000 });
        const item = (data.items || []).find(item => item.id === itemID);
        if (item) return item;
        if (page >= (data.totalPages || 1) || !(data.items || []).length) return null;
      }
      return null;
    }

    async function loadRecordingSuggestions(selected) {
      mediaSuggestionRequest?.abort();
      const request = new AbortController();
      mediaSuggestionRequest = request;
      const panels = document.getElementById('mediaPanels');
      panels._disposeSuggestions = () => { request.abort(); SwiftBotLifecycle.cancelViewTimer('recordings', mediaSuggestionSearchTimer); panels._disposeSuggestionDurations?.(); };
      const initial = mediaLibraryData?.items || [];
      renderRecordingSuggestions(selected, initial, { loading: true });
      const query = new URLSearchParams({ page: '1', pageSize: '12', dateRange: 'all' });
      const search = mediaSuggestionSearch.trim();
      if (search) query.set('search', search);
      const fetchItems = async (game) => {
        const params = new URLSearchParams(query);
        if (game) params.set('game', game);
        const data = await SwiftBotAPI.getJSON(`/api/media?${params}`, { signal: request.signal });
        return data.items || [];
      };
      // These reads don't mutate the library's filters, pagination or selection.
      const results = await Promise.allSettled([fetchItems(selected.gameName), ...(selected.gameName ? [fetchItems('')] : [])]);
      if (request.signal.aborted || currentView !== 'recordings' || mediaViewMode !== 'player' || mediaWatchItem?.id !== selected.id) return;
      renderRecordingSuggestions(selected, initial.concat(...results.filter(result => result.status === 'fulfilled').map(result => result.value)),
        { failed: results.every(result => result.status === 'rejected') });
    }

    let mediaLibraryLoading = false;

    function renderRecordingsView() {
      const header = document.getElementById('mediaHeader');
      const panels = document.getElementById('mediaPanels');
      if (!header || !panels) return;
      // Background updates must preserve the element, buffer and selection,
      // even when pagination or a temporarily missing node omits this item.
      const existingPlayer = panels.querySelector('#mediaPlayer');
      if (mediaViewMode === 'player' && existingPlayer?.dataset.itemID === selectedMediaItemID) return;
      releaseVideos(panels);
      const controls = document.getElementById('mediaControls');
      controls.replaceChildren();
      // Nothing loaded yet (Recordings was off, or the first load failed):
      // load it now instead of leaving the page blank.
      if (!mediaLibraryData) {
        header.innerHTML = '<div class="media-library-head"><h1 class="section-mini-title" tabindex="-1"><i class="lucide" data-lucide="film"></i> Recordings</h1></div>';
        if (mediaLibraryLoading) return;
        mediaLibraryLoading = true;
        panels.innerHTML = '<div class="placeholder" role="status">Loading recordings…</div>';
        ensureMediaLibrary()
          .then(() => { mediaLibraryLoading = false; if (currentView === 'recordings') renderRecordingsView(); })
          .catch((error) => {
            if (error?.stale) return;
            mediaLibraryLoading = false;
            if (currentView !== 'recordings') return;
            panels.innerHTML = `
              <div class="ub-empty glass" role="alert">
                <div class="ub-empty-title">Recordings didn’t load</div>
                <div class="ub-empty-sub">${escapeHTML(error?.message || 'The library isn’t available right now.')} Check that a recordings folder is set up in the SwiftBot app on the Mac.</div>
                <div class="ub-empty-actions"><button id="mediaRetry" class="secondary-action" type="button"><i class="lucide" data-lucide="refresh-cw"></i> Try again</button></div>
              </div>`;
            panels.querySelector('#mediaRetry')?.addEventListener('click', renderRecordingsView);
            refreshIcons();
          });
        return;
      }
      destroyActiveMediaHls();

      const items = mediaLibraryData.items || [];
      const sources = mediaLibraryData.sources || [];
      const selected = items.find(item => item.id === selectedMediaItemID) || (mediaViewMode === 'player' && mediaWatchItem?.id === selectedMediaItemID ? mediaWatchItem : null) || items[0] || null;
      if (selected && selectedMediaItemID !== selected.id) selectedMediaItemID = selected.id;

      if (mediaViewMode === 'player') return renderRecordingPlayer(header, panels, selected);
      renderRecordingLibrary(header, panels, controls, items, sources);
    }

    function renderRecordingPlayer(header, panels, selected) {
      header.innerHTML = `
        <div class="media-watch-header"><div class="media-player-title">
          <button id="mediaBackToLibrary" class="secondary-action" type="button"><i class="lucide" data-lucide="chevron-left"></i> Library</button>
          <h1 class="section-mini-title" tabindex="-1">${escapeHTML(selected ? (selected.gameName || 'Recording') : 'Recordings')}</h1>
          ${selected ? `<span class="media-subtle">${escapeHTML(relativeTime(selected.modifiedAt))}</span>` : ''}
        </div></div>
      `;
      mediaWatchItem = selected;
      panels.innerHTML = `
        <div class="media-player">
          <div class="media-watch-main">
            ${selected ? `
              <div class="media-stage">
                <video id="mediaPlayer" controls playsinline preload="metadata" tabindex="0" aria-label="${escapeHTML(recordingLabel(selected))}"></video>
                <button class="media-watch-play" type="button" aria-label="Play recording"><i class="lucide" data-lucide="play"></i></button>
                ${recordingPlayerControlsHTML()}
              </div>
              ${clipDetailsHTML(selected, { forWatch: true })}
              ${recordingCommentsHTML()}
            ` : '<div class="placeholder">Select a recording from the library to play it.</div>'}
          </div>
          <aside class="media-suggestions" aria-label="Suggested recordings">
            <div class="media-suggestions-head"><h2>More recordings</h2><button class="tertiary-action" type="button" data-media-view-all>View all <i class="lucide" data-lucide="chevron-right" aria-hidden="true"></i></button></div>
            <label class="search-field media-watch-search"><i class="lucide" data-lucide="search"></i><input type="search" id="mediaSuggestionSearch" placeholder="Search recordings…" aria-label="Search recordings" value="${escapeHTML(mediaSuggestionSearch)}" maxlength="200"></label>
            <div class="media-suggestions-list"></div>
          </aside>
        </div>
      `;

      panels.querySelector('#mediaSuggestionSearch')?.addEventListener('input', event => {
        mediaSuggestionSearch = event.target.value;
        mediaSuggestionRequest?.abort();
        SwiftBotLifecycle.cancelViewTimer('recordings', mediaSuggestionSearchTimer);
        if (selected) mediaSuggestionSearchTimer = SwiftBotLifecycle.setViewTimeout('recordings', () => loadRecordingSuggestions(mediaWatchItem), 250);
      });

      panels.querySelector('[data-media-view-all]')?.addEventListener('click', async () => {
        flushActiveMediaPlayback(panels.querySelector('#mediaPlayer'), 'progress');
        mediaViewMode = 'library';
        mediaFilterState = defaultMediaFilters();
        renderRecordingsView();
        document.querySelector('#appShell .content')?.scrollTo({ top: 0 });
        await refreshMediaLibrary();
      });
      header.querySelector('#mediaBackToLibrary')?.addEventListener('click', () => {
        flushActiveMediaPlayback(panels.querySelector('video'), 'progress');
        mediaViewMode = 'library';
        renderRecordingsView();
      });

      const primaryVideo = panels.querySelector('video');
      if (primaryVideo && selected) {
        primaryVideo.dataset.itemID = selected.id;
        const playButton = panels.querySelector('.media-watch-play');
        const updatePlayButton = () => playButton.classList.toggle('hidden', !primaryVideo.paused || primaryVideo.ended || !!primaryVideo.error);
        playButton.addEventListener('click', () => primaryVideo.play().catch(() => setMessage('This recording isn’t ready to play yet. Try again shortly.', 'error')));
        ['play', 'pause', 'ended', 'error', 'loadedmetadata', 'emptied'].forEach(event => primaryVideo.addEventListener(event, updatePlayButton));
        bindRecordingPlayerControls(primaryVideo, selected);
        bindRecordingWatchActions(panels, selected);
        bindRecordingComments(panels, selected);
        loadRecordingSuggestions(selected);
        attachRecordingPlayer(primaryVideo, selected);
        bindClipDetails(panels.querySelector('.clip-details'), primaryVideo, selected, async (game) => {
          flushActiveMediaPlayback(primaryVideo, 'progress');
          mediaViewMode = 'library';
          mediaLibraryLayout = 'games';
          renderRecordingsView();
          await refreshMediaLibrary({ game, page: 1 }, { scroll: true });
        });

        // Watch progress, for the "watched" stats.
        activeMediaPlayback.sessionID = createPlaybackSession(selected.id);
        activeMediaPlayback.itemID = selected.id;
        activeMediaPlayback.started = false;
        activeMediaPlayback.completed = false;
        activeMediaPlayback.lastSentSeconds = 0;
        primaryVideo.addEventListener('play', () => {
          if (activeMediaPlayback.started) return;
          activeMediaPlayback.started = true;
          sendMediaPlaybackEvent({
            sessionID: activeMediaPlayback.sessionID,
            itemID: activeMediaPlayback.itemID,
            event: 'started',
            watchedSeconds: Math.max(0, Math.floor(recordingPlaybackPosition(primaryVideo)))
          });
        });
        primaryVideo.addEventListener('timeupdate', () => {
          const watchedSeconds = Math.max(0, Math.floor(recordingPlaybackPosition(primaryVideo)));
          if (watchedSeconds - activeMediaPlayback.lastSentSeconds >= 15) flushActiveMediaPlayback(primaryVideo, 'progress');
        });
        primaryVideo.addEventListener('pause', () => flushActiveMediaPlayback(primaryVideo, 'progress'));
        primaryVideo.addEventListener('ended', () => {
          if (activeMediaPlayback.completed) return;
          activeMediaPlayback.completed = true;
          flushActiveMediaPlayback(primaryVideo, 'completed');
        });
      }
      refreshIcons();
    }

    function renderRecordingLibrary(header, panels, controls, items, sources) {
      const sourceOptions = [`<option value="">All sources</option>`].concat(
        sources.map(source => `<option value="${escapeHTML(source.id)}" ${mediaFilterState.source === source.id ? 'selected' : ''}>${escapeHTML(source.nodeName)} · ${escapeHTML(source.sourceName)}</option>`)
      ).join('');
      const games = mediaLibraryData.games || [];
      const gameOptions = [`<option value="">All games</option>`].concat(
        games.map(game => `<option value="${escapeHTML(game)}" ${mediaFilterState.game === game ? 'selected' : ''}>${escapeHTML(game)}</option>`)
      ).join('');
      const peopleMap = new Map();
      (dashboardConfig?.userTimezones?.members || []).forEach(m => { if (m?.id) peopleMap.set(m.id, m.name || m.id); });
      (mediaLibraryData.items || []).forEach(item => {
        (item.people || []).forEach(person => {
          const pid = person?.id || person?.userID || person?.userId;
          const pname = person?.name || person?.username || person?.displayName;
          if (pid && pname && !peopleMap.has(pid)) peopleMap.set(pid, pname);
        });
      });
      const peopleMembers = Array.from(peopleMap.entries()).map(([id, name]) => ({ id, name })).sort((a, b) => a.name.localeCompare(b.name));
      const personOptions = [`<option value="">Anyone</option>`].concat(
        peopleMembers.map(m => `<option value="${escapeHTML(m.id)}" ${mediaFilterState.person === m.id ? 'selected' : ''}>${escapeHTML(m.name)}</option>`)
      ).join('');
      const dateOptions = [
        ['all', 'Any time'],
        ['7d', 'Last 7 days'],
        ['30d', 'Last 30 days'],
        ['90d', 'Last 90 days']
      ].map(([value, label]) => `<option value="${value}" ${mediaFilterState.dateRange === value ? 'selected' : ''}>${label}</option>`).join('');

      // In Games view the chosen game is navigation, not a filter to clear.
      const filtered = Boolean(mediaFilterState.source || mediaFilterState.person || (mediaLibraryLayout !== 'games' && mediaFilterState.game) || (mediaFilterState.dateRange && mediaFilterState.dateRange !== 'all'));
      const gameSummaries = mediaLibraryData.gameSummaries || [];
      const showingGameWall = mediaLibraryLayout === 'games' && !mediaFilterState.game;
      const countLabel = showingGameWall
        ? `${gameSummaries.length} ${gameSummaries.length === 1 ? 'game' : 'games'}`
        : `${mediaLibraryData.totalItems || 0} ${(mediaLibraryData.totalItems || 0) === 1 ? 'recording' : 'recordings'}`;
      header.innerHTML = `
        <div class="media-library-head">
          <h1 class="section-mini-title" tabindex="-1"><i class="lucide" data-lucide="film"></i> Recordings</h1>
          <span class="media-subtle">${countLabel}</span>
          ${mediaLibraryData.coordinationStatus ? `<span class="media-subtle">${escapeHTML(mediaLibraryData.coordinationStatus)}</span>` : ''}
        </div>
      `;
      controls.innerHTML = `
        <div class="page-toolbar">
          <div class="segmented media-layout-toggle" role="group" aria-label="Library view">
            <button type="button" data-layout="recent" class="${mediaLibraryLayout === 'recent' ? 'active' : ''}" aria-pressed="${mediaLibraryLayout === 'recent'}"><i class="lucide" data-lucide="calendar-days"></i> Recent</button>
            <button type="button" data-layout="games" class="${mediaLibraryLayout === 'games' ? 'active' : ''}" aria-pressed="${mediaLibraryLayout === 'games'}"><i class="lucide" data-lucide="library"></i> Games</button>
          </div>
        </div>
        <div class="page-filters">
          ${mediaLibraryLayout === 'games' ? '' : `<select class="field-select" id="mediaGameFilter" aria-label="Game">${gameOptions}</select>`}
          <select class="field-select" id="mediaDateFilter" aria-label="Date">${dateOptions}</select>
          ${peopleMembers.length ? `<select class="field-select" id="mediaPersonFilter" aria-label="Who was there">${personOptions}</select>` : ''}
          ${sources.length > 1 || mediaFilterState.source ? `<select class="field-select" id="mediaSourceFilter" aria-label="Source">${sourceOptions}</select>` : ''}
          ${filtered ? '<button id="mediaApplyFilters" class="tertiary-action" type="button"><i class="lucide" data-lucide="x"></i> Clear</button>' : ''}
          ${sources.length ? '<button id="mediaWhoRecords" class="tertiary-action" type="button"><i class="lucide" data-lucide="users"></i> Who records</button>' : ''}
        </div>
      `;

      const now = Date.now();
      const oneDayMs = 24 * 60 * 60 * 1000;
      const accessQuery = mediaAccessQuery();
      const dayKey = (value) => {
        const d = new Date(value);
        return Number.isFinite(d.getTime()) ? d.toDateString() : '';
      };
      const dayLabel = (value) => {
        const d = new Date(value);
        if (!Number.isFinite(d.getTime())) return 'Undated';
        const today = new Date();
        const yesterday = new Date(today.getTime() - oneDayMs);
        if (d.toDateString() === today.toDateString()) return 'Today';
        if (d.toDateString() === yesterday.toDateString()) return 'Yesterday';
        return d.toLocaleDateString(undefined, { weekday: 'long', day: 'numeric', month: 'long', ...(d.getFullYear() !== today.getFullYear() ? { year: 'numeric' } : {}) });
      };
      const itemCard = (item) => {
        const modifiedMs = new Date(item.modifiedAt).getTime();
        // Recordings under 50 MB are usually a few seconds long (a misfire
        // or a cut-off save), so say so next to the size.
        const isShort = Number(item.sizeBytes) > 0 && Number(item.sizeBytes) < 50 * 1024 * 1024;
        const isRecent = Number.isFinite(modifiedMs) && (now - modifiedMs) < oneDayMs;
        const clock = Number.isFinite(modifiedMs) ? new Date(modifiedMs).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' }) : '';
        return `
          <button class="media-card" type="button" data-media-id="${escapeHTML(item.id)}" title="${escapeHTML(item.fileName)}" ${item.available === false ? 'disabled aria-label="Recording unavailable"' : ''}>
            <span class="media-thumb">
              <img src="${escapeHTML(localMediaURL(item.thumbnailURL, accessQuery))}" alt="" loading="lazy" data-fallback="next-sibling">
              <span class="media-thumb-fallback"><i class="lucide" data-lucide="film"></i></span>
              <video class="hover-preview" muted playsinline loop preload="none"></video>
              ${item.available === false ? '<span class="media-badge">Unavailable</span>' : isRecent ? '<span class="media-badge is-new">New</span>' : ''}
              <span class="media-badge is-size"${isShort ? ' title="Short recording, likely only a few seconds"' : ''}>${escapeHTML(formatFileSize(item.sizeBytes))}${isShort ? ' · Short' : ''}</span>
              <span class="media-play"><i class="lucide" data-lucide="play"></i></span>
            </span>
            <span class="media-card-text">
              <span class="media-card-title">${escapeHTML(mediaFilterState.game ? clipWhenLabel(item.modifiedAt) : (item.gameName || 'Unknown game'))}</span>
              <span class="media-card-meta">
                <span>${escapeHTML(mediaFilterState.game ? relativeTime(item.modifiedAt) : clock)}${sources.length > 1 ? ` · ${escapeHTML(item.nodeName)}` : ''}</span>
                ${clipPeopleHTML(item.people, 3).replace('member-people', 'member-people media-meta-people')}
              </span>
            </span>
          </button>`;
      };
      const sortedItems = [...items].sort((a, b) => {
        const ta = new Date(a.modifiedAt || 0).getTime();
        const tb = new Date(b.modifiedAt || 0).getTime();
        return (Number.isFinite(tb) ? tb : 0) - (Number.isFinite(ta) ? ta : 0);
      });
      const groups = [];
      sortedItems.forEach(item => {
        const key = dayKey(item.modifiedAt);
        let group = groups.find(g => g.key === key);
        if (!group) { group = { key, label: dayLabel(item.modifiedAt), items: [] }; groups.push(group); }
        group.items.push(item);
      });
      const totalPages = mediaLibraryData.totalPages || 1;
      const page = mediaLibraryData.page || 1;
      const posterURL = (name) => `/api/media/game-art?game=${encodeURIComponent(name)}${accessQuery}`;
      const posterArt = (name) => `
        <span class="media-poster-art" style="--poster-tint:${gameColor(name)};">
          <img src="${posterURL(name)}" alt="" loading="lazy" data-fallback="next-sibling">
          <span class="media-poster-fallback"><strong>${escapeHTML(gameInitials(name))}</strong><span>${escapeHTML(name)}</span></span>
        </span>`;
      const clipsLabel = (n) => `${n} ${n === 1 ? 'clip' : 'clips'}`;
      const selectedSummary = gameSummaries.find(g => g.name === mediaFilterState.game);
      if (mediaLibraryLayout === 'games' && mediaFilterState.game) loadMediaGameDetails(mediaFilterState.game);
      const onGamePage = mediaLibraryLayout === 'games' && mediaFilterState.game;
      const gameHero = onGamePage ? `
        <div class="media-game-actions">
          <button id="mediaBackToGames" class="secondary-action" type="button"><i class="lucide" data-lucide="chevron-left"></i> All games</button>
          ${mediaFilterState.game !== 'Unlabeled' ? '<button id="mediaFixGameMatch" class="secondary-action" type="button"><i class="lucide" data-lucide="wand-sparkles"></i> Fix Match</button>' : ''}
        </div>
        ${gameHeroHTML(mediaFilterState.game, {
          clipCount: mediaLibraryData.totalItems || 0,
          totalBytes: selectedSummary?.totalBytes || 0,
          latestAt: selectedSummary?.latestAt,
          items,
          artQuery: accessQuery
        })}` : '';

      if (showingGameWall) {
        panels.innerHTML = `
          <div class="media-library">
            ${filtered ? '' : latestClipsStripHTML(items, { thumbQuery: accessQuery })}
            ${gameSummaries.length ? `
              ${filtered ? '' : '<div class="ub-group-head media-wall-head"><h2>Games</h2></div>'}
              <div class="media-poster-grid">
                ${gameSummaries.map(game => `
                  <button class="media-poster" type="button" data-game-open="${escapeHTML(game.name)}" title="${escapeHTML(game.name)}">
                    ${posterArt(game.name)}
                    <span class="media-badge is-count">${game.clipCount}</span>
                    <span class="media-card-text">
                      <span class="media-card-title">${escapeHTML(game.name)}</span>
                      <span class="media-subtle">${clipsLabel(game.clipCount)}${game.latestAt ? ` · ${escapeHTML(relativeTime(game.latestAt))}` : ''}</span>
                    </span>
                  </button>`).join('')}
              </div>` : `
              <div class="ub-empty glass">
                <div class="ub-empty-title">${filtered ? 'No games match these filters' : 'No recordings yet'}</div>
                <div class="ub-empty-sub">${filtered ? 'Try a different game, person, or date range.' : 'Recordings from your configured media sources show up here once they finish writing.'}</div>
              </div>`}
            <div class="media-footer">
              <span class="media-subtle">Scanned ${timeAgoHTML(mediaLibraryData.generatedAt, 'never')} · Artwork from Steam and Twitch</span>
            </div>
          </div>`;
      } else {
      panels.innerHTML = `
        <div class="media-library">
          ${gameHero}
          ${items.length ? (onGamePage ? `
            <section class="ub-group">
              <div class="ub-group-head"><h2>Clips</h2></div>
              <div class="media-grid">${items.map(itemCard).join('')}</div>
            </section>` : groups.map(group => `
            <section class="ub-group">
              <div class="ub-group-head"><h2>${escapeHTML(group.label)}</h2></div>
              <div class="media-grid">${group.items.map(itemCard).join('')}</div>
            </section>`).join('')) : `
            <div class="ub-empty glass">
              <div class="ub-empty-title">${filtered ? 'No recordings match these filters' : 'No recordings yet'}</div>
              <div class="ub-empty-sub">${filtered ? 'Try a different game or a wider date range.' : 'Recordings from your configured media sources show up here once they finish writing.'}</div>
            </div>`}
          <div class="media-footer">
            <span class="media-subtle">Scanned ${timeAgoHTML(mediaLibraryData.generatedAt, 'never')}<span data-export-warning>${exportWarning}</span></span>
            ${totalPages > 1 ? `
              <div class="media-pager">
                <button id="mediaPrevPage" class="secondary-action" type="button" aria-label="Previous page" ${page <= 1 ? 'disabled' : ''}><i class="lucide" data-lucide="chevron-left"></i></button>
                <span class="media-subtle">Page ${page} of ${totalPages}</span>
                <button id="mediaNextPage" class="secondary-action" type="button" aria-label="Next page" ${page >= totalPages ? 'disabled' : ''}><i class="lucide" data-lucide="chevron-right"></i></button>
              </div>` : ''}
          </div>
        </div>
      `;
      }

      bindRecordingLibrary(panels, controls, items, sources, peopleMembers);
      refreshIcons();
    }

    function bindRecordingLibrary(panels, controls, items, sources, peopleMembers) {
      const { page = 1, totalPages = 1 } = mediaLibraryData;
      const openGame = game => refreshMediaLibrary({ game, page: 1 }, { scroll: true });
      panels.querySelectorAll('[data-game-open]').forEach(btn => btn.addEventListener('click', () => openGame(btn.dataset.gameOpen)));
      panels.querySelector('#mediaBackToGames')?.addEventListener('click', () => openGame(''));
      panels.querySelector('#mediaFixGameMatch')?.addEventListener('click', () => openFixMatch({ gameName: mediaFilterState.game }, { wholeGame: true }));
      const playItem = (item) => {
        if (!item || item.available === false) return;
        selectedMediaItemID = item.id;
        mediaViewMode = 'player';
        renderRecordingsView();
        document.querySelector('#appShell .content')?.scrollTo({ top: 0 });
      };
      bindGameHero(panels.querySelector('.game-hero'), () => playItem(items[0]));
      panels.querySelectorAll('[data-latest-index]').forEach(btn => btn.addEventListener('click', () => playItem(items[Number(btn.dataset.latestIndex)])));
      bindChoiceKeys(controls.querySelector('.media-layout-toggle'));
      controls.querySelectorAll('[data-layout]').forEach(btn => btn.addEventListener('click', async () => {
        if (btn.dataset.layout === mediaLibraryLayout) return;
        mediaLibraryLayout = btn.dataset.layout;
        try { localStorage.setItem('swiftbot.media.layout', mediaLibraryLayout); } catch {}
        // Switching views starts from the top: all games, or every recent clip.
        if (mediaFilterState.game) {
          await openGame('');
        } else {
          renderRecordingsView();
        }
        controls.querySelector('[data-layout].active')?.focus({ preventScroll: true });
      }));

      panels.querySelectorAll('[data-media-id]').forEach(node => {
        node.addEventListener('click', () => {
          flushActiveMediaPlayback(document.querySelector('#mediaPanels video'), 'progress');
          selectedMediaItemID = node.dataset.mediaId;
          mediaViewMode = 'player';
          renderRecordingsView();
        });
        node.addEventListener('mouseenter', () => {
          if (!mediaPreviewAllowed()) return;
          const video = node.querySelector('.hover-preview');
          if (!video || video.dataset.active === 'true') return;
          const item = items.find(entry => entry.id === node.dataset.mediaId);
          if (!item) return;
          video._hoverTimer = SwiftBotLifecycle.setViewTimeout('recordings', () => {
            if (!mediaPreviewAllowed()) return;
            video.dataset.active = 'true';
            video.style.display = 'block';
            // Uses the lighter prepared copy when there is one.
            video.src = mediaMP4URL(item, 'standard');
            video.play().catch(() => {
              stopHoverPreview(video);
            });
          }, 180);
        });
        node.addEventListener('mouseleave', () => {
          stopHoverPreview(node.querySelector('.hover-preview'));
        });
      });
      const applyMediaFilters = () => refreshMediaLibrary({
        source: controls.querySelector('#mediaSourceFilter')?.value || '',
        game: controls.querySelector('#mediaGameFilter')?.value ?? mediaFilterState.game,
        dateRange: controls.querySelector('#mediaDateFilter')?.value || 'all',
        person: controls.querySelector('#mediaPersonFilter')?.value || '',
        page: 1
      });
      controls.querySelectorAll('.page-filters select').forEach(select => select.addEventListener('change', applyMediaFilters));
      controls.querySelector('#mediaWhoRecords')?.addEventListener('click', () => openWhoRecords(sources, peopleMembers));
      controls.querySelector('#mediaApplyFilters')?.addEventListener('click', async () => {
        controls.querySelectorAll('.page-filters select').forEach(select => { select.value = select.id === 'mediaDateFilter' ? 'all' : ''; });
        await applyMediaFilters();
      });
      panels.querySelector('#mediaPrevPage')?.addEventListener('click', () => {
        if (page > 1) return refreshMediaLibrary({ page: page - 1 });
      });
      panels.querySelector('#mediaNextPage')?.addEventListener('click', () => {
        if (page < totalPages) return refreshMediaLibrary({ page: page + 1 });
      });
    }
