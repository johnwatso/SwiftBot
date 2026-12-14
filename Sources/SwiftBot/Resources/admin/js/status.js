// Shared operational status taxonomy for SwiftBot WebUI.
// See Documentation/WEBUI_DESIGN.md §5.

const OPERATIONAL_STATUS = {
  healthy:        { label: 'Healthy',        icon: 'check-circle-2',     tone: 'healthy' },
  degraded:       { label: 'Degraded',       icon: 'triangle-alert',     tone: 'warning' },
  failed:         { label: 'Failed',         icon: 'circle-alert',       tone: 'critical' },
  disabled:       { label: 'Disabled',       icon: 'pause-circle',       tone: 'neutral' },
  not_configured: { label: 'Not configured', icon: 'sliders-horizontal', tone: 'info' },
  unknown:        { label: 'Unknown',        icon: 'help-circle',        tone: 'neutral' }
};

function normalizeOperationalStatus(state) {
  const s = String(state || '').toLowerCase();
  if (s === 'healthy' || s === 'ok' || s === 'running' || s === 'connected') return 'healthy';
  if (s === 'degraded' || s === 'warning') return 'degraded';
  if (s === 'failed' || s === 'critical' || s === 'error') return 'failed';
  if (s === 'disabled' || s === 'paused' || s === 'off' || s === 'stopped') return 'disabled';
  if (s === 'not_configured' || s === 'unconfigured') return 'not_configured';
  return 'unknown';
}

function operationalStatusBadge(state, labelOverride) {
  const key = normalizeOperationalStatus(state);
  const meta = OPERATIONAL_STATUS[key];
  const esc = typeof escapeHTML === 'function' ? escapeHTML : (v) => String(v ?? '');
  return `<span class="op-status-badge" data-op-status="${key}"><i class="lucide" data-lucide="${meta.icon}" aria-hidden="true"></i><span>${esc(labelOverride || meta.label)}</span></span>`;
}

function readableOverviewOverall(health, issueCount = 0) {
  if (!health) return '';
  if (issueCount > 0 || health.state === 'warning' || health.state === 'critical') {
    return issueCount > 0 ? `Needs attention · ${issueCount} ${issueCount === 1 ? 'issue' : 'issues'}` : 'Needs attention';
  }
  if (health.state === 'healthy') return 'Working normally';
  return 'Not running';
}
