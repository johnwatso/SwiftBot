// Shared modal & confirmation dialog component with Tab focus trapping,
// Escape dismissal, and focus restoration.

    // Editor labels and bodies are trusted templates. Escape dynamic values at the call site.
    function editorRow(label, html, forID = '') {
      return `<div class="automation-editor-row"><label${forID ? ` for="${forID}"` : ''}>${label}</label><div>${html}</div></div>`;
    }

    function editorSection(icon, title, body) {
      return `<div class="automation-editor-section"><h3><i class="lucide" data-lucide="${icon}"></i> ${title}</h3>${body}</div>`;
    }

    function editorToggle(id, checked, title, description, { disabled = false, indented = false, layoutClass = '' } = {}) {
      const classes = ['ac-toggle', indented && 'ac-toggle-indented', layoutClass].filter(Boolean).join(' ');
      return `<label class="${escapeHTML(classes)}">
        <input id="${id}" type="checkbox" ${checked ? 'checked' : ''} ${disabled ? 'disabled' : ''}>
        <span class="ac-toggle-text"><span class="ac-toggle-title">${title}</span>${description ? `<span class="ac-toggle-desc">${description}</span>` : ''}</span>
      </label>`;
    }

    let modalDismissHandler = null;

    // Where focus returns when the dialog closes.
    let modalReturnFocus = null;

    // options: wide | small (size), extraClass, and optional header extras —
    // subtitle (text), icon (trusted HTML; style --brand on the overlay via
    // iconColor) and status ({ label, tone: success|info|warning|danger }).
    function showModal(title, content, footer, options) {
      modalDismissHandler = null;
      const overlay = document.getElementById('modalOverlay');
      const wasOpen = overlay.classList.contains('active');
      if (!wasOpen) modalReturnFocus = document.activeElement;
      document.getElementById('modalTitle').textContent = title;
      document.getElementById('modalSubtitle').textContent = options?.subtitle || '';
      const icon = document.getElementById('modalIcon');
      icon.innerHTML = options?.icon || '';
      icon.style.setProperty('--brand', options?.iconColor || '');
      const status = document.getElementById('modalStatus');
      status.innerHTML = options?.status?.label
        ? `<span class="dlg-pill" data-tone="${escapeHTML(options.status.tone || '')}">${escapeHTML(options.status.label)}</span>`
        : '';
      document.getElementById('modalBody').inert = false;
      document.getElementById('modalBody').innerHTML = content;
      document.getElementById('modalFooter').innerHTML = footer || '';
      overlay.classList.toggle('automation-editor-modal', !!options?.wide);
      overlay.classList.toggle('modal-sm', !!options?.small);
      if (overlay.dataset.extraClass) overlay.classList.remove(overlay.dataset.extraClass);
      overlay.dataset.extraClass = options?.extraClass || '';
      if (options?.extraClass) overlay.classList.add(options.extraClass);
      overlay.classList.add('active');
      overlay.setAttribute('aria-hidden', 'false');
      document.getElementById('modalBody').scrollTop = 0;
      if (icon.innerHTML || status.innerHTML) refreshIcons();
      updateModalScrollEdges();
      // Focus the first field (not a button: Enter shouldn't fire an action),
      // else the dialog itself so Tab starts inside it.
      requestAnimationFrame(() => {
        if (!overlay.classList.contains('active') || confirmDialogFinish) return;
        const dialog = overlay.querySelector('.modal');
        if (dialog.contains(document.activeElement) && document.activeElement !== dialog) return;
        const field = overlay.querySelector('#modalBody :is(input:not([type="hidden"]):not([type="checkbox"]):not([type="radio"]):not([type="color"]), textarea, select):not(:disabled)');
        (field && field.offsetParent && !window.matchMedia('(pointer: coarse)').matches ? field : dialog).focus({ preventScroll: true });
        updateModalScrollEdges();
      });
    }

    function hideModal() {
      const overlay = document.getElementById('modalOverlay');
      overlay.classList.remove('active');
      document.getElementById('modalBody').inert = false;
      overlay.setAttribute('aria-hidden', 'true');
      overlay.classList.remove('automation-editor-modal', 'modal-sm', 'is-scrolled', 'has-more');
      if (overlay.dataset.extraClass) overlay.classList.remove(overlay.dataset.extraClass);
      overlay.dataset.extraClass = '';
      const onDismiss = modalDismissHandler;
      modalDismissHandler = null;
      onDismiss?.();
      const target = modalReturnFocus;
      modalReturnFocus = null;
      if (!overlay.classList.contains('active') && target?.isConnected && typeof target.focus === 'function') target.focus({ preventScroll: true });
    }

    // Hairlines under the header / above the footer only while content
    // scrolls beneath them.
    function updateModalScrollEdges() {
      const overlay = document.getElementById('modalOverlay');
      const body = document.getElementById('modalBody');
      if (!overlay || !body) return;
      overlay.classList.toggle('is-scrolled', body.scrollTop > 2);
      overlay.classList.toggle('has-more', body.scrollHeight - body.clientHeight - body.scrollTop > 2);
    }

    // Escape closes; Tab stays inside the open dialog.
    function handleModalKeydown(event) {
      const overlay = document.getElementById('modalOverlay');
      // A Replay story plays above the dialog and owns the keyboard.
      if (!overlay?.classList.contains('active') || document.querySelector('.rs-overlay')) return;
      if (event.key === 'Escape') {
        // Pickers and menus inside the dialog close themselves first.
        if (event.defaultPrevented || event.target.closest?.('[aria-expanded="true"]')) return;
        event.preventDefault();
        hideModal();
        return;
      }
      if (event.key !== 'Tab') return;
      trapFocus(event, overlay.querySelector('.modal'));
    }

    function trapFocus(event, dialog, cycle = false) {
      const focusable = [...dialog.querySelectorAll('a[href], button, input, select, textarea, summary, [tabindex]:not([tabindex="-1"])')]
        .filter(el => !el.disabled && el.type !== 'hidden' && el.getClientRects().length && getComputedStyle(el).visibility !== 'hidden');
      if (!focusable.length) { event.preventDefault(); dialog.focus(); return; }
      if (cycle) {
        event.preventDefault();
        const index = focusable.indexOf(document.activeElement);
        focusable[(index + (event.shiftKey ? -1 : 1) + focusable.length) % focusable.length].focus();
        return;
      }
      const first = focusable[0];
      const last = focusable[focusable.length - 1];
      if (event.shiftKey && (document.activeElement === first || document.activeElement === dialog || !dialog.contains(document.activeElement))) {
        event.preventDefault();
        last.focus();
      } else if (!event.shiftKey && (document.activeElement === last || !dialog.contains(document.activeElement))) {
        event.preventDefault();
        first.focus();
      }
    }
    document.addEventListener('keydown', handleModalKeydown);
    window.addEventListener('resize', updateModalScrollEdges, { passive: true });
    // The dialog markup comes after this script.
    const watchModalBody = () => {
      const body = document.getElementById('modalBody');
      if (!body) return;
      body.addEventListener('scroll', updateModalScrollEdges, { passive: true });
      if (window.ResizeObserver) new ResizeObserver(updateModalScrollEdges).observe(body);
      new MutationObserver(updateModalScrollEdges).observe(body, { childList: true, subtree: true });
    };
    if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', watchModalBody);
    else watchModalBody();


    function editorValidity(save, hint, message) {
      if (!save) return;
      save.disabled = !!message || document.getElementById('modalBody').inert;
      if (!hint) return;
      hint.setAttribute('role', 'status');
      hint.textContent = message;
      hint.classList.remove('is-ok', 'is-error');
    }

    function editorFeedback(message, field) {
      const body = document.getElementById('modalBody');
      const error = document.createElement('div');
      error.id = 'editorError';
      error.className = 'inline-result is-error';
      error.setAttribute('role', 'alert');
      document.getElementById(error.id)?.remove();
      body.prepend(error);
      error.textContent = message;
      body.scrollTop = 0;
      if (field) {
        field.setAttribute('aria-invalid', 'true');
        field.setAttribute('aria-errormessage', error.id);
        field.focus();
        field.addEventListener('input', () => {
          field.removeAttribute('aria-invalid');
          field.removeAttribute('aria-errormessage');
          error.remove();
        }, { once: true });
      }
    }

    // A successful mutation is final. Only the read owner may offer Retry.
    async function commitEditor(button, write, refresh) {
      const ownsDialog = () => button?.isConnected && button.closest('#modalOverlay.active');
      if (!ownsDialog() || button.disabled || document.getElementById('modalBody').inert) return false;
      const body = document.getElementById('modalBody');
      const actions = document.querySelectorAll('#modalFooter button:enabled:not([data-action="hideModal"])');
      document.getElementById('editorError')?.remove();
      actions.forEach(action => action.disabled = true);
      body.inert = true;
      button.setAttribute('aria-busy', 'true');
      try {
        await write();
      } catch (error) {
        if (ownsDialog()) {
          body.inert = false;
          button.removeAttribute('aria-busy');
          actions.forEach(action => action.disabled = false);
          editorFeedback(requestErrorText(error, error.message || 'Could not save this change. Try again.'));
          button.focus({ preventScroll: true });
        }
        return false;
      }
      const current = !!ownsDialog();
      if (current) {
        modalDismissHandler = null;
        hideModal();
      }
      try {
        const result = await refresh?.();
        return current && result !== false && button.isConnected && !document.querySelector('#modalOverlay.active');
      } catch (error) {
        if (!error.stale && current && button.isConnected) setMessage('Change accepted. Could not refresh the view.', 'error');
        return false;
      }
    }

    function bindEditorDelete(id, options, write, refresh) {
      const button = document.getElementById(id);
      button?.addEventListener('click', async () => {
        if (await confirmDialog({ confirmLabel: 'Delete', ...options, destructive: true })) {
          await commitEditor(button, write, refresh);
        }
      });
    }

    // A destructive confirmation dialog. `onConfirm` runs the action; a
    // thrown error keeps the dialog open with the server's explanation.
    function confirmDestructive(title, bodyHTML, label, onConfirm) {
      showModal(title, `<p class="ub-help">${bodyHTML}</p>`, `
        <span id="confirmHint" role="alert" class="modal-hint"></span>
        <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
        <button id="confirmDestructive" class="primary-action is-destructive" type="button">${escapeHTML(label)}</button>
      `, { small: true });
      document.querySelector('#modalFooter [data-action="hideModal"]').focus();
      document.getElementById('confirmDestructive').addEventListener('click', async (e) => {
        const button = e.currentTarget;
        button.disabled = true;
        try {
          await onConfirm();
          if (button.isConnected) hideModal();
        } catch (error) {
          if (!button.isConnected) return;
          document.getElementById('confirmHint').textContent = requestErrorText(error);
          button.disabled = false;
        }
      });
    }

    // The in-app confirm(): resolves true when the person confirms, false on
    // Cancel or Escape. It has its own overlay above #modalOverlay, so an
    // open editor stays put underneath while it asks.
    let confirmDialogFinish = null;
    // A route change has the same draft policy as Cancel. Disconnect the old
    // controls so an async completion cannot act on a replacement editor.
    function dismissRouteDialogs() {
      detailInspector.close(false);
      confirmDialogFinish?.(false);
      if (document.querySelector('#modalOverlay.active')) hideModal();
      document.getElementById('modalBody').replaceChildren();
      document.getElementById('modalFooter').replaceChildren();
      document.querySelectorAll('.action-popover:popover-open').forEach(menu => menu.hidePopover());
    }

    function confirmDialog({ title, message = '', confirmLabel = 'OK', destructive = false }) {
      if (!title?.trim()) throw new TypeError('confirmDialog requires a title');
      confirmDialogFinish?.(false);
      const overlay = document.getElementById('confirmOverlay');
      const ok = document.getElementById('confirmOK');
      const cancel = document.getElementById('confirmCancel');
      const returnFocus = document.activeElement;
      document.getElementById('confirmTitle').textContent = title;
      document.getElementById('confirmMessage').textContent = message;
      ok.textContent = confirmLabel;
      ok.classList.toggle('is-destructive', destructive);
      overlay.classList.add('active');
      overlay.setAttribute('aria-hidden', 'false');
      return new Promise(resolve => {
        // Captured first so the editor underneath never sees these keys.
        const onKey = (event) => {
          if (event.key === 'Escape') {
            event.preventDefault();
            event.stopPropagation();
            finish(false);
          } else if (event.key === 'Tab') {
            event.preventDefault();
            event.stopPropagation();
            (document.activeElement === ok ? cancel : ok).focus();
          }
        };
        const finish = (confirmed) => {
          confirmDialogFinish = null;
          overlay.classList.remove('active');
          overlay.setAttribute('aria-hidden', 'true');
          ok.onclick = null;
          cancel.onclick = null;
          document.removeEventListener('keydown', onKey, true);
          if (returnFocus?.isConnected && typeof returnFocus.focus === 'function') returnFocus.focus({ preventScroll: true });
          resolve(confirmed);
        };
        confirmDialogFinish = finish;
        ok.onclick = () => finish(true);
        cancel.onclick = () => finish(false);
        document.addEventListener('keydown', onKey, true);
        // Destructive questions default to Cancel, like macOS alerts.
        (destructive ? cancel : ok).focus();
      });
    }


