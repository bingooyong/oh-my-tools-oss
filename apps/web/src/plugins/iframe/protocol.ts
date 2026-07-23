/** Iframe plugin postMessage protocol v1 (phase 5) */

export const IFRAME_PROTOCOL_VERSION = 1 as const;

export type IframeMessageType =
  | 'ready'
  | 'invoke'
  | 'result'
  | 'error'
  | 'permission-request'
  | 'permission-result'
  | 'log';

export interface IframeEnvelope {
  protocolVersion: typeof IFRAME_PROTOCOL_VERSION
  type: IframeMessageType
  pluginId: string
  sessionId: string
  requestId: string
  payload?: unknown
  error?: { code: string, message: string }
}

const ALLOWED_TYPES = new Set<IframeMessageType>([
  'ready', 'invoke', 'result', 'error', 'permission-request', 'permission-result', 'log',
]);

export function isIframeEnvelope(msg: unknown): msg is IframeEnvelope {
  if (!msg || typeof msg !== 'object') return false;
  const m = msg as Record<string, unknown>;
  return m.protocolVersion === IFRAME_PROTOCOL_VERSION
    && typeof m.type === 'string'
    && ALLOWED_TYPES.has(m.type as IframeMessageType)
    && typeof m.pluginId === 'string'
    && typeof m.sessionId === 'string'
    && typeof m.requestId === 'string';
}

export function assertSameSession(msg: IframeEnvelope, sessionId: string, pluginId: string): boolean {
  return msg.sessionId === sessionId && msg.pluginId === pluginId;
}

/** Default sandbox flags for plugin iframes */
export const IFRAME_SANDBOX = 'allow-scripts'; // no allow-same-origin by default
