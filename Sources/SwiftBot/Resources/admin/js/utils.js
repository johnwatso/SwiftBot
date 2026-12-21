// Shared utility helpers for SwiftBot WebUI: formatting, media URLs, image fallbacks,
// save-status feedback, edit-safety guards, and automation trigger/target compatibility.

function escapeHTML(s) {
  return String(s ?? '').replace(/[&<>"']/g, c => ({
    '&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'
  }[c]));
}

// Only the serving node may receive a recording access token. Keep URLs
// relative and serialize them before interpolating into an HTML attribute.
function localMediaURL(value, accessQuery = '', quality = '') {
  const base = String(value || '').trim();
  if (!base) return '';
  let url;
  try { url = new URL(base, location.href); } catch { return ''; }
  if (!['http:', 'https:'].includes(url.protocol) || url.origin !== location.origin
      || url.username || url.password || url.hash || url.pathname.startsWith('//')) return '';
  if (quality) url.searchParams.set('quality', quality);
  return url.pathname + url.search + accessQuery;
}

function mediaMP4URL(item, quality = 'original') {
  const accessQuery = typeof mediaAccessQuery === 'function' ? mediaAccessQuery() : '';
  return localMediaURL(item?.streamURL, accessQuery, quality);
}

function revealImageFallback(img) {
  if (!img || img.tagName !== 'IMG' || img.dataset.fallback !== 'next-sibling') return;
  img.style.display = 'none';
  if (img.nextElementSibling) img.nextElementSibling.style.display = 'flex';
}

function applyBrokenImageFallbacks(root = document) {
  root.querySelectorAll('img[data-fallback="next-sibling"]').forEach((img) => {
    if (!img.getAttribute('src') || (img.complete && img.naturalWidth === 0)) {
      revealImageFallback(img);
    }
  });
}

function anDuration(seconds) {
  const s = Math.max(0, Math.round(seconds || 0));
  const h = Math.floor(s / 3600);
  const m = Math.round((s % 3600) / 60);
  if (h >= 100) return `${h.toLocaleString()}h`;
  return h ? `${h.toLocaleString()}h ${m}m` : `${m}m`;
}

// Concise, locale-aware date/time formatting (e.g. "14 Dec · 10:52 am").
function formatShortDateTime(value, timeZone) {
  const d = value instanceof Date ? value : new Date(value);
  if (!Number.isFinite(d.getTime())) return '';
  const tzOpts = timeZone ? { timeZone } : {};
  try {
    const datePart = d.toLocaleDateString(undefined, { day: 'numeric', month: 'short', ...tzOpts });
    const timePart = d.toLocaleTimeString(undefined, { hour: 'numeric', minute: '2-digit', ...tzOpts }).toLowerCase();
    return `${datePart} · ${timePart}`;
  } catch (_) {
    const datePart = d.toLocaleDateString(undefined, { day: 'numeric', month: 'short' });
    const timePart = d.toLocaleTimeString(undefined, { hour: 'numeric', minute: '2-digit' }).toLowerCase();
    return `${datePart} · ${timePart}`;
  }
}

function anTrend(current, previous) {
  if (!previous) return '';
  const change = Math.round((current - previous) / previous * 100);
  if (!change) return '<span class="an-trend">same</span>';
  return `<span class="an-trend ${change > 0 ? 'is-up' : 'is-down'}">${change > 0 ? '+' : ''}${change}%</span>`;
}

function defaultSendTargetForTrigger(triggerKind) {
  if (['messageCreated', 'reactionAdded', 'slashCommand'].includes(triggerKind)) return 'replyToTrigger';
  if (['userJoinedVoice', 'userLeftVoice', 'userMovedVoice'].includes(triggerKind)) return 'sameChannel';
  if (['memberJoined', 'memberLeft'].includes(triggerKind)) return 'directMessage';
  return 'specificChannel';
}

