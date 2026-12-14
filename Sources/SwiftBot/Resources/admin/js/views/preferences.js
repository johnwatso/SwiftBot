// User Preferences view module: theme, wallpaper, accent, density, motion, start page, and passkeys entry.

    // Set for the one render after a wallpaper is picked, so its sun and
    // moon pop in then and not every time the page redraws.
    let prefsRevealWallpaper = false;

    function renderUserPrefsView() {
      if (!currentUser) return;
      const top = document.getElementById('userPrefsTop');
      const panels = document.getElementById('userPrefsPanels');
      if (!top || !panels) return;
      const display = currentUser.globalName || currentUser.username || 'Discord User';
      const handle = currentUser.discriminator && currentUser.discriminator !== '0'
        ? `${currentUser.username || 'user'}#${currentUser.discriminator}`
        : `@${currentUser.username || 'user'}`;
      const avatar = document.getElementById('sidebarAvatar')?.getAttribute('src') || '';
      const viaPassword = currentUser.signInMethod === 'password' || String(currentUser.id || '').startsWith('local:');
      const expires = currentUser.sessionExpiresAt ? new Date(currentUser.sessionExpiresAt) : null;
      const theme = resolvedTheme();
      top.innerHTML = '';

      const group = (title, rows, note = '') => `
        <section class="ub-group">
          <div class="ub-group-head"><h2>${title}</h2></div>
          <div class="ub-group-card glass">${rows}</div>
          ${note ? `<p class="ub-help prefs-note">${note}</p>` : ''}
        </section>`;
      const segmented = (id, value, options) => `
        <div class="segmented prefs-seg" id="${id}" role="radiogroup" aria-label="${id === 'prefsMotion' ? 'Reduce motion' : 'Density'}" >
          ${options.map(([v, label]) => `<button type="button" role="radio" data-value="${v}" class="${v === value ? 'active' : ''}" aria-checked="${v === value}">${label}</button>`).join('')}
        </div>`;
      const pages = [...document.querySelectorAll('#sidebar .nav-link[data-view]')]
        .map(link => [link.dataset.view, link.querySelector('.nav-text')?.textContent.trim() || link.dataset.view]);

      const themeTile = (value, label) => `
        <button class="prefs-theme${userPrefs.theme === value ? ' is-selected' : ''}" type="button" data-theme-choice="${value}" aria-pressed="${userPrefs.theme === value}">
          <span class="prefs-theme-preview is-${value}" aria-hidden="true">
            <span class="ptp-side"></span><span class="ptp-main"><span></span><span></span><span></span></span>
          </span>
          <span class="prefs-theme-label">${label}</span>
        </button>`;
      // Each swatch shows both versions, split diagonally.
      const wallpaperTile = (id) => {
        const layer = (variant) => {
          const css = wallpaperCSS(id, variant);
          return `<span class="pw-layer is-${variant}" style="background:${css.image};background-color:${css.base};"></span>`;
        };
        const selected = userPrefs.wallpaper === id;
        const other = theme === 'dark' ? 'light' : 'dark';
        return `
          <button class="prefs-wallpaper${selected ? ' is-selected' : ''}${selected && prefsRevealWallpaper ? ' is-revealing' : ''}" type="button" data-wallpaper="${id}" aria-pressed="${selected}" title="${PREF_WALLPAPERS[id].name}">
            <span class="prefs-wallpaper-swatch">
              ${layer(theme)}${layer(other)}
              <span class="pw-mark is-light" aria-hidden="true"><i class="lucide" data-lucide="sun"></i></span>
              <span class="pw-mark is-dark" aria-hidden="true"><i class="lucide" data-lucide="moon"></i></span>
            </span>
            <span class="prefs-wallpaper-name">${PREF_WALLPAPERS[id].name}</span>
          </button>`;
      };

      panels.innerHTML = `
        <div class="ub-settings">
          <section class="prefs-profile glass">
            <img class="prefs-profile-avatar" src="${escapeHTML(avatar)}" alt="">
            <div class="prefs-profile-text">
              <div class="prefs-profile-name">${escapeHTML(display)}</div>
              <div class="prefs-profile-handle">${escapeHTML(handle)}</div>
              <div class="prefs-profile-chips">
                <span class="prefs-chip"><i class="lucide" data-lucide="${viaPassword ? 'key-round' : 'shield-check'}"></i>${viaPassword ? 'Signed in with password' : currentUser.signInMethod === 'passkey' ? 'Signed in with passkey' : 'Signed in with Discord'}</span>
                ${expires && !isNaN(expires) ? `<span class="prefs-chip"><i class="lucide" data-lucide="clock"></i>Session ends ${escapeHTML(expires.toLocaleDateString(undefined, { weekday: 'short', day: 'numeric', month: 'short' }))}</span>` : ''}
              </div>
            </div>
            <button id="prefsLogout" class="secondary-action" type="button"><i class="lucide" data-lucide="log-out"></i> Log out</button>
          </section>

          ${!viaPassword ? group('Passkeys', `<div class="ub-row"><span class="prefs-passkey-icon" aria-hidden="true"><i class="lucide" data-lucide="fingerprint"></i></span><div class="ub-row-text"><div class="ub-row-title">Sign in with a passkey</div><div class="ub-row-desc">Manage the passkeys saved for this SwiftBot Mac.</div></div><button id="prefsManagePasskeys" class="secondary-action" type="button">Manage passkeys</button></div>`) : ''}

          ${group('Appearance', `
            <div class="ub-row prefs-block">
              <div class="ub-row-text"><div class="ub-row-title">Theme</div></div>
              <div class="prefs-themes">${themeTile('auto', 'System')}${themeTile('light', 'Light')}${themeTile('dark', 'Dark')}</div>
            </div>
            <div class="ub-row prefs-block">
              <div class="ub-row-text"><div class="ub-row-title">Wallpaper</div></div>
              <div class="prefs-wallpapers">${Object.keys(PREF_WALLPAPERS).map(wallpaperTile).join('')}</div>
            </div>
            <div class="ub-row">
              <div class="ub-row-text"><div class="ub-row-title">Accent colour</div><div class="ub-row-desc">Buttons and the selected page in the sidebar.</div></div>
              <div class="prefs-accents" role="group" aria-label="Accent colour">
                ${Object.entries(PREF_ACCENTS).map(([id, a]) => `<button class="prefs-accent${userPrefs.accent === id ? ' is-selected' : ''}" type="button" data-accent="${id}" style="--swatch:${a.color};" title="${a.name}" aria-label="${a.name}" aria-pressed="${userPrefs.accent === id}"></button>`).join('')}
              </div>
            </div>
            <div class="ub-row">
              <div class="ub-row-text"><div class="ub-row-title">Density</div><div class="ub-row-desc">Compact fits more on screen.</div></div>
              ${segmented('prefsDensity', userPrefs.compactMode ? 'compact' : 'comfortable', [['comfortable', 'Comfortable'], ['compact', 'Compact']])}
            </div>
          `)}

          ${group('Motion', `
            <div class="ub-row">
              <div class="ub-row-text"><div class="ub-row-title">Reduce motion</div><div class="ub-row-desc">Stops animations like the SwiftMesh packets and fading panels.</div></div>
              ${segmented('prefsMotion', userPrefs.motion, [['system', 'System'], ['reduce', 'On'], ['full', 'Off']])}
            </div>
          `)}

          ${group('Start page', `
            <div class="ub-row">
              <div class="ub-row-text"><div class="ub-row-title">When you sign in, open</div></div>
              <select id="prefsStartPage" aria-label="Start page" class="field-select prefs-control">
                <option value="last" ${userPrefs.startPage === 'last' ? 'selected' : ''}>Where I left off</option>
                ${pages.map(([view, label]) => `<option value="${escapeHTML(view)}" ${userPrefs.startPage === view ? 'selected' : ''}>${escapeHTML(label)}</option>`).join('')}
              </select>
            </div>
          `, 'Preferences are saved in this browser for your account, so other admins keep their own. <button id="prefsReset" class="ub-inline-link" type="button">Reset to defaults</button>')}
        </div>
      `;

      panels.querySelector('#prefsManagePasskeys')?.addEventListener('click', openPasskeyPreferences);

      panels.querySelectorAll('.prefs-seg, .prefs-accents').forEach(bindChoiceKeys);
      const update = (change) => {
        const active = document.activeElement;
        const group = active?.closest('.prefs-seg, .prefs-accents');
        Object.assign(userPrefs, change);
        saveUserPrefs();
        applyUserPrefs();
        renderUserPrefsView();
        if (group) panels.querySelector(group.id ? '#' + group.id + ' [aria-checked=true]' : '.prefs-accents [aria-pressed=true]')?.focus({ preventScroll: true });
      };
      panels.querySelectorAll('[data-theme-choice]').forEach(b => b.addEventListener('click', () => update({ theme: b.dataset.themeChoice })));
      prefsRevealWallpaper = false;
      panels.querySelectorAll('[data-wallpaper]').forEach(b => b.addEventListener('click', () => {
        prefsRevealWallpaper = b.dataset.wallpaper !== userPrefs.wallpaper;
        update({ wallpaper: b.dataset.wallpaper });
      }));
      panels.querySelectorAll('[data-accent]').forEach(b => b.addEventListener('click', () => update({ accent: b.dataset.accent })));
      panels.querySelectorAll('#prefsDensity button').forEach(b => b.addEventListener('click', () => update({ compactMode: b.dataset.value === 'compact' })));
      panels.querySelectorAll('#prefsMotion button').forEach(b => b.addEventListener('click', () => update({ motion: b.dataset.value })));
      panels.querySelector('#prefsStartPage')?.addEventListener('change', e => update({ startPage: e.target.value }));
      panels.querySelector('#prefsReset')?.addEventListener('click', () => update(defaultUserPrefs()));
      panels.querySelector('#prefsLogout')?.addEventListener('click', logout);
      refreshIcons();
    }

