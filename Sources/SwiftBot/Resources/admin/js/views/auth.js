    let csrfToken = null;
    let currentUser = null;
    let authOptions = { discordEnabled: true, localEnabled: false };
    function defaultDiscordAvatar(userID) {
      try {
        const mod = Number(BigInt(userID) % 6n);
        return `https://cdn.discordapp.com/embed/avatars/${mod}.png`;
      } catch {
        return 'https://cdn.discordapp.com/embed/avatars/0.png';
      }
    }

    function applyUserAvatar(user) {
      const avatarURL = user.avatar
        ? `https://cdn.discordapp.com/avatars/${user.id}/${user.avatar}.png?size=128`
        : defaultDiscordAvatar(user.id);
      const sidebarAvatar = document.getElementById('sidebarAvatar');
      if (sidebarAvatar) sidebarAvatar.src = avatarURL;
      const display = user.globalName || user.username || 'Discord User';
      const handle = user.discriminator && user.discriminator !== '0'
        ? `${user.username || 'user'}#${user.discriminator}`
        : `@${user.username || 'user'}`;
      const sidebarDisplay = document.getElementById('sidebarDisplayName');
      const sidebarUsername = document.getElementById('sidebarUsername');
      if (sidebarDisplay) sidebarDisplay.textContent = display;
      if (sidebarUsername) sidebarUsername.textContent = handle;
    }

    function showSurface(surface) {
      if (surface !== 'admin') SwiftBotLifecycle.transitionTo(null);
      document.getElementById('appShell').classList.toggle('active', surface === 'admin');
      document.getElementById('memberHome').classList.toggle('hidden', surface !== 'member');
      document.getElementById('authScreen').classList.toggle('hidden', surface !== 'auth');
      if (surface === 'auth') populateAuthSymbols();
      else document.getElementById('bgSymbols').replaceChildren();
      refreshIcons();
    }

    function showAuthScreen() {
      const localFile = location.protocol === 'file:';
      loadUserPrefs();
      applyUserPrefs();
      setAuthFeedback();
      document.getElementById('localAuthForm').reset();
      document.getElementById('authShowPassword').setAttribute('aria-expanded', 'false');
      if (localFile) document.getElementById('authBotAvatar').src = '../SwiftBird3.png';
      showSurface('auth');
      applyAuthOptions();
      if (!localFile) refreshSignInOptions();
    }

    async function refreshSignInOptions() {
      const host = document.getElementById('authFeedback');
      readNotice(host);
      try {
        await loadAuthOptions();
      } catch (error) {
        if (currentUser || error.stale) return;
        readNotice(host, 'sign-in options', { retry: refreshSignInOptions });
      }
    }

    function setAuthFeedback(message = '', kind = '') {
      const node = document.getElementById('authFeedback');
      if (!node) return;
      node.textContent = message;
      node.className = `auth-feedback${kind ? ` ${kind}` : ''}`;
    }

    // Who signed in last on this browser, so the sign-in page can greet
    // them, use their theme and wallpaper, and say when a session ran out.
    const LAST_USER_KEY = 'swiftbot.webui.lastUser';
    function lastSignedInUser() {
      try { return JSON.parse(localStorage.getItem(LAST_USER_KEY) || 'null'); } catch { return null; }
    }
    function rememberSignedInUser(user, change = {}) {
      try {
        const previous = lastSignedInUser() || {};
        localStorage.setItem(LAST_USER_KEY, JSON.stringify({
          ...previous,
          ...(user ? { id: user.id, name: user.globalName || user.username || '', expiresAt: user.sessionExpiresAt || null, signedOut: false } : {}),
          ...change
        }));
      } catch {}
    }

    function applyAuthOptions() {
      const discordButton = document.getElementById('discordAuthButton');
      const localForm = document.getElementById('localAuthForm');
      const showPassword = document.getElementById('authShowPassword');
      const notice = document.getElementById('authNotice');

      // Password sign-in only works on this network, never through a tunnel.
      const host = window.location.hostname;
      const isLocal = host === 'localhost' || host === '127.0.0.1' || host.endsWith('.local') || /^(\d{1,3}\.){3}\d{1,3}$/.test(host);
      const localAllowed = authOptions.localEnabled && isLocal;
      const discord = !!authOptions.discordEnabled;
      const passkeys = !!(authOptions.passkeysEnabled && window.isSecureContext && window.PublicKeyCredential);
      document.getElementById('passkeyAuthButton')?.classList.toggle('hidden', !passkeys);

      // Discord is the main way in; with both on, the password form waits
      // behind a link. With only one, it's simply shown.
      if (discordButton) discordButton.classList.toggle('hidden', !discord);
      const formOpen = localAllowed && (!discord || showPassword?.getAttribute('aria-expanded') === 'true');
      localForm?.classList.toggle('hidden', !formOpen);
      showPassword?.classList.toggle('hidden', !(discord && localAllowed) || formOpen);

      const botName = (authOptions.botName || getCachedBotName?.() || 'SwiftBot').trim() || 'SwiftBot';
      const nameNode = document.getElementById('authBotName');
      if (nameNode) nameNode.textContent = botName;
      // Signed in, the page title names the current page (syncViewLocation).
      if (!currentUser) document.title = botName;

      // The SwiftBird head is the sign-in mark; the initial only shows if
      // the image can't load.
      const avatar = document.getElementById('authBotAvatar');
      const initial = document.getElementById('authBotInitial');
      if (avatar && initial) {
        initial.textContent = botName.charAt(0).toUpperCase();
        const showInitial = () => { avatar.classList.add('hidden'); initial.classList.remove('hidden'); };
        avatar.onerror = showInitial;
        if (avatar.complete && !avatar.naturalWidth) showInitial();
      }

      const status = document.getElementById('authBotStatus');
      status?.classList.toggle('hidden', typeof authOptions.botOnline !== 'boolean');
      if (status && typeof authOptions.botOnline === 'boolean') {
        status.classList.toggle('is-online', authOptions.botOnline);
        document.getElementById('authBotStatusText').textContent = authOptions.botOnline ? 'Online' : 'Offline';
      }

      const last = lastSignedInUser();
      const greeting = document.getElementById('authGreeting');
      if (greeting) greeting.textContent = last?.name ? `Welcome back, ${last.name}.` : `Sign in to manage ${botName}.`;

      let message = '';
      if (!discord && !localAllowed && !passkeys) {
        message = 'Sign-in isn’t available from here. Open SwiftBot on its Mac to set it up.';
      } else if (sessionEndedMidUse || (last && !last.signedOut && last.expiresAt && new Date(last.expiresAt) < new Date())) {
        message = 'Your session ended. Sign in again to pick up where you left off.';
      }
      if (notice) {
        notice.textContent = message;
        notice.classList.toggle('hidden', !message);
      }
    }

    document.getElementById('authShowPassword')?.addEventListener('click', (e) => {
      e.currentTarget.setAttribute('aria-expanded', 'true');
      applyAuthOptions();
      document.getElementById('localAuthUsername')?.focus();
    });
    document.getElementById('discordAuthButton')?.addEventListener('click', (e) => {
      const button = e.currentTarget;
      try { if (viewFromHash()) sessionStorage.setItem(returnViewKey, viewFromHash()); } catch {}
      button.classList.add('is-loading');
      button.querySelector('span').textContent = 'Opening Discord…';
      // Coming back with the browser's back button shouldn't leave it stuck.
      setTimeout(() => {
        button.classList.remove('is-loading');
        button.querySelector('span').textContent = 'Continue with Discord';
      }, 8000);
    });

    // A session that ends mid-use (they last a day, or one was revoked) turns
    // every API call into a 401. Go back to sign-in once, with a note, rather
    // than leaving a trail of "couldn't save" errors. Only the plain
    // `unauthorized` error counts: `reauth_required` asks for a fresh sign-in
    // before one sensitive change and keeps the session.
    let sessionEndedMidUse = false;
    const pageFetch = window.fetch.bind(window);
    window.fetch = async (input, init) => {
      const session = currentUser;
      const response = await pageFetch(input, init);
      if (response.status === 401 && currentUser && !sessionEndedMidUse) {
        const url = new URL(typeof input === 'string' ? input : input.url, location.href);
        if (url.origin === location.origin && url.pathname.startsWith('/api/')) {
          const body = await response.clone().json().catch(() => ({}));
          if (body.error === 'unauthorized' && session === currentUser && session) endSession(true);
        }
      }
      return response;
    };

    function endSession(expired) {
      sessionEndedMidUse = expired;
      if (!expired) rememberSignedInUser(null, { signedOut: true });
      csrfToken = null;
      currentUser = null;
      mediaAccessToken = null;
      mediaAccessTokenExpiresAt = 0;
      dismissRouteDialogs();
      closeHomePalette();
      resetMemberHome();
      setMessage('');
      showAuthScreen();
    }

    // Discord sign-in comes back to "/", so remember the page to reopen.
    const returnViewKey = 'swiftbot.returnView';
    function takeReturnView() {
      try {
        const view = sessionStorage.getItem(returnViewKey) || '';
        sessionStorage.removeItem(returnViewKey);
        return view;
      } catch { return ''; }
    }

    async function loadMe() {
      const response = await fetch('/api/me');
      if (!response.ok) return null;
      const data = await response.json();
      sessionEndedMidUse = false;
      csrfToken = data.csrfToken;
      currentUser = data;
      rememberSignedInUser(data);
      applyUserAvatar(data);
      loadUserPrefs();
      applyUserPrefs();
      return data;
    }

    async function loadAuthOptions() {
      const data = await SwiftBotAPI.getJSON('/api/auth/options', { channel: 'auth-options' });
      authOptions.discordEnabled = !!data.discordEnabled;
      authOptions.localEnabled = !!data.localEnabled;
      authOptions.passkeysEnabled = !!data.passkeysEnabled;
      authOptions.botName = data.botName || '';
      authOptions.botOnline = typeof data.botOnline === 'boolean' ? data.botOnline : undefined;
      applyAuthOptions();
    }

    function passkeyDecode(value) {
      const encoded = value.replace(/-/g, '+').replace(/_/g, '/');
      return Uint8Array.from(atob(encoded + '='.repeat((4 - encoded.length % 4) % 4)), c => c.charCodeAt(0));
    }
    function passkeyEncode(value) {
      return btoa(String.fromCharCode(...new Uint8Array(value))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=/g, '');
    }
    async function passkeyRequest(path, body) {
      const response = await fetch('/auth/passkeys/' + path, {
        method: body === undefined ? 'GET' : 'POST',
        headers: { 'Content-Type': 'application/json', 'X-Admin-CSRF': csrfToken || '' },
        body: body === undefined ? undefined : JSON.stringify(body)
      });
      const { payload } = await SwiftBotAPI.parseResponseBody(response);
      if (!response.ok) {
        if (payload?.message) throw new Error(payload.message);
        if (response.status === 404) throw new Error('Passkeys aren’t available on this server.');
        throw new Error(`Couldn’t complete the passkey request (HTTP ${response.status}).`);
      }
      if (!payload || typeof payload !== 'object') {
        throw new Error('Passkey service returned an unexpected response.');
      }
      return payload;
    }
    function serializePasskey(credential) {
      const response = { clientDataJSON: passkeyEncode(credential.response.clientDataJSON) };
      for (const field of ['attestationObject', 'authenticatorData', 'signature', 'userHandle']) {
        if (credential.response[field]) response[field] = passkeyEncode(credential.response[field]);
      }
      return { id: credential.id, rawId: passkeyEncode(credential.rawId), type: credential.type, response };
    }
    async function runPasskeyCeremony(register, name) {
      const kind = register ? 'register' : 'login';
      const options = await passkeyRequest(kind + '/options', register ? { name } : {});
      options.publicKey.challenge = passkeyDecode(options.publicKey.challenge);
      if (register) options.publicKey.user.id = passkeyDecode(options.publicKey.user.id);
      for (const field of ['allowCredentials', 'excludeCredentials']) {
        if (options.publicKey[field]) options.publicKey[field].forEach(c => c.id = passkeyDecode(c.id));
      }
      const credential = await navigator.credentials[register ? 'create' : 'get']({ publicKey: options.publicKey });
      if (!credential) throw new Error('No passkey was selected.');
      return passkeyRequest(kind + '/finish', { ceremony: options.ceremony, credential: serializePasskey(credential) });
    }
    document.getElementById('passkeyAuthButton')?.addEventListener('click', async (event) => {
      const button = event.currentTarget;
      button.disabled = true;
      setAuthFeedback('Choose your passkey…');
      try {
        await runPasskeyCeremony(false);
        setAuthFeedback('');
        await bootstrap();
      } catch (error) {
        setAuthFeedback(error.name === 'NotAllowedError' ? 'Passkey sign-in was cancelled. You can try again or continue with Discord.' : error.message, 'error');
      } finally { button.disabled = false; }
    });
    function openPasskeyPreferences() {
      showModal('Passkeys', `
        <div id="prefsPasskeys"><div class="ub-row"><div class="ub-row-text"><div class="ub-row-desc" role="status">Loading passkeys…</div></div></div></div>
        <p class="ub-help prefs-note">Passkeys are saved for this SwiftBot Mac and address. <a class="ub-inline-link" href="/auth/discord/login">Sign in with Discord again</a> before adding one, or to recover access.</p>
      `, '<button class="secondary-action" type="button" data-action="hideModal">Done</button>', { extraClass: 'passkeys-modal' });
      refreshIcons();
      loadPasskeyPreferences();
    }

    async function loadPasskeyPreferences() {
      const container = document.getElementById('prefsPasskeys');
      if (!container) return;
      if (!window.isSecureContext || !window.PublicKeyCredential) {
        container.innerHTML = `<div class="ub-row"><span class="prefs-passkey-icon" aria-hidden="true"><i class="lucide" data-lucide="key-round"></i></span><div class="ub-row-text"><div class="ub-row-title">Passkeys unavailable</div><div class="ub-row-desc">Open SwiftBot at its HTTPS address in a browser that supports passkeys.</div></div></div>`;
        refreshIcons();
        return;
      }
      try {
        const data = await passkeyRequest('list');
        if (!container.isConnected) return;
        container.innerHTML = `
          <div class="ub-row">
            <span class="prefs-passkey-icon" aria-hidden="true"><i class="lucide" data-lucide="fingerprint"></i></span>
            <div class="ub-row-text"><div class="ub-row-title">Sign in with a passkey</div><div class="ub-row-desc">Use Touch ID, Face ID, or your device’s screen lock.</div></div>
            <span class="prefs-chip">${data.credentials.length ? `${data.credentials.length} saved` : 'Not set up'}</span>
          </div>
          ${data.credentials.length ? data.credentials.map(c => `<div class="ub-row">
            <span class="prefs-passkey-icon" aria-hidden="true"><i class="lucide" data-lucide="key-round"></i></span>
            <div class="ub-row-text"><div class="ub-row-title prefs-passkey-name">${escapeHTML(c.name)}</div><div class="ub-row-desc">Added ${escapeHTML(new Date(c.createdAt).toLocaleDateString(undefined, { day: 'numeric', month: 'short', year: 'numeric' }))}</div></div>
            <button type="button" class="secondary-action is-destructive" data-remove-passkey="${escapeHTML(c.id)}" data-passkey-name="${escapeHTML(c.name)}" aria-label="Remove ${escapeHTML(c.name)}">Remove</button>
          </div>`).join('') : ''}
          <form id="prefsPasskeyForm" class="ub-row prefs-passkey-add">
            <div class="ub-row-text"><label class="ub-row-title" for="prefsPasskeyName">Add a passkey</label><div class="ub-row-desc" id="prefsPasskeyNameHint">Give it a name you’ll recognise.</div></div>
            <div class="prefs-passkey-entry"><input id="prefsPasskeyName" class="field-input" maxlength="80" placeholder="My Mac" aria-describedby="prefsPasskeyNameHint" autocomplete="off"><button id="prefsAddPasskey" class="secondary-action" type="submit"><i class="lucide" data-lucide="plus" aria-hidden="true"></i> Add passkey</button></div>
          </form>
          <p id="prefsPasskeyFeedback" class="ub-help prefs-passkey-feedback" role="status" aria-live="polite"></p>`;
        refreshIcons();
        const feedback = container.querySelector('#prefsPasskeyFeedback');
        container.querySelector('#prefsPasskeyForm').addEventListener('submit', async event => {
          event.preventDefault();
          const button = container.querySelector('#prefsAddPasskey');
          if (button.disabled) return;
          button.disabled = true;
          feedback.textContent = 'Follow your device’s instructions to save the passkey…';
          try {
            await runPasskeyCeremony(true, container.querySelector('#prefsPasskeyName').value.trim() || 'Passkey');
            await loadPasskeyPreferences();
          } catch (error) {
            feedback.textContent = error.name === 'NotAllowedError' ? 'Adding a passkey was cancelled.' : error.message;
          } finally { if (button.isConnected) button.disabled = false; }
        });
        container.querySelectorAll('[data-remove-passkey]').forEach(button => button.addEventListener('click', async () => {
          const accepted = await confirmDialog({
            title: 'Remove this passkey?',
            message: `You won’t be able to sign in to this SwiftBot Mac with “${button.dataset.passkeyName}” again.`,
            confirmLabel: 'Remove', destructive: true
          });
          if (!accepted || !button.isConnected || button.disabled) return;
          button.disabled = true;
          try {
            await passkeyRequest('remove', { id: button.dataset.removePasskey });
            if (currentUser?.signInMethod === 'passkey') await bootstrap();
            else if (button.isConnected && button.closest('#modalOverlay.active')) await loadPasskeyPreferences();
          } catch (error) { feedback.textContent = error.message; button.disabled = false; }
        }));
      } catch (error) {
        if (container.isConnected) {
          container.innerHTML = `<div class="ub-row"><div class="ub-row-text"><div class="ub-row-title">Couldn’t load passkeys</div><div class="ub-row-desc" role="status">${escapeHTML(error.message)}</div></div></div>`;
        }
      }
    }

    async function loginLocal(event) {
      event?.preventDefault?.();
      const username = document.getElementById('localAuthUsername')?.value?.trim() || '';
      const password = document.getElementById('localAuthPassword')?.value || '';
      if (!username || !password) {
        setAuthFeedback('Enter the username and password.', 'error');
        return;
      }

      const submit = document.getElementById('localAuthSubmit');
      if (submit?.disabled) return;
      if (submit) submit.disabled = true;
      setAuthFeedback('Signing in…');

      try {
        const response = await fetch('/auth/local/login', {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json'
          },
          body: JSON.stringify({ username, password })
        });

        const payload = await response.json().catch(() => ({}));
        if (!response.ok) {
          if (response.status === 401) {
            throw new Error('That username and password don’t match.');
          }
          if (response.status === 403 && payload.error === 'local_auth_disabled') {
            throw new Error('Password sign-in is turned off.');
          }
          if (response.status === 403 && payload.error === 'local_auth_local_only') {
            throw new Error('Password sign-in only works on this Mac’s network. Continue with Discord instead.');
          }
          throw new Error('Local sign-in failed.');
        }

        document.getElementById('localAuthPassword').value = '';
        setAuthFeedback('');
        await bootstrap();
      } catch (error) {
        setAuthFeedback(error.message || 'Local sign-in failed.', 'error');
      } finally {
        if (submit) submit.disabled = false;
      }
    }

    document.getElementById('localAuthForm')?.addEventListener('submit', loginLocal);

    let signingOut = false;
    async function logout(event) {
      if (!currentUser || signingOut) return;
      const session = currentUser;
      const button = event?.currentTarget;
      signingOut = true;
      if (button) button.disabled = true;
      try {
        const result = await postJSON('/auth/logout', {});
        if (result?.ok !== true) throw new Error();
        if (currentUser === session) endSession(false);
      } catch {
        if (currentUser === session) setMessage('Couldn’t confirm sign-out. Try again.', 'error');
      } finally {
        signingOut = false;
        if (button) button.disabled = false;
      }
    }

    for (const id of ['sidebarLogout', 'mobileLogout', 'memberLogout']) {
      document.getElementById(id).addEventListener('click', logout);
    }

    function getAppleIconPalette() {
      const explicit = document.documentElement.getAttribute('data-theme');
      const isLight = explicit === 'light'
        || (!explicit && window.matchMedia && window.matchMedia('(prefers-color-scheme: light)').matches);

      // If dark mode, return a slightly more saturated palette to pop through the glass.
      if (!isLight) {
        return [
          '#3b82f6', '#6366f1', '#a855f7', '#ec4899', '#ef4444',
          '#f97316', '#22c55e', '#10b981', '#06b6d4', '#0ea5e9'
        ];
      }

      return [
        '#007AFF', // systemBlue
        '#5856D6', // systemIndigo
        '#AF52DE', // systemPurple
        '#FF2D55', // systemPink
        '#FF3B30', // systemRed
        '#FF9500', // systemOrange
        '#34C759', // systemGreen
        '#00C7BE', // systemMint
        '#30B0C7', // systemTeal
        '#32ADE6', // systemCyan
      ];
    }

    function populateAuthSymbols() {
      const container = document.getElementById('bgSymbols');
      if (!container) return;
      const palette = getAppleIconPalette();
      if (!window.lucide) return;
      const icons = [
        'Terminal', 'Sparkles', 'List', 'Network', 'Bot', 'Zap', 'Film', 'Activity',
        'CirclePlay', 'Mic', 'Layers', 'Filter', 'Users', 'Shield', 'Settings', 'ScanSearch',
        'RefreshCw', 'Download', 'Clock', 'Wrench', 'Server', 'Cpu', 'Lock'
      ].map(name => lucide.icons[name]).filter(Boolean);
      const symbols = document.createDocumentFragment();
      const count = 170;
      for (let i = 0; i < count; i++) {
        const wrap = document.createElement('span');
        const duration = 30 + Math.random() * 40;
        const delay = Math.random() * duration;
        const size = 14 + Math.floor(Math.random() * 22);
        const color = palette
          ? palette[Math.floor(Math.random() * palette.length)]
          : 'currentColor';

        wrap.style.left = `${Math.random() * 100}%`;
        wrap.style.width = `${size}px`;
        wrap.style.height = `${size}px`;
        wrap.style.setProperty('--float-duration', `${duration}s`);
        wrap.style.setProperty('--float-delay', `-${delay.toFixed(2)}s`);

        const symbol = lucide.createElement(icons[Math.floor(Math.random() * icons.length)]);
        symbol.setAttribute('stroke', color);
        symbol.setAttribute('aria-hidden', 'true');
        wrap.appendChild(symbol);
        symbols.appendChild(wrap);
      }
      container.replaceChildren(symbols);
    }
