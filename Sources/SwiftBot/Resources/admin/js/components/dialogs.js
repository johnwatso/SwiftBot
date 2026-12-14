// Shared modal & confirmation dialog component with Tab focus trapping,
// Escape dismissal, and focus restoration.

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
        if (!overlay.classList.contains('active')) return;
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
    function confirmDialog({ title, message = '', confirmLabel = 'OK', destructive = false }) {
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
        requestAnimationFrame(() => (destructive ? cancel : ok).focus());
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
