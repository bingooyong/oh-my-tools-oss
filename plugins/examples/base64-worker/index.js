// ToolDock example Worker plugin — pure Base64 via TextEncoder/Decoder + btoa/atob polyfill pattern
function encode(text) {
  const bytes = new TextEncoder().encode(String(text ?? ''));
  let bin = '';
  for (const b of bytes) bin += String.fromCharCode(b);
  return btoa(bin);
}
function decode(b64) {
  const bin = atob(String(b64 ?? ''));
  const bytes = Uint8Array.from(bin, (c) => c.charCodeAt(0));
  return new TextDecoder().decode(bytes);
}

self.onmessage = (ev) => {
  const msg = ev.data || {};
  if (msg.protocolVersion !== 1) {
    self.postMessage({ protocolVersion: 1, type: 'error', requestId: msg.requestId || 'x', pluginId: msg.pluginId || 'base64-worker', sessionId: msg.sessionId || '', error: { code: 'protocol', message: 'bad protocol' } });
    return;
  }
  if (msg.type === 'ping') {
    self.postMessage({ protocolVersion: 1, type: 'pong', requestId: msg.requestId, pluginId: msg.pluginId, sessionId: msg.sessionId });
    return;
  }
  if (msg.type === 'invoke') {
    try {
      const args = (msg.payload && msg.payload.args) || {};
      const method = (msg.payload && msg.payload.method) || 'encode';
      let result;
      if (method === 'encode') result = encode(args.text);
      else if (method === 'decode') result = decode(args.text);
      else throw new Error('unknown method');
      self.postMessage({ protocolVersion: 1, type: 'result', requestId: msg.requestId, pluginId: msg.pluginId, sessionId: msg.sessionId, result });
    } catch (e) {
      self.postMessage({ protocolVersion: 1, type: 'error', requestId: msg.requestId, pluginId: msg.pluginId, sessionId: msg.sessionId, error: { code: 'runtime_error', message: String(e && e.message || e) } });
    }
  }
};
