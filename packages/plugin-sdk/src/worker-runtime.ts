import { createErrorResponse, isWorkerRequest, type WorkerRequest, type WorkerResponse } from './worker-protocol';

export type WorkerHandler = (payload: unknown, signal: AbortSignal) => Promise<unknown> | unknown;

export interface WorkerRuntimeOptions {
  pluginId: string
  sessionId: string
  timeoutMs?: number
  permissions?: string[]
  /** Host-side capability check before invoke */
  assertPermission?: (perm: string) => boolean
  requiredPermission?: string
}

/**
 * In-process worker-like runtime for tests and pure transforms.
 * Browser Worker wiring uses the same protocol messages.
 */
export class PluginWorkerRuntime {
  private readonly handlers = new Map<string, WorkerHandler>();
  private readonly controllers = new Map<string, AbortController>();

  constructor(private readonly options: WorkerRuntimeOptions) {}

  register(method: string, handler: WorkerHandler) {
    this.handlers.set(method, handler);
  }

  async handle(message: unknown): Promise<WorkerResponse> {
    if (!isWorkerRequest(message)) {
      return createErrorResponse(
        { requestId: 'unknown', pluginId: this.options.pluginId, sessionId: this.options.sessionId },
        'invalid_request',
        'Invalid worker request',
      );
    }
    const req = message as WorkerRequest;
    if (req.pluginId !== this.options.pluginId) {
      return createErrorResponse(req, 'plugin_mismatch', 'pluginId mismatch');
    }
    if (req.type === 'ping') {
      return {
        protocolVersion: 1,
        type: 'pong',
        requestId: req.requestId,
        pluginId: req.pluginId,
        sessionId: req.sessionId,
      };
    }
    if (req.type === 'cancel') {
      this.controllers.get(req.requestId)?.abort();
      this.controllers.delete(req.requestId);
      return {
        protocolVersion: 1,
        type: 'result',
        requestId: req.requestId,
        pluginId: req.pluginId,
        sessionId: req.sessionId,
        result: { cancelled: true },
      };
    }
    if (req.type !== 'invoke') {
      return createErrorResponse(req, 'unsupported', `Unsupported type ${req.type}`);
    }

    if (this.options.requiredPermission && this.options.assertPermission) {
      if (!this.options.assertPermission(this.options.requiredPermission)) {
        return createErrorResponse(req, 'permission_denied', `Missing ${this.options.requiredPermission}`);
      }
    }

    const payload = (req.payload ?? {}) as { method?: string, args?: unknown };
    const method = payload.method ?? 'run';
    const handler = this.handlers.get(method);
    if (!handler) {
      return createErrorResponse(req, 'unknown_method', `No handler for ${method}`);
    }

    const timeoutMs = this.options.timeoutMs ?? 5000;
    const controller = new AbortController();
    this.controllers.set(req.requestId, controller);
    const timer = setTimeout(() => controller.abort(), timeoutMs);

    try {
      const result = await Promise.race([
        Promise.resolve(handler(payload.args, controller.signal)),
        new Promise((_, reject) => {
          controller.signal.addEventListener('abort', () => reject(new Error('timeout_or_cancel')));
        }),
      ]);
      return {
        protocolVersion: 1,
        type: 'result',
        requestId: req.requestId,
        pluginId: req.pluginId,
        sessionId: req.sessionId,
        result,
      };
    } catch (e) {
      const msg = e instanceof Error ? e.message : String(e);
      const code = msg.includes('timeout') || msg.includes('abort') ? 'timeout' : 'runtime_error';
      return createErrorResponse(req, code, msg);
    } finally {
      clearTimeout(timer);
      this.controllers.delete(req.requestId);
    }
  }
}
