// Shared API helpers for SwiftBot WebUI: safe JSON/text parsing, stale-response
// sequence protection, 401 session-expiry notification, and no automatic retries
// for non-idempotent mutations.

const SwiftBotAPI = (() => {
  let onUnauthorizedHandler = null;

  function setUnauthorizedHandler(fn) {
    onUnauthorizedHandler = typeof fn === 'function' ? fn : null;
  }

  async function parseResponseBody(response) {
    const text = await response.text();
    if (!text) return { payload: null, text: '' };
    try {
      return { payload: JSON.parse(text), text };
    } catch (_) {
      return { payload: null, text };
    }
  }

  // `message` is written for people; `error` is a machine code (not_found, forbidden), kept on err.code.
  function buildError(response, payload, fallbackMessage) {
    // An explicit empty fallback leaves the message empty, so `error.message || 'Could not…'` still works.
    const msg = payload?.message || (fallbackMessage ?? `Request failed (HTTP ${response.status})`);
    const err = new Error(msg);
    err.status = response.status;
    err.code = payload?.error || null;
    err.payload = payload;
    return err;
  }

  // Capture the session's callback at dispatch. A late 401 cannot expire a
  // replacement session. Only the same-origin API can signal session expiry.
  async function send(url, init, json) {
    const expire = onUnauthorizedHandler;
    const response = await fetch(url, init);
    const check = response.status === 401 && expire && isLocalAPI(url)
      && (!response.redirected || isLocalAPI(response.url));
    // Leave playlists, downloads and status-specific responses consumable.
    const { payload } = json ? await parseResponseBody(response)
      : check ? await parseResponseBody(response.clone()) : {};
    if (check && payload?.error === 'unauthorized' && expire === onUnauthorizedHandler) expire();
    return { response, payload };
  }

  function isLocalAPI(url) {
    const target = new URL(url.url || url, location.href);
    return target.origin === location.origin && target.pathname.startsWith('/api/');
  }

  async function request(url, init) {
    return (await send(url, init, false)).response;
  }

  async function getJSON(url, { channel = null, signal = undefined, timeoutMs = 0, fallbackError = 'Request failed.' } = {}) {
    const token = channel && typeof SwiftBotStore !== 'undefined'
      ? SwiftBotStore.nextRequestToken(channel)
      : null;

    // Release the deadline as soon as the response body settles, even on cancellation.
    let timer;
    if (timeoutMs > 0) {
      const deadline = new AbortController();
      signal = signal ? AbortSignal.any([signal, deadline.signal]) : deadline.signal;
      timer = setTimeout(() => deadline.abort(new DOMException('Request timed out', 'TimeoutError')), timeoutMs);
    }
    const { response, payload } = await send(url, {
      method: 'GET',
      headers: { Accept: 'application/json' },
      cache: 'no-store',
      signal
    }, true).finally(() => { if (timer !== undefined) clearTimeout(timer); });

    if (channel && token !== null && typeof SwiftBotStore !== 'undefined' && !SwiftBotStore.isLatestRequest(channel, token)) {
      const staleErr = new Error('Stale response ignored');
      staleErr.stale = true;
      throw staleErr;
    }

    if (!response.ok) {
      throw buildError(response, payload, fallbackError);
    }
    return payload;
  }

  // Never automatically retries mutations or destructive requests.
  async function postJSON(url, body = {}, { csrfToken = '', signal = undefined, keepalive = false, fallbackError = 'Could not save changes.' } = {}) {
    const headers = { 'Content-Type': 'application/json', Accept: 'application/json' };
    if (csrfToken) headers['X-Admin-CSRF'] = csrfToken;

    const { response, payload } = await send(url, {
      method: 'POST',
      headers,
      body: JSON.stringify(body),
      keepalive,
      signal
    }, true);
    if (!response.ok) {
      throw buildError(response, payload, fallbackError);
    }
    return payload;
  }

  return Object.freeze({
    setUnauthorizedHandler,
    request,
    parseResponseBody,
    getJSON,
    postJSON
  });
})();

// The server's JSON answer to a failed request: SwiftBotAPI keeps it on error.payload; other
// throwers may carry the raw body as the message.
function requestErrorBody(error) {
  if (error?.payload && typeof error.payload === 'object') return error.payload;
  try {
    const body = JSON.parse(error.message);
    return body && typeof body === 'object' ? body : null;
  } catch {
    return null;
  }
}

// The server's explanation from a failed request, or a fallback.
function requestErrorText(error, fallback = 'That didn’t work.') {
  const body = requestErrorBody(error);
  return body?.message || body?.error || fallback;
}

if (typeof module !== 'undefined' && module.exports) {
  module.exports = { SwiftBotAPI };
}
