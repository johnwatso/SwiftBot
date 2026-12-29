// Command Palette (⌘K / Ctrl+K) component with keyword aliases and dialog semantics.

    // ---- ⌘K palette ----
    let homePaletteIndex = 0;
    let homePaletteMatches = [];

    const HOME_PALETTE_ALIASES = {
      overview: 'home dashboard status health',
      activity: 'logs audit feed events errors',
      analytics: 'stats charts metrics graphs usage',
      commands: 'slash prefix music watcher',
      automations: 'rules workflows triggers actions',
      moderation: 'mod kick ban timeout filter safety',
      welcome: 'greeting onboarding join leave invite',
      events: 'scheduled announcements calendar',
      announcer: 'voice tts read aloud speech',
      expressions: 'emoji emojis soundboard sounds audio slots unused',
      botprofile: 'personality tone dynamic apple intelligence discord status playful lines bot presence rotation ideas voice chat welcome',
      gametracker: 'finals rank leaderboard players',
      patchy: 'updates drivers nvidia amd github steam apple',
      sweep: 'cleanup purge delete messages',
      wikibridge: 'wiki lookup search knowledge',
      integrations: 'highlighter coaching swiftminer emoji.gg myinstants soundboard companion apps',
      recordings: 'clips video media streams',
      rewind: 'replay year in review wrapped',
      swiftmesh: 'cluster failover standby primary ruru high availability',
      settings: 'config ai apple intelligence permissions updates access',
      userprefs: 'theme dark light aurora wallpaper passkeys'
    };

    function homePaletteEntries() {
      const base = homeNavEntries()
        .map(e => ({ ...e, hint: homeStatusFor(e.view).text, aliases: HOME_PALETTE_ALIASES[e.view] || '' }));
      const extraHub = [
        { view: 'moderation', label: 'Moderation', icon: 'shield', hint: 'Automations · Keep servers tidy', aliases: HOME_PALETTE_ALIASES.moderation },
        { view: 'welcome', label: 'Welcome Flow', icon: 'hand', hint: 'Automations · Member greetings', aliases: HOME_PALETTE_ALIASES.welcome },
        { view: 'events', label: 'Events', icon: 'calendar-days', hint: 'Automations · Discord event announcements', aliases: HOME_PALETTE_ALIASES.events },
        { view: 'expressions', label: 'Expressions', icon: 'smile', hint: 'Emojis & Soundboard usage and management', aliases: HOME_PALETTE_ALIASES.expressions },
        { view: 'userprefs', label: 'Preferences', icon: 'sliders-horizontal', hint: 'Theme, wallpaper and passkeys', aliases: HOME_PALETTE_ALIASES.userprefs }
      ];
      const seen = new Set(base.map(e => e.view));
      return base.concat(extraHub.filter(e => !seen.has(e.view)));
    }

    function renderHomePalette(preferredView) {
      const query = document.getElementById('homePaletteInput').value.trim().toLowerCase();
      const list = document.getElementById('homePaletteList');
      homePaletteMatches = homePaletteEntries()
        .map(e => {
          const label = e.label.toLowerCase();
          const rank = !query ? 1
            : label.startsWith(query) ? 0
            : label.includes(query) ? 1
            : (e.aliases || '').includes(query) ? 2
            : (e.hint || '').toLowerCase().includes(query) ? 3 : -1;
          return { ...e, rank };
        })
        .filter(e => e.rank >= 0)
        .sort((a, b) => a.rank - b.rank);
      const preferred = preferredView ? homePaletteMatches.findIndex(entry => entry.view === preferredView) : -1;
      homePaletteIndex = preferred >= 0 ? preferred : Math.min(homePaletteIndex, Math.max(0, homePaletteMatches.length - 1));
      list.innerHTML = homePaletteMatches.length
        ? homePaletteMatches.map((e, i) => `
          <li class="home-palette-item" role="option" id="homePaletteOption${i}" data-palette-index="${i}" aria-selected="${i === homePaletteIndex}">
            <span class="home-feature-icon" style="${homeGradientStyle(e.view)}"><i class="lucide" data-lucide="${escapeHTML(e.icon || 'compass')}"></i></span>
            <span class="home-palette-label">${escapeHTML(e.label)}</span>
            <span class="home-palette-hint">${escapeHTML(e.hint || '')}</span>
          </li>`).join('')
        : '<li class="home-palette-empty">No matching section</li>';
      document.getElementById('homePaletteInput').setAttribute('aria-activedescendant', homePaletteMatches.length ? `homePaletteOption${homePaletteIndex}` : '');
      refreshIcons();
      list.querySelector('[aria-selected="true"]')?.scrollIntoView({ block: 'nearest' });
    }

    let paletteOpener;
    function openHomePalette() {
      if (document.querySelector('.modal-overlay.active, #detailInspector[aria-modal], #sidebar.open, :popover-open')) return;
      paletteOpener = document.activeElement;
      if (!document.getElementById('appShell')?.classList.contains('active')) return;
      const palette = document.getElementById('homePalette');
      const input = document.getElementById('homePaletteInput');
      palette.classList.remove('hidden');
      palette.setAttribute('role', 'dialog');
      palette.setAttribute('aria-modal', 'true');
      palette.setAttribute('aria-hidden', 'false');
      input.value = '';
      homePaletteIndex = 0;
      renderHomePalette();
      input.focus();
      if (!mediaLibraryData && homePaletteMatches.some(entry => entry.view === 'recordings')) {
        ensureMediaLibrary().then(() => {
          if (!palette.classList.contains('hidden')) renderHomePalette(homePaletteMatches[homePaletteIndex]?.view);
        }, () => {}); // The static hint remains usable. Recordings owns error recovery.
      }
    }

    function closeHomePalette() {
      const palette = document.getElementById('homePalette');
      palette.classList.add('hidden');
      palette.removeAttribute('role');
      palette.removeAttribute('aria-modal');
      palette.setAttribute('aria-hidden', 'true');
      paletteOpener?.focus({ preventScroll: true });
      paletteOpener = null;
    }

    function chooseHomePalette(index) {
      const entry = homePaletteMatches[index];
      if (!entry) return;
      closeHomePalette();
      selectView(entry.view);
      focusPageTitle();
    }

    document.getElementById('homeSearch')?.addEventListener('click', openHomePalette);
    document.getElementById('homePaletteInput').addEventListener('input', () => {
      homePaletteIndex = 0;
      renderHomePalette();
    });
    document.getElementById('homePalette').addEventListener('keydown', (event) => {
      if (event.key === 'Tab') return trapFocus(event, event.currentTarget);
      if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
        event.preventDefault();
        const count = homePaletteMatches.length;
        if (!count) return;
        homePaletteIndex = (homePaletteIndex + (event.key === 'ArrowDown' ? 1 : count - 1)) % count;
        renderHomePalette();
      } else if (event.key === 'Enter') {
        event.preventDefault();
        chooseHomePalette(homePaletteIndex);
      } else if (event.key === 'Escape') {
        closeHomePalette();
      }
    });
    document.getElementById('homePaletteList').addEventListener('click', (event) => {
      const item = event.target.closest('[data-palette-index]');
      if (item) chooseHomePalette(Number(item.dataset.paletteIndex));
    });
    document.getElementById('homePalette').addEventListener('mousedown', (event) => {
      if (event.target.id === 'homePalette') closeHomePalette();
    });
    document.addEventListener('keydown', (event) => {
      if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === 'k') {
        event.preventDefault();
        const palette = document.getElementById('homePalette');
        if (palette.classList.contains('hidden')) openHomePalette();
        else closeHomePalette();
      }
    });