// Native light dismissal and Escape, with a viewport-clamped top layer.
// Keep the trigger in place so focus and scroll position survive dismissal.
function bindActionPopover(trigger) {
  const menu = trigger.nextElementSibling;
  function position() {
    const rect = trigger.getBoundingClientRect();
    // Reflow can leave the anchor outside the viewport while focus stays in the menu.
    const below = Math.min(innerHeight - 16, innerHeight - rect.bottom - 12);
    const above = Math.min(innerHeight - 16, rect.top - 12);
    const flip = below < menu.scrollHeight && above > below;
    menu.style.maxHeight = `${Math.max(40, flip ? above : below)}px`;
    const top = flip ? rect.top - menu.offsetHeight - 4 : rect.bottom + 4;
    menu.style.top = `${Math.max(8, Math.min(top, innerHeight - menu.offsetHeight - 8))}px`;
    menu.style.left = `${Math.max(8, Math.min(innerWidth - 8, rect.right) - menu.offsetWidth)}px`;
  }
  trigger.addEventListener('click', () => {
    if (menu.matches(':popover-open')) return menu.hidePopover();
    menu.showPopover({ source: trigger });
    position();
    menu.querySelector('button, a')?.focus({ preventScroll: true });
  });
  menu.addEventListener('beforetoggle', event => {
    const open = event.newState === 'open';
    trigger.setAttribute('aria-expanded', String(open));
    if (open) window.addEventListener('resize', position);
    else window.removeEventListener('resize', position);
  });
  menu.addEventListener('keydown', event => {
    if (event.key !== 'Escape') return;
    event.preventDefault();
    event.stopPropagation();
    menu.hidePopover();
    trigger.focus({ preventScroll: true });
  });
}

