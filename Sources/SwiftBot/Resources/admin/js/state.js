// Controlled application state store & stale-response sequence guards for SwiftBot WebUI.
// Deliberately avoids an unrestricted mutable global object and never holds auth secrets.

const SwiftBotStore = (() => {
  const appState = {
    view: 'overview',
    connectionLost: false,
    sessionExpired: false,
    clusterMode: 'Standalone',
    ruruConfigured: false
  };

  const listeners = new Map();
  const requestSeq = new Map();

  function get(key) {
    return appState[key];
  }

  function snapshot() {
    return Object.freeze({ ...appState });
  }

  function set(key, value) {
    if (!(key in appState)) {
      throw new Error(`SwiftBotStore: unknown application state key "${key}"`);
    }
    const prev = appState[key];
    if (Object.is(prev, value)) return false;
    appState[key] = value;
    const subs = listeners.get(key);
    if (subs) {
      subs.forEach((fn) => {
        try { fn(value, prev); } catch (err) { console.error('[SwiftBotStore]', err); }
      });
    }
    return true;
  }

  function subscribe(key, fn) {
    if (!listeners.has(key)) listeners.set(key, new Set());
    listeners.get(key).add(fn);
    return () => { listeners.get(key)?.delete(fn); };
  }

  // Monotonic sequence tokens per logical channel prevent stale out-of-order
  // API responses from overwriting newer confirmed backend data.
  function nextRequestToken(channel) {
    const next = (requestSeq.get(channel) || 0) + 1;
    requestSeq.set(channel, next);
    return next;
  }

  function isLatestRequest(channel, token) {
    return requestSeq.get(channel) === token;
  }

  function resetOnLogout() {
    requestSeq.clear();
    set('connectionLost', false);
    set('sessionExpired', false);
  }

  return Object.freeze({
    get,
    snapshot,
    set,
    subscribe,
    nextRequestToken,
    isLatestRequest,
    resetOnLogout
  });
})();

if (typeof module !== 'undefined' && module.exports) {
  module.exports = { SwiftBotStore };
}
