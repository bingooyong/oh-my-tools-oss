/**
 * Built-in Alfred-style workflow catalog for ToolDock.
 * This is the product list shown on the Workflows settings page.
 */

export type WorkflowId = 'password' | 'uuid' | 'token' | 'timestamp';

export interface PasswordWorkflowParams {
  letters: number
  digits: number
  symbols: number
}

export interface WorkflowDefinition {
  id: WorkflowId
  name: string
  description: string
  /** Trigger keywords shown in UI / used by matcher */
  keywords: string[]
  /** Human syntax hint */
  syntax: string
  examples: string[]
  category: 'Generator' | 'Utility'
  /** Whether this workflow accepts numeric args */
  acceptsArgs: boolean
  defaultParams?: PasswordWorkflowParams
}

export const WORKFLOW_CATALOG: WorkflowDefinition[] = [
  {
    id: 'password',
    name: 'Password Generator',
    description:
      'Generate copyable passwords in the command palette (alfred-pwd-gen style composition).',
    keywords: ['pwd', 'pass', 'password', 'passwd', '密码'],
    syntax: 'pwd [letters=10] [digits=3] [symbols=3]',
    examples: ['pwd', 'pwd 12', 'pwd 12 1 1'],
    category: 'Generator',
    acceptsArgs: true,
    defaultParams: { letters: 10, digits: 3, symbols: 3 },
  },
  {
    id: 'uuid',
    name: 'UUID Generator',
    description: 'Generate UUID v4 candidates and copy with Enter.',
    keywords: ['uuid', 'guid'],
    syntax: 'uuid',
    examples: ['uuid', 'guid'],
    category: 'Generator',
    acceptsArgs: false,
  },
  {
    id: 'token',
    name: 'Token Generator',
    description: 'Generate API-style alphanumeric tokens of common lengths.',
    keywords: ['token', 'secret', 'apikey', 'api-key'],
    syntax: 'token',
    examples: ['token', 'secret'],
    category: 'Generator',
    acceptsArgs: false,
  },
  {
    id: 'timestamp',
    name: 'Timestamp',
    description: 'Copy Unix seconds, milliseconds, or ISO-8601 now.',
    keywords: ['ts', 'timestamp', 'epoch', 'now', 'unix'],
    syntax: 'ts',
    examples: ['ts', 'now', 'epoch'],
    category: 'Utility',
    acceptsArgs: false,
  },
];

export function getWorkflowDefinition(id: WorkflowId): WorkflowDefinition {
  const found = WORKFLOW_CATALOG.find(w => w.id === id);
  if (!found) {
    throw new Error(`Unknown workflow: ${id}`);
  }
  return found;
}