// One list companion. Callers own the record and draft. Resolve the opener
// again after a refresh because the original button may have been replaced.
const detailInspector = (() => {
  const dock = matchMedia('(min-width: 1200px)');
  let layer, panel, owner;
  const above = () => document.querySelector('.modal-overlay.active, #homePalette:not(.hidden), :popover-open');
  function fitKeyboard() {
    const viewport = window.visualViewport;
    if (!layer || !viewport) return;
    layer.style.setProperty('--visible-top', viewport.scale === 1 ? viewport.offsetTop + 'px' : '');
    layer.style.setProperty('--visible-height', viewport.scale === 1 ? viewport.height + 'px' : '');
  }
  function layout() {
    if (!panel) return;
    const modal = !dock.matches;
    document.getElementById('appShell').inert = modal;
    panel.setAttribute('role', modal ? 'dialog' : 'region');
    if (modal) panel.setAttribute('aria-modal', 'true');
    else panel.removeAttribute('aria-modal');
    if (modal && !panel.contains(document.activeElement) && !above()) panel.focus({preventScroll:true});
  }
  function close(restore = true) {
    if (!panel) return;
    const target = owner.opener();
    target?.setAttribute('aria-expanded', 'false');
    target?.removeAttribute('aria-controls');
    document.getElementById('appShell').inert = false;
    layer.remove();
    dock.removeEventListener('change', layout);
    window.visualViewport?.removeEventListener('resize', fitKeyboard);
    window.visualViewport?.removeEventListener('scroll', fitKeyboard);
    document.removeEventListener('keydown', keydown);
    const done = owner.onClose;
    owner = panel = layer = null;
    done?.();
    if (!restore || above()) return;
    const fallback = document.querySelector('#appShell .view:not(.hidden) h1, #specimens h1');
    const focus = target?.getClientRects().length ? target : fallback;
    if (focus) {
      if (focus === fallback) focus.tabIndex = -1;
      focus.focus({preventScroll:true});
    }
  }
  function keydown(event) {
    if (event.defaultPrevented || above()) return;
    if (event.key === 'Escape') { event.preventDefault(); close(); }
    else if (event.key === 'Tab' && !dock.matches) trapFocus(event, panel);
  }
  function mark() {
    const target = owner?.opener();
    if (target) {
      target.setAttribute('aria-expanded', 'true');
      target.setAttribute('aria-controls', 'detailInspector');
    }
  }
  // Body and footer are trusted feature templates, as in showModal.
  function open(options) {
    if (!panel) {
      layer = document.createElement('div');
      layer.className = 'detail-layer';
      layer.innerHTML = '<section id="detailInspector" aria-labelledby="detailHeading" tabindex="-1"></section>';
      document.body.append(layer);
      panel = layer.firstElementChild;
      layer.onclick = e => { if (e.target === layer || e.target.closest('[data-close-detail]')) close(); };
      dock.addEventListener('change', layout);
      window.visualViewport?.addEventListener('resize', fitKeyboard);
      window.visualViewport?.addEventListener('scroll', fitKeyboard);
      fitKeyboard();
      document.addEventListener('keydown', keydown);
    } else {
      owner.opener()?.setAttribute('aria-expanded', 'false');
      owner.opener()?.removeAttribute('aria-controls');
      owner.onClose?.();
    }
    owner = options;
    panel.innerHTML = `<header><i class="lucide" aria-hidden="true" data-lucide="${escapeHTML(options.icon)}"></i>
      <h2 id="detailHeading">${escapeHTML(options.title)}</h2>
      <button type="button" class="icon-btn" data-close-detail aria-label="Close details"><i class="lucide" data-lucide="x"></i></button></header>
      <div class="detail-content">${options.body}</div>
      ${options.footer ? `<footer>${options.footer}</footer>` : ''}`;
    mark();
    layout();
    refreshIcons();
    if (dock.matches) owner.opener()?.scrollIntoView({block:'nearest'});
    panel.focus({preventScroll:true});
    return panel;
  }
  return {open, close, mark};
})();

const activityOutcomes = {
  ok: ['Success', 'healthy'], info: ['Info', 'neutral'],
  error: ['Error', 'failed'], warning: ['Warning', 'degraded']
};

// Both feed events and execution reports keep status and time in separate
// columns. Names, outcome and timestamp are escaped by the caller.
function eventSummary(name, outcome, state, tone, clock) {
  return `<span class="run-summary">
    <span class="run-name ub-item-title">${name}</span>
    <span class="run-state run-${tone}">${escapeHTML(state)}</span>
    ${clock}
    <span class="run-outcome">${outcome}</span>
  </span>`;
}
