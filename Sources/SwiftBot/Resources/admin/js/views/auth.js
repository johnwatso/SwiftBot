    let csrfToken = null;
    let currentUser = null;
    let authOptions = { ready: false };
    let passwordWait = null;
    const signInTimeoutMs = 10000;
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
      SwiftBotLifecycle.clearViewTimers('admin');
      if (surface === 'admin') {
        SwiftBotLifecycle.setAdminInterval(() => {
          if (document.visibilityState === 'visible') updateSidebarAlerts();
        }, 30000);
      } else {
        SwiftBotLifecycle.transitionTo(null);
        hideSaveStatus();
      }
      document.getElementById('appShell').classList.toggle('active', surface === 'admin');
      document.getElementById('memberHome').classList.toggle('hidden', surface !== 'member');
      document.getElementById('authScreen').classList.toggle('hidden', surface !== 'auth');
      if (surface === 'auth') {
        if (!document.getElementById('bgSymbols').childElementCount) populateAuthSymbols();
      } else {
        document.getElementById('bgSymbols').replaceChildren();
        clearPasswordWait();
        resetDiscordSignIn();
      }
      refreshIcons();
    }

    function showAuthScreen(restoreFocus = false) {
      const localFile = location.protocol === 'file:';
      loadUserPrefs();
      applyUserPrefs();
      authOptions = { ready: localFile, discordEnabled: localFile };
      document.getElementById('authRetrySession').classList.add('hidden');
      setAuthFeedback();
      document.getElementById('localAuthForm').reset();
      document.getElementById('authShowPassword').setAttribute('aria-expanded', 'false');
      if (localFile) document.getElementById('authBotAvatar').src = '../SwiftBird3.png';
      showSurface('auth');
      applyAuthOptions();
      if (!localFile) refreshSignInOptions(restoreFocus);
    }

    async function refreshSignInOptions(restoreFocus = false) {
      const host = document.getElementById('authFeedback');
      readNotice(host, 'sign-in options');
      try {
        await loadAuthOptions();
        readNotice(host);
        if (restoreFocus && document.activeElement === document.body && !currentUser) {
          const first = document.querySelector('#authScreen :is(a, button, input):not(.hidden, .hidden *, :disabled)');
          (first || document.getElementById('authNotice')).focus();
        }
      } catch (error) {
        if (currentUser || error.stale) return;
        const notice = readNotice(host, 'sign-in options', { retry: () => refreshSignInOptions(true) });
        if (restoreFocus && document.activeElement === document.body) notice.querySelector('button').focus();
      }
    }

    function setAuthFeedback(message = '', kind = '', field) {
      const node = document.getElementById('authFeedback');
      if (!node) return;
      const invalid = document.querySelector('#localAuthForm [aria-invalid]');
      invalid?.removeAttribute('aria-invalid');
      invalid?.removeAttribute('aria-describedby');
      node.textContent = message;
      node.className = `auth-feedback${kind ? ` ${kind}` : ''}`;
      if (field) {
        field.setAttribute('aria-invalid', 'true');
        field.setAttribute('aria-describedby', node.id);
        field.focus();
      }
      if (kind === 'error') node.scrollIntoView({ block: 'nearest' });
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
      const discordEnabled = !!authOptions.discordEnabled;
      const passkeys = !!(authOptions.passkeysEnabled && window.isSecureContext && window.PublicKeyCredential);
      const alternatives = discordEnabled || passkeys;
      const formOpen = localAllowed && (!alternatives || showPassword.getAttribute('aria-expanded') === 'true');
      const discord = discordEnabled && !formOpen;
      discordButton.classList.toggle('hidden', !discord);
      document.getElementById('passkeyAuthButton').classList.toggle('hidden', !passkeys || formOpen);
      localForm.classList.toggle('hidden', !formOpen);
      showPassword.classList.toggle('hidden', !localAllowed || formOpen);
      document.getElementById('authBack').classList.toggle('hidden', !formOpen || !alternatives);
      if (formOpen) updatePasswordWait();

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
      greeting.textContent = formOpen ? 'Use the local admin account set up on the SwiftBot Mac.'
        : last?.name && !last.signedOut ? `Welcome back, ${last.name}.` : 'Sign in to continue.';

      let message = '';
      if (authOptions.ready && !alternatives && !localAllowed) {
        greeting.textContent = 'Sign-in isn’t available from here.';
        message = 'Ask your server admin for the sign-in address. If you run this bot, check sign-in settings in SwiftBot on the Mac.';
      } else if (sessionEndedMidUse || (last && !last.signedOut && last.expiresAt && new Date(last.expiresAt) < new Date())) {
        message = 'Your session ended. Sign in again to pick up where you left off.';
      }
      if (notice) {
        notice.textContent = message;
        notice.classList.toggle('hidden', !message);
      }
    }

    document.getElementById('authShowPassword')?.addEventListener('click', (e) => {
      setAuthFeedback();
      e.currentTarget.setAttribute('aria-expanded', 'true');
      applyAuthOptions();
      document.getElementById('localAuthUsername')?.focus();
    });
    function closeLocalSignIn() {
      const back = document.getElementById('authBack');
      if (back.disabled || back.classList.contains('hidden')) return;
      if (!document.getElementById('authRetrySession').classList.contains('hidden')) {
        showAuthScreen(true);
        return;
      }
      const opener = document.getElementById('authShowPassword');
      document.getElementById('localAuthPassword').value = '';
      setAuthFeedback();
      opener.setAttribute('aria-expanded', 'false');
      applyAuthOptions();
      opener.focus();
    }
    document.getElementById('authBack').addEventListener('click', closeLocalSignIn);
    document.getElementById('authScreen').addEventListener('keydown', event => {
      if (event.key === 'Escape' && !event.isComposing) closeLocalSignIn();
    });
    let discordResetTimer;
    function resetDiscordSignIn() {
      SwiftBotLifecycle.cancelViewTimer(null, discordResetTimer);
      const button = document.getElementById('discordAuthButton');
      button.classList.remove('is-loading');
      button.querySelector('span').textContent = 'Continue with Discord';
    }
    document.getElementById('discordAuthButton')?.addEventListener('click', (e) => {
      setAuthFeedback();
      const button = e.currentTarget;
      try { if (viewFromHash()) sessionStorage.setItem(returnViewKey, viewFromHash()); } catch {}
      button.classList.add('is-loading');
      button.querySelector('span').textContent = 'Opening Discord…';
      // Coming back with the browser's back button shouldn't leave it stuck.
      SwiftBotLifecycle.cancelViewTimer(null, discordResetTimer);
      discordResetTimer = SwiftBotLifecycle.setViewTimeout(null, resetDiscordSignIn, 8000);
    });

    let sessionEndedMidUse = false;

    function endSession(expired) {
      SwiftBotAPI.setUnauthorizedHandler(null);
      sessionEndedMidUse = expired;
      if (!expired) rememberSignedInUser(null, { signedOut: true });
      csrfToken = null;
      currentUser = null;
      clearMediaAccess();
      clearBotStatusWatch();
      // Never carry a paused inspector or a cached report into another session.
      document.querySelectorAll('[data-run-history]').forEach(host => host.replaceChildren());
      for (const category of Object.keys(automationData)) automationData[category] = null;
      clearSweepAccess();
      clearActivityAccess();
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

    function showSessionCheck(message, failed = false) {
      const retry = document.getElementById('authRetrySession');
      authOptions = { ready: false, botName: authOptions.botName };
      document.getElementById('localAuthPassword').value = '';
      setAuthFeedback();
      if (document.getElementById('authScreen').classList.contains('hidden')) showSurface('auth');
      applyAuthOptions();
      document.getElementById('authGreeting').textContent = message;
      document.getElementById('authNotice').classList.add('hidden');
      retry.classList.toggle('hidden', !failed);
      document.getElementById('authBack').classList.toggle('hidden', !failed);
      if (failed) retry.focus();
    }

    // A retry only reads the session. Never repeat a password or passkey submission.
    async function checkWebSession({ verify = false, retry = false } = {}) {
      const session = currentUser;
      const checking = () => showSessionCheck('Checking your session…');
      let pending;
      if (verify || retry) checking();
      else if (!session) pending = SwiftBotLifecycle.setViewTimeout(null, checking, 150);
      try {
        return await loadMe();
      } catch (error) {
        if (session) {
          if (currentUser !== session) return null;
          if (error.status === 401) endSession(true);
          else throw error;
          return null;
        }
        if (error.status === 401 && !verify) {
          showAuthScreen(retry);
          return null;
        }
        showSessionCheck(error.status === 401
          ? 'We couldn’t confirm your sign-in. Check again or choose another sign-in method.'
          : 'Your session is temporarily unavailable. Check your connection and try again.', true);
        document.getElementById('authRetrySession').onclick = () => bootstrap({ verify, retry: true });
        return null;
      } finally {
        if (pending) SwiftBotLifecycle.cancelViewTimer(null, pending);
      }
    }

    async function loadMe() {
      const data = await SwiftBotAPI.getJSON('/api/me', { timeoutMs: signInTimeoutMs });
      if (!data?.id) throw new Error('Couldn’t confirm the current session.');
      sessionEndedMidUse = false;
      csrfToken = data.csrfToken;
      currentUser = data;
      SwiftBotAPI.setUnauthorizedHandler(() => endSession(true));
      rememberSignedInUser(data);
      applyUserAvatar(data);
      loadUserPrefs();
      applyUserPrefs();
      return data;
    }

    async function loadAuthOptions() {
      const data = await SwiftBotAPI.getJSON('/api/auth/options', { channel: 'auth-options', timeoutMs: signInTimeoutMs });
      if (!data || typeof data !== 'object' || Array.isArray(data)) throw new Error('Invalid sign-in options.');
      authOptions = {
        ready: true,
        discordEnabled: data.discordEnabled === true,
        localEnabled: data.localEnabled === true,
        passkeysEnabled: data.passkeysEnabled === true,
        botName: typeof data.botName === 'string' ? data.botName : '',
        botOnline: data.botOnline
      };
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
      const response = await SwiftBotAPI.request('/auth/passkeys/' + path, {
        method: body === undefined ? 'GET' : 'POST',
        signal: path.startsWith('login/') ? AbortSignal.timeout(signInTimeoutMs) : undefined,
        headers: { 'Content-Type': 'application/json', 'X-Admin-CSRF': csrfToken || '' },
        body: body === undefined ? undefined : JSON.stringify(body)
      });
      const { payload } = await SwiftBotAPI.parseResponseBody(response);
      if (!response.ok) {
        if (path.startsWith('login/')) throw new Error('Passkey sign-in failed.');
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
      if (!register) setAuthFeedback('Choose your passkey…');
      const credential = await navigator.credentials[register ? 'create' : 'get']({
        publicKey: options.publicKey,
        signal: register ? undefined : AbortSignal.timeout(60000)
      });
      if (!credential) throw new Error('No passkey was selected.');
      if (!register) setAuthFeedback('Signing in…');
      const finish = passkeyRequest(kind + '/finish', { ceremony: options.ceremony, credential: serializePasskey(credential) });
      return register ? finish : verifySignIn(finish);
    }

    async function verifySignIn(submission) {
      // A dropped response can still have set the session cookie. Check it before
      // offering another attempt, just as we do for an acknowledged submission.
      try {
        await submission;
      } catch (error) {
        if (!(error instanceof TypeError) && error.name !== 'TimeoutError' && error.name !== 'AbortError') throw error;
      }
      await bootstrap({ verify: true });
    }

    document.getElementById('passkeyAuthButton')?.addEventListener('click', async (event) => {
      const button = event.currentTarget;
      const discord = document.getElementById('discordAuthButton');
      const password = document.getElementById('authShowPassword');
      discord.inert = true;
      password.disabled = true;
      button.disabled = true;
      setAuthFeedback('Preparing passkey sign-in…');
      try {
        await runPasskeyCeremony(false);
      } catch (error) {
        const recovery = !discord.classList.contains('hidden') ? 'Try again or continue with Discord.'
          : !password.classList.contains('hidden') ? 'Try again or use local admin sign-in.' : 'Try again in a moment.';
        const message = error.name === 'NotAllowedError' ? 'Passkey sign-in was cancelled. Try again when you’re ready.'
          : `Passkey sign-in is unavailable right now. ${recovery}`;
        setAuthFeedback(message, 'error');
      } finally {
        button.disabled = false;
        password.disabled = false;
        discord.inert = false;
        if (!currentUser && document.activeElement === document.body) button.focus({ preventScroll: true });
      }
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

    function clearPasswordWait() {
      if (!passwordWait) return;
      SwiftBotLifecycle.cancelViewTimer(null, passwordWait.timer);
      passwordWait = null;
      if (!document.getElementById('localAuthUsername').readOnly) document.getElementById('localAuthSubmit').disabled = false;
    }

    function updatePasswordWait() {
      if (!passwordWait) return;
      const username = document.getElementById('localAuthUsername');
      const blocked = username.value.trim().toLowerCase() === passwordWait.username;
      document.getElementById('localAuthSubmit').disabled = blocked;
      if (blocked) setAuthFeedback(passwordWait.message, 'error');
    }

    function startPasswordWait(username, seconds) {
      clearPasswordWait();
      const when = new Date(Date.now() + seconds * 1000).toLocaleTimeString();
      const alternative = document.getElementById('authBack').classList.contains('hidden') ? ' to try again' : ' or use another sign-in method';
      passwordWait = {
        username: username.toLowerCase(),
        message: `Too many attempts. Wait until ${when}${alternative}.`,
        timer: SwiftBotLifecycle.setViewTimeout(null, () => {
          const feedback = document.getElementById('authFeedback');
          if (feedback.textContent === passwordWait.message) setAuthFeedback('You can try signing in again.');
          clearPasswordWait();
        }, seconds * 1000)
      };
    }

    async function loginLocal(event) {
      event.preventDefault();
      const submit = document.getElementById('localAuthSubmit');
      if (submit.disabled) return;
      const username = document.getElementById('localAuthUsername');
      const password = document.getElementById('localAuthPassword');
      if (!username.value.trim()) return setAuthFeedback('Enter the username for your local account.', 'error', username);
      if (!password.value.trim()) return setAuthFeedback('Enter your password.', 'error', password);

      const back = document.getElementById('authBack');
      back.disabled = submit.disabled = true;
      username.readOnly = password.readOnly = true;
      setAuthFeedback('Signing in…');
      try {
        await verifySignIn(SwiftBotAPI.postJSON('/auth/local/login', {
          username: username.value.trim(), password: password.value
        }, { signal: AbortSignal.timeout(signInTimeoutMs) }));
      } catch (error) {
        let message = 'Couldn’t sign in. Try again later.';
        if (error.status === 401) {
          message = 'That username and password don’t match.';
          if (document.activeElement === document.body) password.focus({ preventScroll: true });
        } else if (error.status === 403 && error.code === 'local_auth_disabled') {
          message = 'Password sign-in is turned off.';
        } else if (error.status === 403 && error.code === 'local_auth_local_only') {
          message = 'Connect to the same network as the SwiftBot Mac to use a password.';
        } else if (error.status === 429) {
          const seconds = error.payload?.retryAfterSeconds;
          if (Number.isInteger(seconds) && seconds > 0 && seconds <= 86400) {
            startPasswordWait(username.value.trim(), seconds);
            return;
          }
          message = 'Too many attempts. Wait before trying again.';
          if (!back.classList.contains('hidden')) message += ' You can also use another sign-in method.';
        }
        setAuthFeedback(message, 'error');
      } finally {
        username.readOnly = password.readOnly = false;
        back.disabled = submit.disabled = false;
        updatePasswordWait();
      }
    }

    document.getElementById('localAuthForm').addEventListener('submit', loginLocal);
    document.getElementById('localAuthForm').addEventListener('input', event => {
      const invalid = event.currentTarget.querySelector('[aria-invalid]');
      if (!invalid || (event.target === invalid && invalid.value.trim())) setAuthFeedback();
      updatePasswordWait();
    });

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
      const count = 132;
      // Distribute even the first few symbols across the screen on phones.
      const offset = Math.random();
      for (let i = 0; i < count; i++) {
        const wrap = document.createElement('span');
        const duration = 30 + Math.random() * 40;
        const delay = Math.random() * duration;
        const size = 14 + Math.floor(Math.random() * 22);
        const color = palette
          ? palette[Math.floor(Math.random() * palette.length)]
          : 'currentColor';

        wrap.style.left = `${((offset + i * 0.61803398875) % 1) * 100}%`;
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
