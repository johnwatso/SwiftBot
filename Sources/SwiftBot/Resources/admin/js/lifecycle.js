// Feature view lifecycle manager for SwiftBot WebUI.
// Tracks per-view timers, intervals, and cleanup hooks so navigating away from a view
// cleanly disposes view-scoped resources without disrupting app-wide monitoring.

const SwiftBotLifecycle = (() => {
  const views = new Map();
  const timers = new Map(); // viewName -> Set<{ id, isInterval }>
  let activeView = null;

  function registerView(name, hooks = {}) {
    views.set(name, {
      activate: typeof hooks.activate === 'function' ? hooks.activate : null,
      deactivate: typeof hooks.deactivate === 'function' ? hooks.deactivate : null
    });
  }

  function trackTimer(viewName, id, isInterval = false) {
    if (!timers.has(viewName)) timers.set(viewName, new Set());
    const entry = { id, isInterval };
    timers.get(viewName).add(entry);
    return entry;
  }

  function setViewTimeout(viewName, fn, ms) {
    const entry = trackTimer(viewName, setTimeout(() => {
      timers.get(viewName)?.delete(entry);
      if (activeView === viewName) fn();
    }, ms), false);
    return entry;
  }

  function setViewInterval(viewName, fn, ms) {
    const id = setInterval(() => {
      if (activeView === viewName) fn();
    }, ms);
    return trackTimer(viewName, id, true);
  }

  // A shell interval survives route changes, but never an account change.
  function setAdminInterval(fn, ms) {
    return trackTimer('admin', setInterval(fn, ms), true);
  }

  function cancelViewTimer(viewName, entry) {
    if (!timers.get(viewName)?.delete(entry)) return;
    if (entry.isInterval) clearInterval(entry.id);
    else clearTimeout(entry.id);
  }

  function clearViewTimers(viewName) {
    const set = timers.get(viewName);
    if (!set) return;
    set.forEach(entry => cancelViewTimer(viewName, entry));
  }

  function deactivateView(name) {
    if (!name) return;
    clearViewTimers(name);
    const hooks = views.get(name);
    if (hooks?.deactivate) {
      try { hooks.deactivate(); } catch (err) { console.error(`[SwiftBotLifecycle] deactivate(${name})`, err); }
    }
  }

  function transitionTo(nextView) {
    if (activeView === nextView) return;
    if (activeView) {
      deactivateView(activeView);
    }
    activeView = nextView;
    if (typeof SwiftBotStore !== 'undefined') {
      SwiftBotStore.set('view', nextView);
    }
    const hooks = views.get(nextView);
    if (hooks?.activate) {
      try { hooks.activate(); } catch (err) { console.error(`[SwiftBotLifecycle] activate(${nextView})`, err); }
    }
  }

  function activeTimerCount(viewName) {
    return timers.get(viewName)?.size || 0;
  }

  return Object.freeze({
    registerView,
    setViewTimeout,
    setViewInterval,
    setAdminInterval,
    cancelViewTimer,
    clearViewTimers,
    deactivateView,
    transitionTo,
    activeTimerCount,
    getActiveView: () => activeView
  });
})();

if (typeof module !== 'undefined' && module.exports) {
  module.exports = { SwiftBotLifecycle };
}
