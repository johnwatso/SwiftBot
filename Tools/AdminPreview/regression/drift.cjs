// Audit declarations, not line numbers. Moving an unchanged rule within a file
// costs nothing. Duplicating it or increasing specificity creates a new record.
const { execFileSync } = require('node:child_process');
const fs = require('node:fs');
const path = require('node:path');
const postcss = require('postcss');
const root = path.resolve(__dirname, '../../..');
const admin = 'Sources/SwiftBot/Resources/admin/';
const primitives = /\.(?:primary-action|secondary-action|tertiary-action|mini-btn|icon-btn|field-(?:input|select|textarea)|segmented|search-field|tab-strip(?:-btn)?|filter-chip|badge|op-status-badge|ub-item(?:-main|-title)?|data-table|action-popover)\b/;
const variant = /\.[\w-]+-(?:btn|button|pill|chip|segmented|switch|toggle|badge|tabs?|input|select)\b/;
const chrome = /^(?:color|background.*|border.*|box-shadow|font.*|line-height|padding.*|(?:min-|max-)?height|opacity|appearance|outline.*)$/;
const inline = /\bstyle\s*=\s*(["'])(.*?)\1/gs;
const layout = /(?:^|;)\s*(?:display|position|flex[\w-]*|grid[\w-]*|gap|align-[\w-]+|justify-[\w-]+|margin[\w-]*|padding[\w-]*|(?:min-|max-)?(?:width|height)|border-radius|color|background[\w-]*|font[\w-]*)\s*:/i;
const literal = /(?:#[a-f\d]{3,8}\b|(?:rgba?|hsla?|oklch)\(|\b(?:red|green|orange|white|black)\b)/i;
const normalize = text => text.trim().replace(/\s+/g, ' ');

function risks(file, source) {
  const found = [];
  if (!file.endsWith('.css')) {
    for (const [, , value] of source.matchAll(inline)) {
      if (layout.test(value)) found.push('inline ' + normalize(value));
    }
    return found;
  }
  const canonical = file === 'css/design-system.css';
  postcss.parse(source, { from: file }).walkDecls(d => {
    if (d.parent.type !== 'rule') return;
    const selector = normalize(d.parent.selector);
    const prop = d.prop.toLowerCase();
    const record = selector + ' { ' + prop + ': ' + normalize(d.value) + ' }';
    if (d.important) found.push('important ' + record);
    if (canonical) return;
    if (/#[-\w]+/.test(selector) && /\b(?:input|select|textarea)\b/.test(selector) && chrome.test(prop)) found.push('field ' + record);
    if ((primitives.test(selector) || variant.test(selector) || /\bbutton\b/.test(selector)) && chrome.test(prop)) found.push('control ' + record);
    if (/color|background|fill|stroke|border|^--(?:status|danger|focus)/.test(prop) && literal.test(d.value)) found.push('colour ' + record);
    if (/^--(?:control-|panel-radius|status-|danger-|focus-color|ub-)/.test(prop)) found.push('token ' + record);
  });
  return found;
}

function additions(file, before, after) {
  const counts = new Map();
  for (const key of risks(file, before)) counts.set(key, (counts.get(key) || 0) + 1);
  return risks(file, after).filter(key => {
    if (!counts.get(key)) return true;
    counts.set(key, counts.get(key) - 1);
    return false;
  }).map(key => file + ' ' + key);
}

if (require.main === module) {
  const git = (...args) => execFileSync('git', args, { cwd: root, encoding: 'utf8', maxBuffer: 8e6 });
  // Default: everything this branch and the working tree add on top of main.
  // On main itself that is just the uncommitted work. Pass a ref to override.
  const ref = process.argv[2] || (() => {
    try { return git('merge-base', 'HEAD', 'main').trim(); } catch { return 'HEAD'; }
  })();
  const base = git('rev-parse', '--verify', '--end-of-options', ref + '^{commit}').trim();
  const known = new Set(git('ls-tree', '-r', '--name-only', base, '--', admin).split('\n'));
  const exceptions = require('./exceptions.json');
  for (const { match, reason, evidence } of exceptions) {
    if (!match || !reason || reason.length < 30 || !evidence || !fs.existsSync(path.join(root, evidence))) throw Error('Each exception needs an exact match, task-specific reason and evidence path');
  }
  const files = fs.readdirSync(path.join(root,admin), { recursive: true })
    .filter(file => !file.startsWith('assets/') && /\.(css|html|js)$/.test(file));
  for (const file of files) {
    const before = known.has(admin + file) ? git('show', base + ':' + admin + file) : '';
    const changes = additions(file, before, fs.readFileSync(path.join(root,admin,file), 'utf8'));
    // The five shipped stylesheets own every layer. A new one is a new override file.
    if (file.endsWith('.css') && !known.has(admin + file)) changes.unshift(file + ' stylesheet new file');
    for (const key of changes) {
      const index = exceptions.findIndex(entry => entry.match === key);
      if (index >= 0) exceptions.splice(index, 1);
      else { console.error(key); process.exitCode = 1; }
    }
  }
}
module.exports = { additions };
