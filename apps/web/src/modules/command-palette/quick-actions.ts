/**
 * Alfred-style quick actions for ToolDock command palette.
 *
 * Goal: type a short keyword (e.g. `pwd`, `uuid`) and get runnable results
 * that copy to clipboard — without navigating into the full tool page.
 */

import { createToken } from '@/tools/token-generator/token-generator.service';
import { generateUuidV4Bulk } from '@/tools/uuid-generator/uuid.models';
import type { PaletteOption } from './command-palette.types';

export type QuickActionKind = 'password' | 'uuid' | 'token' | 'timestamp';

export interface QuickActionMatch {
  kind: QuickActionKind
  /** Normalized keyword that matched */
  keyword: string
}

const KEYWORD_MAP: Array<{ kind: QuickActionKind; keywords: string[] }> = [
  {
    kind: 'password',
    keywords: ['pwd', 'pass', 'password', 'passwd', '密码'],
  },
  {
    kind: 'uuid',
    keywords: ['uuid', 'guid'],
  },
  {
    kind: 'token',
    keywords: ['token', 'secret', 'apikey', 'api-key'],
  },
  {
    kind: 'timestamp',
    keywords: ['ts', 'timestamp', 'epoch', 'now', 'unix'],
  },
];

/** Alfred-pwd-gen inspired length set for multi-candidate list. */
export const PASSWORD_CANDIDATE_LENGTHS = [14, 14, 16, 18, 20, 24] as const;

export function matchQuickAction(query: string): QuickActionMatch | null {
  const q = query.trim().toLowerCase();
  if (!q) {
    return null;
  }

  // Exact keyword first (Alfred-like invocation)
  for (const entry of KEYWORD_MAP) {
    if (entry.keywords.includes(q)) {
      return { kind: entry.kind, keyword: q };
    }
  }

  // Prefix match only when short (avoid stealing normal tool search)
  if (q.length <= 6) {
    for (const entry of KEYWORD_MAP) {
      const hit = entry.keywords.find(k => k.startsWith(q) || q.startsWith(k));
      if (hit) {
        return { kind: entry.kind, keyword: hit };
      }
    }
  }

  return null;
}

export function strengthLabel(password: string): string {
  const len = password.length;
  const hasUpper = /[A-Z]/.test(password);
  const hasLower = /[a-z]/.test(password);
  const hasDigit = /\d/.test(password);
  const hasSymbol = /[^A-Za-z0-9]/.test(password);
  const variety = [hasUpper, hasLower, hasDigit, hasSymbol].filter(Boolean).length;

  if (len >= 20 && variety >= 3) {
    return 'strong';
  }
  if (len >= 16 && variety >= 3) {
    return 'good';
  }
  if (len >= 12 && variety >= 2) {
    return 'fair';
  }
  return 'weak';
}

export function generatePasswordCandidate(length: number): string {
  return createToken({
    withUppercase: true,
    withLowercase: true,
    withNumbers: true,
    withSymbols: true,
    length,
  });
}

export function generatePasswordCandidates(
  lengths: readonly number[] = PASSWORD_CANDIDATE_LENGTHS,
): string[] {
  return lengths.map(len => generatePasswordCandidate(len));
}

async function copyValue(value: string): Promise<void> {
  if (typeof navigator !== 'undefined' && navigator.clipboard?.writeText) {
    await navigator.clipboard.writeText(value);
    return;
  }
  // Legacy fallback
  const el = document.createElement('textarea');
  el.value = value;
  el.setAttribute('readonly', '');
  el.style.position = 'fixed';
  el.style.left = '-9999px';
  document.body.appendChild(el);
  el.select();
  document.execCommand('copy');
  document.body.removeChild(el);
}

function notifyCopied(value: string, label: string) {
  // Best-effort toast; palette still works if naive message is unavailable.
  try {
    // Lazy require keeps this module unit-testable in pure node/jsdom.
    // eslint-disable-next-line @typescript-eslint/no-var-requires, ts/no-require-imports
    const { createDiscreteApi } = require('naive-ui') as typeof import('naive-ui');
    const { message } = createDiscreteApi(['message']);
    const preview = value.length > 48 ? `${value.slice(0, 48)}…` : value;
    message.success(`${label} copied: ${preview}`);
  }
  catch {
    // no-op
  }
}

export async function copyAndNotify(value: string, label: string): Promise<void> {
  await copyValue(value);
  notifyCopied(value, label);
}

/**
 * Build palette options for the current prompt.
 * Returns empty when the query is not a quick-action invocation.
 */
export function buildQuickActionOptions(query: string): PaletteOption[] {
  const match = matchQuickAction(query);
  if (!match) {
    return [];
  }

  if (match.kind === 'password') {
    const candidates = generatePasswordCandidates();
    return candidates.map((pwd, index) => {
      const strength = strengthLabel(pwd);
      return {
        name: pwd,
        description: `Password · length ${pwd.length} · ${strength} · Enter to copy`,
        category: 'Quick Actions',
        keywords: ['pwd', 'password', 'pass', String(index + 1)],
        closeOnSelect: true,
        action: () => {
          void copyAndNotify(pwd, 'Password');
        },
      } satisfies PaletteOption;
    });
  }

  if (match.kind === 'uuid') {
    const uuids = generateUuidV4Bulk(5);
    return uuids.map((id, index) => ({
      name: id,
      description: `UUID v4 · #${index + 1} · Enter to copy`,
      category: 'Quick Actions',
      keywords: ['uuid', 'guid'],
      closeOnSelect: true,
      action: () => {
        void copyAndNotify(id, 'UUID');
      },
    }));
  }

  if (match.kind === 'token') {
    const tokens = [32, 48, 64].map(length =>
      createToken({
        withUppercase: true,
        withLowercase: true,
        withNumbers: true,
        withSymbols: false,
        length,
      }),
    );
    return tokens.map((token, index) => ({
      name: token,
      description: `Token · length ${token.length} · Enter to copy`,
      category: 'Quick Actions',
      keywords: ['token', 'secret', 'api'],
      closeOnSelect: true,
      action: () => {
        void copyAndNotify(token, 'Token');
      },
    }));
  }

  // timestamp
  const now = Date.now();
  const sec = Math.floor(now / 1000);
  const iso = new Date(now).toISOString();
  const values = [
    { name: String(sec), description: 'Unix timestamp (seconds) · Enter to copy' },
    { name: String(now), description: 'Unix timestamp (milliseconds) · Enter to copy' },
    { name: iso, description: 'ISO-8601 · Enter to copy' },
  ];
  return values.map(v => ({
    name: v.name,
    description: v.description,
    category: 'Quick Actions',
    keywords: ['ts', 'timestamp', 'epoch', 'now'],
    closeOnSelect: true,
    action: () => {
      void copyAndNotify(v.name, 'Timestamp');
    },
  }));
}

export const QUICK_ACTION_HINTS: PaletteOption[] = [
  {
    name: 'pwd · generate passwords',
    description: 'Alfred-style: type pwd then Enter to copy a strong password',
    category: 'Quick Actions',
    keywords: ['pwd', 'password', 'pass', 'hint'],
    closeOnSelect: false,
  },
  {
    name: 'uuid · generate UUIDs',
    description: 'Type uuid for copyable UUID v4 candidates',
    category: 'Quick Actions',
    keywords: ['uuid', 'guid', 'hint'],
    closeOnSelect: false,
  },
];
