// Discord channel and role pickers: every <select data-channel-picker> or <select data-role-picker>
// becomes a type-ahead combobox (chips for a multiple select). The select stays the source of truth.
// Uses escapeHTML and refreshIcons from index.html at call time.

    // The most matches rendered at once; Show more adds this many again.
    const AC_CHANNEL_RESULT_LIMIT = 50;

    // Type-ahead for channel and role selects. The
    // select stays in the DOM (hidden) as the source of truth, so the code that
    // reads .value / .selectedOptions or listens for "change" is unchanged;
    // this only replaces how a channel is found. A guild can have hundreds of
    // channels, so it renders AC_CHANNEL_RESULT_LIMIT matches at a time, with
    // Show more for the rest. A <select multiple> gets chips; its data-empty
    // attribute words the empty chip row.
    function enhanceDiscordSelect(select) {
      if (select.dataset.pickerReady) return;
      select.dataset.pickerReady = 'true';
      const entity = select.hasAttribute('data-role-picker') ? 'role' : 'channel';
      const entities = `${entity}s`;
      const multiple = select.multiple;
      const listID = `chPicker${Math.random().toString(36).slice(2, 9)}`;
      const wrap = document.createElement('div');
      wrap.className = 'ch-picker' + (select.classList.contains('rw-picker') ? ' rw-picker' : '');
      wrap.innerHTML = `
        ${multiple ? '<div class="ac-chips"></div>' : ''}
        <div class="ac-combo">
          ${multiple ? '<i class="lucide" data-lucide="search"></i>' : ''}
          <input class="${multiple ? 'ac-combo-input' : 'field-select ch-picker-input'}" type="text" autocomplete="off" spellcheck="false"
                 role="combobox" aria-expanded="false" aria-controls="${listID}"
                 aria-label="${escapeHTML(select.getAttribute('aria-label') || (entity === 'role' ? 'Role' : 'Channel'))}"
                 aria-autocomplete="list" placeholder="Search ${entities}${multiple ? ' to add' : ''}…">
        </div>
        <div class="ac-combo-list" hidden>
          <div id="${listID}" role="listbox"></div>
          <div class="ac-combo-more" hidden>
            <span></span>
            <button type="button" class="tertiary-action" tabindex="-1" data-ac-load-more></button>
          </div>
        </div>
      `;
      select.style.display = 'none';
      select.after(wrap);

      const chipsNode = wrap.querySelector('.ac-chips');
      const input = wrap.querySelector('input');
      const popup = wrap.querySelector('.ac-combo-list');
      const listNode = popup.querySelector('[role="listbox"]');
      const moreNode = popup.querySelector('.ac-combo-more');
      const options = () => Array.from(select.options);
      const groupOf = (option) => option.parentElement?.tagName === 'OPTGROUP' ? option.parentElement.label : '';
      const labelOf = (option) => option.textContent.trim();
      const searchText = (option) => `${labelOf(option)} ${groupOf(option)}`.replace(/[#@]/g, '').toLowerCase();
      let activeIndex = -1;
      let matches = [];
      let shown = [];
      let visibleLimit = AC_CHANNEL_RESULT_LIMIT;
      let lastQuery = '';

      function syncInput() {
        input.disabled = select.disabled;
        if (!multiple) input.value = select.selectedOptions[0] ? labelOf(select.selectedOptions[0]) : '';
      }

      function renderChips() {
        if (!chipsNode) return;
        const chosen = options().filter(o => o.selected);
        chipsNode.innerHTML = chosen.length
          ? chosen.map(o => `
            <span class="ac-chip">
              ${escapeHTML(labelOf(o))}
              <button type="button" class="ac-chip-remove" data-index="${o.index}" aria-label="Remove ${escapeHTML(labelOf(o))}" ${select.disabled ? 'disabled' : ''}>
                <i class="lucide" data-lucide="x"></i>
              </button>
            </span>`).join('')
          : `<span class="ac-chips-empty">${escapeHTML(select.dataset.empty || `No ${entities} chosen yet.`)}</span>`;
        chipsNode.querySelectorAll('.ac-chip-remove').forEach(btn => {
          btn.addEventListener('click', () => setSelected(select.options[Number(btn.dataset.index)], false));
        });
        refreshIcons();
      }

      function renderOptions() {
        const query = input.value.trim().replace(/^[#@]/, '').toLowerCase();
        if (query !== lastQuery) {
          visibleLimit = AC_CHANNEL_RESULT_LIMIT;
          lastQuery = query;
        }
        // A single picker shows every channel until the text differs from the
        // current choice, so focusing it doesn't filter down to one row.
        const filtering = query && !(!multiple && select.selectedOptions[0] && input.value === labelOf(select.selectedOptions[0]));
        const found = o => !filtering || searchText(o).includes(query);
        matches = options()
          .filter(o => !o.disabled && !(multiple && o.selected))
          .filter(found);
        shown = matches.slice(0, visibleLimit);
        const remaining = matches.length - shown.length;
        moreNode.hidden = remaining <= 0;
        if (remaining > 0) {
          moreNode.querySelector('span').textContent = `${remaining} more`;
          moreNode.querySelector('button').textContent = `Show ${Math.min(AC_CHANNEL_RESULT_LIMIT, remaining)} more`;
        }

        if (matches.length === 0) {
          const alreadySelected = multiple && filtering && options().some(o => o.selected && found(o));
          listNode.innerHTML = `<div class="ac-combo-empty">${alreadySelected ? 'Already selected' : (filtering ? `No ${entities} match` : `All ${entities} added`)}</div>`;
          activeIndex = -1;
          return;
        }

        if (activeIndex >= shown.length) activeIndex = shown.length - 1;
        let lastGroup = '';
        listNode.innerHTML = shown.map((o, i) => {
          const group = groupOf(o);
          const head = group && group !== lastGroup ? `<div class="ac-combo-group">${escapeHTML(group)}</div>` : '';
          lastGroup = group;
          const current = !multiple && o.selected;
          return `${head}<div class="ac-combo-option${i === activeIndex ? ' is-active' : ''}${current ? ' is-current' : ''}" role="option"
               aria-selected="${current || i === activeIndex}" data-index="${i}">${escapeHTML(labelOf(o))}</div>`;
        }).join('');

        listNode.querySelectorAll('.ac-combo-option').forEach(node => {
          // mousedown fires before the input's blur, so the click isn't lost.
          node.addEventListener('mousedown', (event) => {
            event.preventDefault();
            pick(shown[Number(node.dataset.index)]);
          });
          node.addEventListener('mouseenter', () => {
            activeIndex = Number(node.dataset.index);
            listNode.querySelectorAll('.ac-combo-option').forEach(n => n.classList.remove('is-active'));
            node.classList.add('is-active');
          });
        });
      }

      function showMore() {
        visibleLimit += AC_CHANNEL_RESULT_LIMIT;
        renderOptions();
      }

      function setSelected(option, on) {
        if (!option || select.disabled) return;
        if (multiple) option.selected = on;
        else select.value = option.value;
        select.dispatchEvent(new Event('change', { bubbles: true }));
        renderChips();
      }

      function pick(option) {
        if (!option) return;
        const changed = multiple || select.value !== option.value;
        if (changed) setSelected(option, true);
        activeIndex = -1;
        if (multiple) {
          input.value = '';
          renderOptions();
          input.focus();
        } else {
          syncInput();
          closeList();
          input.blur();
        }
      }

      function openList() {
        if (select.disabled) return;
        popup.hidden = false;
        input.setAttribute('aria-expanded', 'true');
        renderOptions();
      }

      function closeList() {
        popup.hidden = true;
        input.setAttribute('aria-expanded', 'false');
        activeIndex = -1;
      }

      // The button never takes focus (mousedown is cancelled), so the input's blur doesn't close the list.
      moreNode.querySelector('button').addEventListener('mousedown', (event) => { event.preventDefault(); showMore(); });
      input.addEventListener('focus', () => { if (!multiple) input.select(); openList(); });
      input.addEventListener('input', () => { activeIndex = -1; openList(); });
      input.addEventListener('blur', () => SwiftBotLifecycle.setViewTimeout(SwiftBotLifecycle.getActiveView(), () => {
        if (document.activeElement !== input) { closeList(); syncInput(); }
      }, 120));
      select.addEventListener('change', () => { if (document.activeElement !== input) syncInput(); });

      input.addEventListener('keydown', (event) => {
        if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
          event.preventDefault();
          if (popup.hidden) { openList(); return; }
          if (shown.length === 0) return;
          if (event.key === 'ArrowDown' && activeIndex === shown.length - 1 && matches.length > shown.length) {
            // Arrowing past the last result reveals the next batch.
            activeIndex += 1;
            showMore();
          } else {
            activeIndex = event.key === 'ArrowDown'
              ? (activeIndex + 1) % shown.length
              : (activeIndex <= 0 ? shown.length - 1 : activeIndex - 1);
            renderOptions();
          }
          listNode.querySelector('.ac-combo-option.is-active')?.scrollIntoView({ block: 'nearest' });
        } else if (event.key === 'Enter') {
          event.preventDefault();
          if (popup.hidden || shown.length === 0) return;
          pick(shown[activeIndex >= 0 ? activeIndex : 0]);
        } else if (event.key === 'Escape') {
          if (!popup.hidden) { event.stopPropagation(); closeList(); syncInput(); }
        } else if (multiple && event.key === 'Backspace' && input.value === '') {
          const last = options().filter(o => o.selected).pop();
          if (last) { setSelected(last, false); renderOptions(); }
        }
      });

      syncInput();
      renderChips();
    }

    // Views and dialogs render with innerHTML, so pick up these selects
    // wherever they appear instead of wiring each one by hand.
    new MutationObserver(() => {
      document.querySelectorAll('select[data-channel-picker]:not([data-picker-ready]), select[data-role-picker]:not([data-picker-ready])').forEach(enhanceDiscordSelect);
    }).observe(document.body, { childList: true, subtree: true });
