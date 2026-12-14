// Audit declarations, not line numbers. Moving an unchanged rule within a file
// costs nothing. Duplicating it or increasing specificity creates a new record.
const { execFileSync } = require('node:child_process');
const fs = require('node:fs');
const path = require('node:path');
const postcss = require('postcss');
const root = path.resolve(__dirname, '../../..');
const admin = 'Sources/SwiftBot/Resources/admin/';
const primitives = /\.(?:primary-action|secondary-action|tertiary-action|mini-btn|icon-btn|field-(?:input|select|textarea)|segmented|search-field|tab-strip(?:-btn)?|filter-chip|badge|op-status-badge|ub-item(?:-main|-title)?|switch(?:-track|-knob)?|modal(?:-panel|-footer|-body)?|data-table|action-popover)\b/;
const variant = /\.[\w-]+-(?:btn|button|pill|chip|segmented|switch|toggle|badge|tabs?|input|select|choice|swatch)\b/;
const chrome = /^(?:color|background.*|border.*|box-shadow|font.*|line-height|padding.*|(?:min-|max-)?(?:width|height|inline-size|block-size)|opacity|appearance|outline.*)$/;
const inline = /\bstyle\s*=\s*(["'])(.*?)\1/gs;
const layout = /(?:^|;)\s*(?:display|position|flex[\w-]*|grid[\w-]*|gap|align-[\w-]+|justify-[\w-]+|margin[\w-]*|padding[\w-]*|(?:min-|max-)?(?:width|height)|border-radius|color|background[\w-]*|font[\w-]*)\s*:/i;
const literal = /(?:#[a-f\d]{3,8}\b|(?:rgba?|hsla?|oklch)\(|\b(?:red|green|orange|white|black)\b)/i;
const isControl = selector => primitives.test(selector) || variant.test(selector) || /\bbutton\b|\[role=['"]?switch\b/.test(selector);
const normalize = text => text.trim().replace(/\s+/g, ' ');

// Each record keeps its kind, its selector list and its declaration, so a
// rule whose list only lost members can be told apart from a new rule.
function records(file, source) {
  const found = [];
  if (!file.endsWith('.css')) {
    for (const [, , value] of source.matchAll(inline)) {
      if (layout.test(value)) found.push({ key: 'inline ' + normalize(value) });
    }
    return found;
  }
  const canonical = file === 'css/design-system.css';
  postcss.parse(source, { from: file }).walkDecls(d => {
    if (d.parent.type !== 'rule') return;
    const selector = normalize(d.parent.selector);
    const prop = d.prop.toLowerCase();
    const declaration = prop + ': ' + normalize(d.value);
    // Identical declarations in different responsive or nested scopes are not interchangeable.
    const scopes = [];
    for (let parent = d.parent.parent; parent && parent.type !== 'root'; parent = parent.parent) {
      scopes.unshift(parent.type === 'atrule' ? '@' + parent.name + ' ' + parent.params : parent.selector);
    }
    const context = scopes.map(normalize).join(' > ');
    const record = (context ? context + ' > ' : '') + selector + ' { ' + declaration + ' }';
    const add = kind => found.push({ key: kind + ' ' + record, kind, declaration, context, selectors: d.parent.selectors.map(normalize) });
    if (d.important) add('important');
    if (canonical) return;
    if (/#[-\w]+/.test(selector) && /\b(?:input|select|textarea)\b/.test(selector) && chrome.test(prop)) add('field');
    if (isControl(selector) && chrome.test(prop)) add('control');
    if (/color|background|fill|stroke|border|^--(?:status|danger|focus)/.test(prop) && literal.test(d.value)) add('colour');
    if (/^--(?:control-|panel-radius|status-|danger-|focus-color|ub-)/.test(prop)) add('token');
  });
  return found;
}

const risks = (file, source) => records(file, source).map(r => r.key);

// Removing members from a selector list adds nothing: every selector that
// remains matched the same elements with the same specificity before. Only
// top-level lists count; narrowing inside :is() can change specificity.
const narrows = (next, prev) => prev.kind === next.kind && prev.declaration === next.declaration && prev.context === next.context
  && next.selectors.length < prev.selectors.length && next.selectors.every(s => prev.selectors.includes(s));

// The shared sheet owns control values. A new control or modifier name there
// still needs review. Include shipped feature rules so relocating an existing
// switch or badge to its canonical owner does not create a spurious variant.
function controlNames(css) {
  const names = new Set();
  postcss.parse(css).walkRules(rule => {
    for (const selector of rule.selectors) {
      if (!isControl(selector)) continue;
      for (const name of selector.match(/\.[\w-]+/g) || []) names.add(name);
    }
  });
  return names;
}

function additions(file, before, after, baselineCSS = before) {
  const unmatched = records(file, before);
  const take = test => { const i = unmatched.findIndex(test); if (i < 0) return false; unmatched.splice(i, 1); return true; };
  // Exact matches first, so a narrowed copy can't consume a rule that is still there.
  const added = records(file, after).filter(r => !take(prev => prev.key === r.key));
  const changes = added.filter(r => !(r.selectors && take(prev => prev.selectors && narrows(r, prev)))).map(r => file + ' ' + r.key);
  if (file === 'css/design-system.css') {
    const shipped = controlNames(baselineCSS);
    for (const name of controlNames(after)) {
      if (!shipped.has(name)) changes.push(file + ' new control class ' + name);
    }
  }
  return changes;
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
  const guide = fs.readFileSync(path.join(root, 'Documentation/WEBUI_DESIGN.md'), 'utf8');
  for (const { match, task, peer, reason, evidence } of exceptions) {
    if (!task?.trim() || !peer?.trim() || ![task, peer, evidence].every(value => guide.includes(value)) ||
        !/^Documentation\/[\w./-]+\.(png|webp|jpe?g)$/i.test(evidence) || evidence.includes('..')) {
      throw Error('Document the user task, peer and repository screenshot in WEBUI_DESIGN.md for ' + match);
    }
    if (!match || !reason || reason.length < 30 || !evidence || !fs.existsSync(path.join(root, evidence))) throw Error('Each exception needs an exact match, task-specific reason and evidence path');
  }
  const files = fs.readdirSync(path.join(root,admin), { recursive: true })
    .filter(file => !file.startsWith('assets/') && /\.(css|html|js)$/.test(file));
  const baselineCSS = [...known].filter(file => file.startsWith(admin + 'css/') && file.endsWith('.css'))
    .map(file => git('show', base + ':' + file)).join('\n');
  for (const file of files) {
    const before = known.has(admin + file) ? git('show', base + ':' + admin + file) : '';
    const changes = additions(file, before, fs.readFileSync(path.join(root,admin,file), 'utf8'), baselineCSS);
    // The five shipped stylesheets own every layer. A new one is a new override file.
    if (file.endsWith('.css') && !known.has(admin + file)) changes.unshift(file + ' stylesheet new file');
    for (const key of changes) {
      const index = exceptions.findIndex(entry => entry.match === key);
      if (index >= 0) exceptions.splice(index, 1);
      else { console.error(key); process.exitCode = 1; }
    }
  }
}
module.exports = { additions, risks };
