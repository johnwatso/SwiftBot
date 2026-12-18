// Feature adapters supply plain text, an allowlisted diagnostic projection and
// optional read/editor callbacks. No raw API objects or action replay here.
const mounted = new WeakMap();
const states = new Map([
  ['Success', ['circle-check', 'healthy']],
  ['Failed', ['circle-x', 'failed']],
  ['Skipped', ['skip-forward', 'neutral']],
  ['Waiting', ['clock-3', 'info']],
  ['Running', ['circle-play', 'info']],
  ['Needs review', ['triangle-alert', 'degraded']],
  ['Unknown', ['circle-help', 'neutral']]
]);
const time = new Intl.DateTimeFormat(undefined, { hour:'numeric', minute:'2-digit' });
const limit = 5;

function glyph(status) {
  const [icon,tone] = states.get(status) || states.get('Unknown');
  return `<i aria-hidden="true" class="lucide run-symbol run-${tone}" data-lucide="${icon}"></i>`;
}

function row(record, id, open) {
  const { title, status, date, outcome, subtitle } = record;
  const clock = Number.isFinite(date.getTime())
    ? `<time datetime="${date.toISOString()}" title="${escapeHTML(date.toLocaleString())}">${escapeHTML(time.format(date))}</time>` : '';
  const tone = states.get(status)[1];
  return `<div class="ub-item"><div class="run-body">
    <div class="run-line">
      <button type="button" class="ub-item-main run-disclosure" data-run
        aria-expanded="${open}" aria-controls="${id}">
        ${glyph(status)}
        <span class="run-summary">
          <span class="run-name">${escapeHTML(title)}</span>
          <span class="run-state run-${tone}">${escapeHTML(status)}</span>
          ${clock}
          <span class="run-outcome">${subtitle ? `<strong>${escapeHTML(subtitle)}</strong> ` : ''}${escapeHTML(outcome)}</span>
        </span>
        <i class="lucide ub-item-chevron" aria-hidden="true" data-lucide="chevron-right"></i>
      </button>
    </div>
    <div id="${id}" class="run-inspector" ${open ? '' : 'hidden'}></div>
  </div></div>`;
}

function durationLabel(ms) {
  if (ms < 1000) return ms + ' ms';
  const seconds = Math.floor(ms / 1000);
  if (seconds < 60) return (ms / 1000).toLocaleString(undefined, {maximumFractionDigits:2}) + ' s';
  if (seconds < 3600) return Math.floor(seconds / 60) + 'm ' + seconds % 60 + 's';
  return Math.floor(seconds / 3600) + 'h ' + Math.floor(seconds % 3600 / 60) + 'm';
}

function inspector(panel, record) {
  const { date, durationMS, facts = [], steps = [], actions = [], guidance, diagnostic } = record;
  const info = [...facts];
  if (Number.isFinite(date.getTime())) info.unshift([record.timeLabel, date.toLocaleString()]);
  if (Number.isFinite(durationMS) && durationMS >= 0) {
    info.push(['Duration', durationLabel(durationMS)]);
  }
  panel.innerHTML = `
    ${guidance ? `<p class="run-guidance">${escapeHTML(guidance)}</p>` : ''}
    <dl class="run-facts">${info.filter(([,value]) => value != null && value !== '').map(([label,value]) =>
      `<div><dt>${escapeHTML(label)}</dt><dd>${escapeHTML(value)}</dd></div>`).join('')}</dl>
    ${steps.length ? `<ol class="run-steps" aria-label="Execution steps">${steps.map(step =>
      `<li>${glyph(step.status)}<span><span class="visually-hidden">${escapeHTML(step.status)} </span>${escapeHTML(step.name)}</span>
        <span class="run-note">${escapeHTML(step.detail)}</span></li>`).join('')}</ol>` : ''}
    <div class="run-actions">
      ${actions.map((action,i) => `<button class="mini-btn" type="button" data-context="${i}">${escapeHTML(action.label)}</button>`).join('')}
      ${diagnostic ? `<button type="button" class="tertiary-action" aria-expanded="false" aria-controls="${panel.id}-raw" data-diagnostic>Diagnostics</button>` : ''}
    </div>
    ${diagnostic ? `<div id="${panel.id}-raw" hidden>
      <pre tabindex="0">${escapeHTML(JSON.stringify(diagnostic, null, 2))}</pre>
      <button type="button" class="mini-btn" data-copy>Copy diagnostics</button> <span role="status"></span>
    </div>` : ''}`;
  panel.querySelectorAll('[data-context]').forEach(button => {
    button.onclick = actions[button.dataset.context].perform;
  });
  if (diagnostic) {
    const toggle = panel.querySelector('[data-diagnostic]');
    const raw = document.getElementById(toggle.getAttribute('aria-controls'));
    toggle.onclick = () => {
      raw.hidden = !raw.hidden;
      toggle.setAttribute('aria-expanded', String(!raw.hidden));
    };
    panel.querySelector('[data-copy]').onclick = async () => {
      const result = raw.querySelector('[role=status]');
      try { await navigator.clipboard.writeText(raw.querySelector('pre').textContent); result.textContent = 'Copied'; }
      catch { result.textContent = 'Select the text above to copy it manually.'; }
    };
  }
  refreshIcons();
}

