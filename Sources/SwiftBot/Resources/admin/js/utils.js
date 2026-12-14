// Shared utility helpers for SwiftBot WebUI: formatting, media URLs, image fallbacks,
// save-status feedback, edit-safety guards, and automation trigger/target compatibility.

function mediaMP4URL(item) {
  const base = String(item?.streamURL || '').trim();
  if (!base) return '';
  const sep = base.includes('?') ? '&' : '?';
  const accessQuery = typeof mediaAccessQuery === 'function' ? mediaAccessQuery() : '';
  return `${base}${sep}quality=original${accessQuery}`;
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

let saveStatusTimer = null;
function showSaveStatus(state, text) {
  const pill = document.getElementById('saveStatusPill');
  if (!pill) return;
  clearTimeout(saveStatusTimer);
  pill.dataset.state = state;
  pill.textContent = text;
  pill.classList.add('is-visible');
  if (state !== 'saving') {
    saveStatusTimer = setTimeout(() => { pill.classList.remove('is-visible'); }, state === 'error' ? 3200 : 1800);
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
