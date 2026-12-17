// Feature colors shared by navigation, headers and the command palette.
const homeAppGradients = {
  overview: ['#5ac8fa', '#007aff'],
  commands: ['#8e8e93', '#3a3a3c'],
  welcome: ['#ffd60a', '#ff9f0a'],
  events: ['#60a5fa', '#2563eb'],
  automations: ['#ffcc00', '#ff6b00'],
  moderation: ['#ff6b6b', '#d70015'],
  announcer: ['#ff7ab6', '#c2185b'],
  expressions: ['#fbbf24', '#d97706'],
  gametracker: ['#7cff8a', '#1faa59'],
  patchy: ['#b69cff', '#6a3de8'],
  sweep: ['#64d2ff', '#0a84ff'],
  wikibridge: ['#63e6be', '#0c8f73'],
  integrations: ['#54c9ed', '#3763c5'],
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