function allowedSendTargetsForTrigger(triggerKind) {
  if (['schedule', 'scheduledEvent', 'mediaAdded'].includes(triggerKind)) {
    return [['specificChannel', 'Specific channel']];
  }
  if (['messageCreated', 'reactionAdded', 'slashCommand'].includes(triggerKind)) {
    return [
      ['replyToTrigger', 'Reply'],
      ['sameChannel', 'Same channel'],
      ['directMessage', 'DM the user'],
      ['specificChannel', 'Specific channel']
    ];
  }
  if (['memberJoined', 'memberLeft'].includes(triggerKind)) {
    return [
      ['directMessage', 'DM the user'],
      ['specificChannel', 'Specific channel']
    ];
  }
  // Voice triggers have a channel and a user, but no message to reply to.
  return [
    ['sameChannel', 'Same channel'],
    ['directMessage', 'DM the user'],
    ['specificChannel', 'Specific channel']
  ];
}

// Both notices use the bottom of the viewport. Only the latest may occupy it.
let saveStatusTimer = null;
let messageTimer = null;
function hideSaveStatus() {
  const pill = document.getElementById('saveStatusPill');
  if (!pill) return;
  clearTimeout(saveStatusTimer);
  pill.classList.remove('is-visible');
  pill.textContent = '';
}

function setMessage(text, kind) {
  const node = document.getElementById('message');
  if (!node) return;
  clearTimeout(messageTimer);
  if (text) hideSaveStatus();
  node.textContent = text || '';
  node.className = 'message' + (kind ? ` ${kind}` : '');
  node.setAttribute('role', kind === 'error' ? 'alert' : 'status');
  node.onclick = () => setMessage('', '');
  if (text) messageTimer = setTimeout(() => { node.textContent = ''; }, kind === 'error' ? 10000 : 5000);
}

function showSaveStatus(state, text) {
  const pill = document.getElementById('saveStatusPill');
  if (!pill) return;
  setMessage('', '');
  clearTimeout(saveStatusTimer);
  pill.dataset.state = state;
  pill.textContent = text;
  pill.classList.add('is-visible');
  if (state !== 'saving') {
    saveStatusTimer = setTimeout(hideSaveStatus, state === 'error' ? 3200 : 1800);
  }
}

// Only a refused write rolls back a switch. Read owners retry without replaying the change.
async function saveSwitch(input, write, refresh) {
  const checked = input.checked;
  input.disabled = true;
  showSaveStatus('saving', 'Saving…');
  try {
    await write();
  } catch (error) {
    input.disabled = false;
    input.checked = !checked;
    showSaveStatus('error', requestErrorText(error, 'Could not save setting'));
    return;
  }
  showSaveStatus('saved', 'Saved');
  try {
    await refresh();
  } catch (error) {
    if (!error.stale) showSaveStatus('error', 'Saved. Could not refresh the view.');
  } finally {
    input.disabled = false;
  }
}

function isUserEditingModalOrInput(containerId) {
  if (document.getElementById('modalOverlay')?.classList.contains('active')) return true;
  const active = document.activeElement;
  if (!active) return false;
  const isField = active.matches?.('input, textarea, select, [contenteditable="true"]');
  if (!isField) return false;
  if (!containerId) return true;
  return Boolean(document.getElementById(containerId)?.contains(active));
}

// Keep the last successful rows visible and label their age on read failures.
// The supplied retry must only repeat a GET, never a mutation.
function readNotice(host, name, { retry, stale = false, forbidden = false } = {}) {
  const id = host.id + 'ReadNotice';
  document.getElementById(id)?.remove();
  if (!name) return;
  const notice = document.createElement('div');
  notice.id = id;
  notice.className = 'ac-note';
  notice.setAttribute('role', retry ? 'alert' : 'status');
  notice.textContent = forbidden ? `You don’t have access to ${name}. ` : retry
    ? `Could not load ${name}. ${stale ? 'Showing the last successful result. It may be out of date. ' : ''}`
    : `Loading ${name}…`;
  if (retry) {
    const button = document.createElement('button');
    button.type = 'button';
    button.className = 'mini-btn';
    button.textContent = 'Retry';
    button.addEventListener('click', retry, { once: true });
    notice.append(button);
  }
  host.before(notice);
  return notice;
}

// Run a view's GET with a local loading notice, a persistent failure with
// Retry, and a re-render when it succeeds (audit H6). `read` must be a GET.
async function readWithNotice(hostID, name, read, { hasData = () => false, rerender } = {}) {
  const host = document.getElementById(hostID);
  if (host && !hasData()) readNotice(host, name);
  try {
    const data = await read();
    if (host) readNotice(host);
    rerender?.();
    return data;
  } catch (error) {
    // A newer read of the same channel superseded this one and will render.
    if (error?.stale) return undefined;
    if (host) readNotice(host, name, {
      stale: hasData(),
      forbidden: error.status === 403 && !hasData(),
      retry: () => readWithNotice(hostID, name, read, { hasData, rerender }).catch(() => {})
    });
    throw error;
  }
}

