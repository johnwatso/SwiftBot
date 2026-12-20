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
