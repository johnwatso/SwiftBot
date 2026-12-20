// User Preferences view module: appearance, sidebar, start page, and passkeys entry.

    function bindSidebarNavigation() {
      const shell = document.getElementById('appShell');
      const drawer = document.getElementById('sidebar');
      const edge = document.getElementById('sidebarEdge');
      const reveal = document.getElementById('sidebarReveal');
      const menu = document.getElementById('mobileMenu');
      const content = shell.querySelector('.content');
      const narrow = matchMedia('(max-width: 880px)');
      let pending;

      function cancelDelay() {
        if (pending) SwiftBotLifecycle.cancelViewTimer(pending.view, pending.timer);
        pending = null;
      }

      // Hover leaves the page interactive. Explicit activation uses the same
      // focus containment and backdrop as the mobile menu.
      function show(mode, restore = false) {
        cancelDelay();
        const open = mode !== 'closed';
        const modal = mode === 'menu';
        const trigger = narrow.matches ? menu : reveal;
        drawer.inert = shell.classList.contains('has-drawer') && !open;
        drawer.classList.toggle('open', open);
        drawer.classList.toggle('peek', mode === 'peek');
        content.inert = modal;
        menu.setAttribute('aria-expanded', String(open && narrow.matches));
        reveal.setAttribute('aria-expanded', String(open && !narrow.matches));
        if (modal) (drawer.querySelector('.nav-link.active:not(.hidden)') || document.getElementById('sidebarClose')).focus();
        else if (restore) trigger.focus();
      }

      function sync() {
        const auto = !narrow.matches && userPrefs.autoHideSidebar;
        shell.classList.toggle('has-drawer', narrow.matches || auto);
        shell.classList.toggle('auto-hide-sidebar', auto);
        edge.hidden = reveal.hidden = !auto;
        if (auto) {
          const view = content.querySelector('.view:not(.hidden)');
          const header = view.querySelector('.home-hero') || view.querySelector('.section-sticky');
          if (reveal.parentElement !== header) header.prepend(reveal);
        }
        show('closed');
      }

      function delay(mode, ms) {
        cancelDelay();
        const view = SwiftBotLifecycle.getActiveView();
        if (!view) return;
        pending = { view, timer: SwiftBotLifecycle.setViewTimeout(view, () => {
          pending = null;
          if (mode === 'peek' && document.querySelector('.modal-overlay.active, #homePalette:not(.hidden), #detailInspector[aria-modal], :popover-open')) return;
          show(mode);
        }, ms) };
      }

      edge.addEventListener('pointerenter', event => {
        if (event.pointerType !== 'mouse' || event.buttons) return;
        if (drawer.classList.contains('open')) cancelDelay();
        else delay('peek', 150);
      });
      drawer.addEventListener('pointerenter', cancelDelay);
      function leave() {
        cancelDelay();
        if (drawer.classList.contains('peek')) delay('closed', 240);
      }
      edge.addEventListener('pointerleave', leave);
      drawer.addEventListener('pointerleave', leave);
      content.addEventListener('pointerdown', () => {
        if (drawer.classList.contains('peek')) show('closed');
      });
      for (const button of [menu, reveal]) button.addEventListener('click', () => show('menu'));
      for (const id of ['sidebarClose', 'sidebarBackdrop']) {
        document.getElementById(id).addEventListener('click', () => show('closed', true));
      }
      document.addEventListener('keydown', event => {
        if (!drawer.classList.contains('open') || document.querySelector('.modal-overlay.active')) return;
        if (drawer.classList.contains('peek')) show('closed');
        else if (event.key === 'Tab') trapFocus(event, drawer, true);
        else if (event.key === 'Escape') show('closed', true);
      });
      narrow.addEventListener('change', sync);
      sync();
      return { sync };
    }

    // Set for the one render after a wallpaper is picked, so its sun and
    // moon pop in then and not every time the page redraws.
    let prefsRevealWallpaper = false;

    function bindDensityChoices(group, density, onChange) {
      const choices = [['spacious', 'Spacious', 3], ['comfortable', 'Comfortable', 4], ['compact', 'Compact', 5]];
      group.innerHTML = choices.map(([value, label, rows]) => {
        const list = `<span class="prefs-density-list">${'<span></span>'.repeat(rows)}</span>`;
        return `<button class="prefs-theme${density === value ? ' is-selected' : ''}" type="button" role="radio" data-value="${value}" aria-checked="${density === value}">`
          + `<span class="prefs-theme-preview" aria-hidden="true">${list}</span>`
          + `<span class="prefs-theme-label">${label}</span></button>`;
      }).join('');
      bindRadioChoices(group, button => onChange(button.dataset.value));
    }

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
              <div class="ub-row-text"><div class="ub-row-title">Density</div><div class="ub-row-desc" id="prefsDensityDesc">Adjust spacing in the sidebar, lists and cards.</div></div>
              <div class="prefs-themes" id="prefsDensity" role="radiogroup" aria-label="Density" aria-describedby="prefsDensityDesc"></div>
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
          `)}

          ${group('Navigation', `
            ${switchRow('prefsAutoHideSidebar', 'Auto-hide sidebar', 'On desktop, move the pointer to the left edge or use the sidebar button to show navigation.', userPrefs.autoHideSidebar)}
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

      bindChoiceKeys(panels.querySelector('.prefs-accents'));
      const update = (change, { render = true } = {}) => {
        const restoreAccent = document.activeElement?.closest('.prefs-accents');
        Object.assign(userPrefs, change);
        saveUserPrefs();
        applyUserPrefs();
        if (!render) return;
        renderUserPrefsView();
        if (restoreAccent) panels.querySelector('.prefs-accents [aria-pressed=true]')?.focus({ preventScroll: true });
      };
      panels.querySelectorAll('[data-theme-choice]').forEach(b => b.addEventListener('click', () => update({ theme: b.dataset.themeChoice })));
      prefsRevealWallpaper = false;
      panels.querySelectorAll('[data-wallpaper]').forEach(b => b.addEventListener('click', () => {
        prefsRevealWallpaper = b.dataset.wallpaper !== userPrefs.wallpaper;
        update({ wallpaper: b.dataset.wallpaper });
      }));
      panels.querySelectorAll('[data-accent]').forEach(b => b.addEventListener('click', () => update({ accent: b.dataset.accent })));
      bindDensityChoices(panels.querySelector('#prefsDensity'), userPrefs.density, density => update({ density }, { render: false }));
      panels.querySelector('#prefsAutoHideSidebar').addEventListener('change', event => {
        const input = event.currentTarget;
        const next = { ...userPrefs, autoHideSidebar: input.checked };
        const focused = input === document.activeElement;
        saveSwitch(input, () => {
          if (!saveUserPrefs(next)) throw new Error('Could not save sidebar preference in this browser.');
          userPrefs = next;
        }, () => sidebarNavigation.sync()).then(() => {
          if (focused) input.focus({ preventScroll: true });
        });
      });
      panels.querySelector('#prefsStartPage')?.addEventListener('change', e => update({ startPage: e.target.value }));
      panels.querySelector('#prefsReset')?.addEventListener('click', () => update(defaultUserPrefs()));
      panels.querySelector('#prefsLogout')?.addEventListener('click', logout);
      refreshIcons();
    }

