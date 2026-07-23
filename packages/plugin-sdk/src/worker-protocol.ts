/** Host ↔ Worker message protocol v1 */

export const PROTOCOL_VERSION = 1 as const;

export type WorkerRequestType = 'invoke' | 'cancel' | 'ping';
export type WorkerResponseType = 'result' | 'error' | 'pong' | 'log';

export interface WorkerRequest {
  protocolVersion: typeof PROTOCOL_VERSION
  type: WorkerRequestType
  requestId: string
  pluginId: string
  sessionId: string
  /** Tool invoke payload — never logged by host by default */
  payload?: unknown
}

export interface WorkerResponse {
  protocolVersion: typeof PROTOCOL_VERSION
  type: WorkerResponseType
  requestId: string
  pluginId: string
  sessionId: string
  result?: unknown
  error?: { code: string, message: string }
  level?: 'info' | 'warn' | 'error'
  message?: string
}

export function isWorkerRequest(msg: unknown): msg is WorkerRequest {
  if (!msg || typeof msg !== 'object') return false;
  const m = msg as Record<string, unknown>;
  return m.protocolVersion === PROTOCOL_VERSION
    && typeof m.type === 'string'
    && typeof m.requestId === 'string'
    && typeof m.pluginId === 'string'
    && typeof m.sessionId === 'string';
}

export function createErrorResponse(
  req: Pick<WorkerRequest, 'requestId' | 'pluginId' | 'sessionId'>,
  code: string,
  message: string,
): WorkerResponse {
  return {
    protocolVersion: PROTOCOL_VERSION,
    type: 'error',
    requestId: req.requestId,
    pluginId: req.pluginId,
    sessionId: req.sessionId,
    error: { code, message },
  };
}
