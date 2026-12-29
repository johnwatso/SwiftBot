// The bundled Lucide 0.469 predates Broom. Reuse its standard SVG attributes.
// https://lucide.dev/icons/broom
/*
 * ISC License
 * Copyright (c) 2026 Lucide Icons and Contributors
 *
 * Permission to use, copy, modify, and/or distribute this software for any
 * purpose with or without fee is hereby granted, provided that the above
 * copyright notice and this permission notice appear in all copies.
 *
 * THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES
 * WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF
 * MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR
 * ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
 * WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
 * ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF
 * OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.
 */
const adminIcons = window.lucide && {
  ...lucide.icons,
  Broom: lucide.icons.Broom || ['svg', lucide.icons.Brush[1], [
    ['path', { d: 'M13.5 10.5 22 2' }],
    ['path', { d: 'M14.734 13.841a2 2 0 0 0-.314-2.42L12.58 9.58a2 2 0 0 0-2.421-.314l-7.657 4.461A1 1 0 0 0 2.3 15.3l6.403 6.403a1 1 0 0 0 1.571-.204z' }],
    ['path', { d: 'm5 18 2-2' }],
    ['path', { d: 'm7.699 10.7 5.602 5.601' }]
  ]]
};

// Feature colors shared by navigation, headers and the command palette.
const homeAppGradients = {
  overview: ['#a3aab8', '#4b5563'],
  commands: ['#8e8e93', '#3a3a3c'],
  welcome: ['#ffd60a', '#ff9f0a'],
  events: ['#60a5fa', '#2563eb'],
  automations: ['#ffcc00', '#ff6b00'],
  moderation: ['#ff6b6b', '#d70015'],
  announcer: ['#ff7ab6', '#c2185b'],
  expressions: ['#fbbf24', '#d97706'],
  botprofile: ['#b69cff', '#6a3de8'],
  gametracker: ['#7cff8a', '#1faa59'],
  patchy: ['#b69cff', '#6a3de8'],
  sweep: ['#29b6fc', '#0067eb'],
  wikibridge: ['#a3aab8', '#4b5563'],
  integrations: ['#a895ff', '#6444d5'],
  recordings: ['#ff9f7a', '#e0452b'],
  aibots: ['#d59bff', '#8e44ff'],
  analytics: ['#6ee7ff', '#2563eb'],
  rewind: ['#ffb86b', '#e8590c'],
  activity: ['#a3aab8', '#4b5563'],
  swiftmesh: ['#5eead4', '#0f766e'],
  settings: ['#c7c7cc', '#636366'],
  userprefs: ['#9ab8ff', '#4f5fd8']
};

function homeGradientStyle(view) {
  const [a, b] = homeAppGradients[view] || ['#4aa8ff', '#1f6fe0'];
  return `--app-grad: linear-gradient(145deg, ${a}, ${b});`;
}

// Get Lucide icon for SF Symbol name (best-effort mapping)
function sfSymbolToLucide(sfName) {
  const map = {
    // Actions
    'paperplane.fill': 'send',
    'list.bullet.clipboard': 'clipboard-list',
    'list.bullet.clipboard.fill': 'clipboard-list',
    'dot.radiowaves.left.and.right': 'rss',
    'envelope.fill': 'mail',
    'envelope': 'mail',
    'trash.fill': 'trash-2',
    'trash': 'trash-2',
    'face.smiling': 'smile',
    'face.smiling.inverse': 'smile-plus',
    'person.crop.circle.badge.plus': 'user-plus',
    'person.crop.circle.badge.minus': 'user-minus',
    'person.crop.circle.badge.xmark': 'user-x',
    'person.crop.circle.badge.checkmark': 'user-check',
    'clock.badge.exclamationmark': 'alarm-clock',
    'door.left.hand.open': 'log-out',
    'door.right.hand.open': 'door-open',
    'arrow.right.circle': 'arrow-right-circle',
    'plus.rectangle': 'square-plus',
    'link': 'link',
    'clock.arrow.circlepath': 'history',
    'character.textbox': 'type',
    'shuffle': 'shuffle',
    'arrowshape.turn.up.left.fill': 'reply',
    'at': 'at-sign',
    'at.badge.plus': 'at-sign',
    'at.badge.minus': 'at-sign',
    'number.circle.fill': 'hash',
    'sparkles': 'sparkles',
    'sparkles.rectangle.stack.fill': 'sparkles',
    'text.alignleft': 'align-left',
    'tag.fill': 'tag',
    'pencil': 'pencil',
    // Triggers
    'arrow.left.arrow.right.circle': 'repeat',
    'text.bubble': 'message-square',
    'text.bubble.fill': 'message-circle',
    'person.badge.plus': 'user-plus',
    'person.badge.minus': 'user-minus',
    'slash.circle': 'slash',
    'video': 'video',
    'video.fill': 'video',
    // Conditions
    'building.2': 'building-2',
    'waveform': 'audio-waveform',
    'waveform.badge.plus': 'mic',
    'waveform.badge.minus': 'mic-off',
    'text.magnifyingglass': 'search',
    'timer': 'timer',
    'number': 'hash',
    'number.square': 'hash',
    'folder': 'folder',
    'text.quote': 'quote',
    'asterisk.circle': 'asterisk',
    'envelope.badge.shield.half.filled': 'shield-alert',
    'bot': 'bot',
    'person': 'user',
    // Categories
    'bolt.fill': 'zap',
    'bolt.badge.automatic.fill': 'zap',
    'line.3.horizontal.decrease.circle': 'filter',
    'shield.fill': 'shield',
    // Recipe templates (browse list)
    'hand.wave.fill': 'hand',
    'bell.badge.fill': 'bell-ring',
    'book.pages.fill': 'book-open',
    'rectangle.and.text.magnifyingglass': 'scan-search',
    'square.grid.2x2.fill': 'layout-grid',
    'square.and.arrow.down.badge.checkmark': 'shield-check',
    'terminal.fill': 'terminal',
    'chart.line.uptrend.xyaxis': 'trending-up',
    'point.3.connected.trianglepath.dotted': 'share-2',
    // Template symbols (previously a second, shadowing copy of this function).
    'mail': 'mail',
    'speaker.wave.2.fill': 'volume-2',
    'link.badge.plus': 'link',
    'exclamationmark.bubble.fill': 'message-square-warning',
    'speaker.slash.fill': 'volume-x',
    'textformat.size.larger': 'type',
    'person.crop.square.badge.camera': 'user',
    'person.fill.xmark': 'user-x',
    'shield.lefthalf.filled': 'shield',
    'doc.text.below.ecg': 'file-text',
    'music.note': 'music',
    'arrow.left.arrow.right': 'arrow-left-right',
    'at.circle.fill': 'at-sign',
    'character.bubble.fill': 'languages',
    'exclamationmark.shield.fill': 'shield-alert',
    'flag.fill': 'flag',
    'hands.clap.fill': 'handshake',
    'key.slash.fill': 'key-round',
    'list.bullet.rectangle': 'scroll-text',
    'movieclapper.fill': 'clapperboard',
    'network': 'network',
    'party.popper.fill': 'party-popper',
    'person.2.badge.minus': 'user-minus',
    'speaker.wave.3.fill': 'volume-2',
    'star.fill': 'star',
    'trophy.fill': 'trophy',
    'scope': 'crosshair',
  };
  return map[sfName] || 'circle-help';
}