function createHistory(host, {title, empty, section}) {
  let records = [], pending, all = false, status = '', query = '';
  const expanded = new Set();
  host.dataset.runHistory = '';
  host.innerHTML = `<section class="ub-group${section ? ' page-section' : ''}">
    <div class="ub-group-head"><h2></h2>
      <div class="run-tools">
        <button type="button" class="icon-btn" data-updates hidden aria-label="Show updates" data-tooltip="Show updates">
          <i class="lucide" aria-hidden="true" data-lucide="refresh-cw"></i>
        </button>
        <span class="visually-hidden" role="status" data-pending></span>
        <button type="button" class="tertiary-action" data-all></button>
      </div>
    </div>
    <div data-filter-area hidden><div class="page-filters">
      <label class="search-field"><i class="lucide" data-lucide="search"></i><input type="search" placeholder="Search runs" aria-label="Search runs"></label>
      <select class="field-select" aria-label="Run status"><option value="">All statuses</option></select>
    </div></div>
    <div data-results></div>
  </section>`;
  const find = selector => host.querySelector(selector);
  const results = find('[data-results]');
  const more = find('[data-all]');
  const updates = find('[data-updates]');
  const filter = find('select');
  const search = find('input');
  function draw() {
    const matches = all ? records.filter(r => (!status || status === r.status) &&
      (!query || [r.title, r.subtitle, r.outcome, ...(r.facts || []).map(([,value]) => value), ...(r.steps || []).map(step => step.detail)]
        .some(value => String(value ?? '').toLocaleLowerCase().includes(query)))) : records.slice(0,limit);
    find('h2').textContent = (all ? 'Run history' : title) + ' · ' + matches.length;
    more.hidden = !all && records.length <= limit;
    more.textContent = all ? 'Show recent' : 'View all (' + records.length + ')';
    more.setAttribute('aria-expanded', String(all));
    find('[data-filter-area]').hidden = !all;
    let day;
    results.innerHTML = matches.length ? `<div class="ub-list glass">${matches.map((record,i) => {
      const key = record.date.toDateString();
      const heading = day === key ? '' : `<h3 class="ub-group-label run-date">${escapeHTML(activityDayLabel(record.date))}</h3>`;
      day = key;
      return heading + row(record, host.id + '-run-' + i, expanded.has(record.key));
    }).join('')}</div>` : `<div class="ub-empty glass">${records.length
      ? 'No matching runs. <button type="button" class="tertiary-action" data-reset>Reset filters</button>' : escapeHTML(empty)}</div>`;
    results.querySelectorAll('[data-run]').forEach((button,i) => {
      const record = matches[i];
      const panel = document.getElementById(button.getAttribute('aria-controls'));
      if (record.bindRow) record.bindRow(button);
      if (!panel.hidden) inspector(panel,record);
      button.onclick = () => {
        panel.hidden = !panel.hidden;
        button.setAttribute('aria-expanded', String(!panel.hidden));
        if (panel.hidden) expanded.delete(record.key);
        else {
          expanded.add(record.key);
          if (!panel.hasChildNodes()) inspector(panel,record);
        }
      };
    });
    const reset = find('[data-reset]');
    if (reset) reset.onclick = () => {
      search.value = filter.value = query = status = '';
      draw();
      search.focus();
    };
    refreshIcons();
  }
  function accept(next) {
    records = next;
    pending = null;
    updates.hidden = true;
    find('[data-pending]').textContent = '';
    const available = new Set(records.map(r => r.status));
    for (const key of expanded) if (!records.some(r => r.key === key)) expanded.delete(key);
    filter.length = 1;
    for (const state of states.keys()) if (available.has(state) || status === state) filter.add(new Option(state,state));
    filter.value = status;
    draw();
  }
  more.onclick = () => {
    all = !all;
    draw();
    if (all) search.focus({preventScroll:true});
  };
  filter.onchange = () => { status = filter.value; draw(); };
  search.oninput = () => { query = search.value.trim().toLocaleLowerCase(); draw(); };
  updates.onclick = () => {
    accept(pending);
    (more.hidden ? find('[data-run]') : more)?.focus({preventScroll:true});
  };
  let signature;
  return incoming => {
    const version = new Date().toDateString() + JSON.stringify(incoming);
    if (signature === version) return;
    signature = version;
    const next = incoming.map(r => ({
      ...r, date:new Date(r.timestamp ?? NaN), status:states.has(r.status) ? r.status : 'Unknown'
    })).sort((a,b) => (b.date.getTime() || 0) - (a.date.getTime() || 0));
    // Hold the entire snapshot while inspecting. Even an updated in-flight
    // step can otherwise move a row or displace the fifth visible execution.
    if (records.length && (expanded.size || host.contains(document.activeElement) || pending)) {
      pending = next;
      updates.hidden = false;
      find('[data-pending]').textContent = 'New run information available. Choose Show updates to refresh.';
    } else accept(next);
  };
}

export function render(host, options) {
  if (!host.firstElementChild || !mounted.has(host)) mounted.set(host, createHistory(host,options));
  mounted.get(host)(options.records);
}
