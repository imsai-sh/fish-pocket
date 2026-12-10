// Also loaded by the native log preview in JavaScriptCore, including when Node cannot start.
function createLogRedactor() {
  let pending = '', markerTail = '', overlong = false, inPEM = false, sensitiveLine = false;
  let continuedHeader = false;

  function add(part) {
    if (!part) return;
    const markers = markerTail + part;
    const begin = markers.lastIndexOf('-----BEGIN ');
    const end = markers.lastIndexOf('-----END ');
    if (begin >= 0 || end >= 0) {
      sensitiveLine = true;
      inPEM = begin > end;
    }
    markerTail = markers.slice(-10);
    if (pending.length + part.length > 65536) overlong = true;
    pending = overlong ? '' : pending + part;
  }

  function line() {
    const value = pending;
    const body = value.replace(/^\d\d:\d\d:\d\d\.\d{3} /, '');
    const folded = continuedHeader && /^[ \t]/.test(body);
    continuedHeader = folded || /^(?:proxy-authorization|authorization|set-cookie|cookie)\s*:/i.test(body);
    const masked = sensitiveLine || overlong || folded ? '…' : value
      .replace(/(\b(?:proxy-authorization|authorization|set-cookie|cookie)["']?\s*[:=]\s*).*/gi, '$1…')
      .replace(/(\b(?:token|access_token|refresh_token|api[_-]?key)["']?\s*[:=]\s*["']?)[^\s&#,"';}]+/gi, '$1…')
      .replace(/\b(?:sk-|ghp_|github_pat_)[a-z0-9._-]+/gi, '…')
      .replace(/([a-z][a-z\d+.-]*:\/\/)[^\s/?#@]+@/gi, '$1…@');
    pending = markerTail = '';
    overlong = false;
    sensitiveLine = inPEM;
    return masked;
  }

  return {
    write(text) {
      let from = 0;
      const lines = [];
      for (let nl = text.indexOf('\n'); nl !== -1; nl = text.indexOf('\n', from)) {
        add(text.slice(from, nl));
        lines.push(line(), '\n');
        from = nl + 1;
      }
      add(text.slice(from));
      return lines.join('');
    },
    finish() { return pending || overlong ? line() : ''; },
  };
}

if (typeof module !== 'undefined') module.exports = { createLogRedactor };
