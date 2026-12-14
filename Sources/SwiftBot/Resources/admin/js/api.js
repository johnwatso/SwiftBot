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

  async function getJSON(url, { channel = null, signal = undefined, fallbackError = 'Request failed.' } = {}) {
    const token = channel && typeof SwiftBotStore !== 'undefined'
      ? SwiftBotStore.nextRequestToken(channel)
      : null;

    const response = await fetch(url, {
      method: 'GET',
      headers: { Accept: 'application/json' },
      cache: 'no-store',
      signal
    });

    if (response.status === 401 && onUnauthorizedHandler) {
      onUnauthorizedHandler();
    }

    const { payload } = await parseResponseBody(response);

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
  async function postJSON(url, body = {}, { csrfToken = '', signal = undefined, fallbackError = 'Could not save changes.' } = {}) {
    const headers = { 'Content-Type': 'application/json', Accept: 'application/json' };
    if (csrfToken) headers['X-Admin-CSRF'] = csrfToken;

    const response = await fetch(url, {
      method: 'POST',
      headers,
      body: JSON.stringify(body),
      signal
    });

    if (response.status === 401 && onUnauthorizedHandler) {
      onUnauthorizedHandler();
    }

    const { payload } = await parseResponseBody(response);
    if (!response.ok) {
      throw buildError(response, payload, fallbackError);
    }
    return payload;
  }

  return Object.freeze({
    setUnauthorizedHandler,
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