// Roving focus for exclusive controls. Panels are wired by their owning view.
function bindChoiceKeys(group) {
  const choices = [...group.querySelectorAll('button:not(:disabled)')];
  const selected = choices.find(button => button.matches('[aria-selected=true], [aria-checked=true], [aria-pressed=true]')) || choices[0];
  choices.forEach(button => { button.tabIndex = button === selected ? 0 : -1; });
  group.onkeydown = event => {
    const index = choices.indexOf(event.target);
    if (index < 0) return;
    const next = { ArrowRight: index + 1, ArrowDown: index + 1, ArrowLeft: index - 1, ArrowUp: index - 1, Home: 0, End: choices.length - 1 }[event.key];
    if (next == null) return;
    event.preventDefault();
    const target = choices[(next + choices.length) % choices.length];
    target.focus();
    target.click();
  };
}

// Editor radio buttons update in place. The group keeps a single tab stop
// even when an external input (e.g. a custom colour) clears the selection.
function bindRadioChoices(group, changed) {
  const select = choice => {
    group.querySelectorAll('[role=radio]').forEach(button => {
      button.setAttribute('aria-checked', String(button === choice));
      button.classList.toggle('is-selected', button === choice);
    });
    bindChoiceKeys(group);
  };
  bindChoiceKeys(group);
  group.onclick = event => {
    const choice = event.target.closest('button[role=radio]:enabled');
    if (!choice) return;
    select(choice);
    choice.focus({ preventScroll: true });
    changed?.(choice);
  };
  return select;
}

// Canonical settings switch row (WEBUI_DESIGN.md · Form section). The visible
// title names the native checkbox and the description describes it, so every
// row gets the same accessible name, state and hit area.
function switchRow(id, title, desc, on, extra = '') {
  return `
        <div class="ub-row">
          <div class="ub-row-text">
            <div class="ub-row-title" id="${id}-label">${title}</div>
            ${desc ? `<div class="ub-row-desc" id="${id}-desc">${desc}</div>` : ''}
          </div>
          <label class="switch"><input id="${id}" type="checkbox" aria-labelledby="${id}-label"${desc ? ` aria-describedby="${id}-desc"` : ''} ${on ? 'checked' : ''} ${extra}><span class="switch-track"><span class="switch-knob"></span></span></label>
        </div>`;
}

// Calendar arithmetic keeps Yesterday correct through daylight saving changes.
function activityDayLabel(date) {
  if (!Number.isFinite(date.getTime())) return 'Date unavailable';
  const today = new Date();
  const yesterday = new Date(today);
  yesterday.setDate(today.getDate() - 1);
  if (date.toDateString() === today.toDateString()) return 'Today';
  if (date.toDateString() === yesterday.toDateString()) return 'Yesterday';
  return date.toLocaleDateString(undefined, {
    weekday: 'long', day: 'numeric', month: 'long',
    year: date.getFullYear() === today.getFullYear() ? undefined : 'numeric'
  });
}

// Load the inspector only when a history surface needs it.
async function renderRunHistory(host, options) {
  const session = typeof currentUser === 'undefined' ? undefined : currentUser;
  let history;
  try { history = await import('./components/activity-history.js'); }
  catch {
    readNotice(host, 'run history', { retry: () => renderRunHistory(host, options) });
    return;
  }
  if (typeof currentUser !== 'undefined' && session !== currentUser) return;
  readNotice(host);
  history.render(host, options);
}

// Legacy errors may contain request URLs or credentials. The adapters also
// exclude trigger payloads, authors, message samples and AI output entirely.
function runDiagnosticText(value) {
  return String(value ?? '')
    .replace(/https?:\/\/\S+/gi, '[URL removed]')
    .replace(/\b(?:Bot|Bearer)\s+[A-Za-z0-9_.~-]{8,}/g, '[credential removed]')
    .replace(/\b(?:token|password|secret|authorization)\s*[:=]\s*\S+/gi, '[credential removed]');
}
