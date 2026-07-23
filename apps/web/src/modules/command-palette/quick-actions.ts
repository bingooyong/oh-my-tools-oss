/**
 * Alfred-style quick actions for ToolDock command palette.
 *
 * Password syntax (aligned with alfred-pwd-gen):
 *   pwd [letters=10] [digits=3] [symbols=3]
 * Examples:
 *   pwd
 *   pwd 12
 *   pwd 12 1 1
 */

import { createToken } from '@/tools/token-generator/token-generator.service';
import { generateUuidV4Bulk } from '@/tools/uuid-generator/uuid.models';
import { shuffleString } from '@/utils/random';
import type { PaletteOption } from './command-palette.types';

export type QuickActionKind = 'password' | 'uuid' | 'token' | 'timestamp';

export interface PasswordComposeSpec {
  letters: number
  digits: number
  symbols: number
}

export interface QuickActionMatch {
  kind: QuickActionKind
  /** Normalized keyword that matched */
  keyword: string
  /** Password composition when kind === 'password' */
  passwordSpec?: PasswordComposeSpec
  /** Original argument text after keyword (for UI) */
  argsText?: string
}

/** Alfred-pwd-gen defaults: letters=10, digits=3, symbols=3 (total 16). */
export const DEFAULT_PASSWORD_SPEC: PasswordComposeSpec = {
  letters: 10,
  digits: 3,
  symbols: 3,
};

export const PASSWORD_CANDIDATE_COUNT = 6;
const MAX_COMPONENT = 128;

const LETTERS = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ';
const DIGITS = '0123456789';
// Readable symbols close to common password generators / alfred-pwd-gen style.
const SYMBOLS = '!@#$%^&*()-_=+[]{};:,.?';

const PASSWORD_KEYWORDS = ['pwd', 'pass', 'password', 'passwd', '密码'] as const;
const UUID_KEYWORDS = ['uuid', 'guid'] as const;
const TOKEN_KEYWORDS = ['token', 'secret', 'apikey', 'api-key'] as const;
const TS_KEYWORDS = ['ts', 'timestamp', 'epoch', 'now', 'unix'] as const;

function clampCount(n: number): number {
  if (!Number.isFinite(n)) {
    return 0;
  }
  return Math.max(0, Math.min(MAX_COMPONENT, Math.floor(n)));
}

export function normalizePasswordSpec(partial: Partial<PasswordComposeSpec> = {}): PasswordComposeSpec {
  return {
    letters: clampCount(partial.letters ?? DEFAULT_PASSWORD_SPEC.letters),
    digits: clampCount(partial.digits ?? DEFAULT_PASSWORD_SPEC.digits),
    symbols: clampCount(partial.symbols ?? DEFAULT_PASSWORD_SPEC.symbols),
  };
}

export function totalPasswordLength(spec: PasswordComposeSpec): number {
  return spec.letters + spec.digits + spec.symbols;
}

function pickChars(alphabet: string, count: number): string {
  if (count <= 0 || alphabet.length === 0) {
    return '';
  }
  let out = '';
  for (let i = 0; i < count; i += 1) {
    out += alphabet[Math.floor(Math.random() * alphabet.length)]!;
  }
  return out;
}

/**
 * Generate one password with exact letter/digit/symbol counts, then shuffle.
 * Matches alfred-pwd-gen composition model.
 */
export function generateComposedPassword(specInput: Partial<PasswordComposeSpec> = {}): string {
  const spec = normalizePasswordSpec(specInput);
  const raw = pickChars(LETTERS, spec.letters)
    + pickChars(DIGITS, spec.digits)
    + pickChars(SYMBOLS, spec.symbols);
  if (!raw) {
    return '';
  }
  return shuffleString(raw);
}

export function generatePasswordCandidates(
  specInput: Partial<PasswordComposeSpec> = {},
  count = PASSWORD_CANDIDATE_COUNT,
): string[] {
  const n = Math.max(1, Math.min(20, Math.floor(count)));
  return Array.from({ length: n }, () => generateComposedPassword(specInput));
}

function parseNonNegativeInt(raw: string | undefined, fallback: number): number {
  if (raw == null || raw === '') {
    return fallback;
  }
  const n = Number.parseInt(raw, 10);
  if (Number.isNaN(n)) {
    return fallback;
  }
  return clampCount(n);
}

/**
 * Parse `pwd [letters] [digits] [symbols]`.
 * Missing trailing args fall back to alfred defaults (not zero).
 */
export function parsePasswordQuery(query: string): QuickActionMatch | null {
  const trimmed = query.trim();
  if (!trimmed) {
    return null;
  }

  // Support fullwidth spaces and collapse whitespace.
  const normalized = trimmed.replace(/\s+/g, ' ');
  const parts = normalized.split(' ');
  const head = parts[0]?.toLowerCase() ?? '';

  const keyword = PASSWORD_KEYWORDS.find(k => k === head);
  if (!keyword) {
    // Allow `pwd12` only as non-match; require space for args (alfred style).
    return null;
  }

  // Only keyword → defaults
  if (parts.length === 1) {
    return {
      kind: 'password',
      keyword,
      passwordSpec: { ...DEFAULT_PASSWORD_SPEC },
      argsText: '',
    };
  }

  // Reject non-numeric extra tokens so we don't steal tool search like "password strength"
  const args = parts.slice(1);
  if (args.some(a => !/^\d+$/.test(a))) {
    return null;
  }
  if (args.length > 3) {
    return null;
  }

  const letters = parseNonNegativeInt(args[0], DEFAULT_PASSWORD_SPEC.letters);
  const digits = parseNonNegativeInt(args[1], DEFAULT_PASSWORD_SPEC.digits);
  const symbols = parseNonNegativeInt(args[2], DEFAULT_PASSWORD_SPEC.symbols);

  return {
    kind: 'password',
    keyword,
    passwordSpec: normalizePasswordSpec({ letters, digits, symbols }),
    argsText: args.join(' '),
  };
}

function matchExactKeyword(query: string, keywords: readonly string[]): string | null {
  const q = query.trim().toLowerCase();
  return keywords.find(k => k === q) ?? null;
}

export function matchQuickAction(query: string): QuickActionMatch | null {
  const q = query.trim();
  if (!q) {
    return null;
  }

  // Password first (supports args)
  const pwd = parsePasswordQuery(q);
  if (pwd) {
    return pwd;
  }

  const lower = q.toLowerCase();

  const uuidKw = matchExactKeyword(lower, UUID_KEYWORDS);
  if (uuidKw) {
    return { kind: 'uuid', keyword: uuidKw };
  }

  const tokenKw = matchExactKeyword(lower, TOKEN_KEYWORDS);
  if (tokenKw) {
    return { kind: 'token', keyword: tokenKw };
  }

  const tsKw = matchExactKeyword(lower, TS_KEYWORDS);
  if (tsKw) {
    return { kind: 'timestamp', keyword: tsKw };
  }

  // Short prefix only for bare keywords (no args) to avoid stealing tool search.
  if (lower.length <= 4 && !lower.includes(' ')) {
    for (const k of UUID_KEYWORDS) {
      if (k.startsWith(lower)) {
        return { kind: 'uuid', keyword: k };
      }
    }
    for (const k of TOKEN_KEYWORDS) {
      if (k.startsWith(lower)) {
        return { kind: 'token', keyword: k };
      }
    }
    for (const k of TS_KEYWORDS) {
      if (k.startsWith(lower)) {
        return { kind: 'timestamp', keyword: k };
      }
    }
    for (const k of PASSWORD_KEYWORDS) {
      if (k.startsWith(lower)) {
        return {
          kind: 'password',
          keyword: k,
          passwordSpec: { ...DEFAULT_PASSWORD_SPEC },
          argsText: '',
        };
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

export function countComposition(password: string): PasswordComposeSpec {
  let letters = 0;
  let digits = 0;
  let symbols = 0;
  for (const ch of password) {
    if (/[A-Za-z]/.test(ch)) {
      letters += 1;
    }
    else if (/\d/.test(ch)) {
      digits += 1;
    }
    else {
      symbols += 1;
    }
  }
  return { letters, digits, symbols };
}

/** @deprecated kept for tests/compat — prefer generateComposedPassword */
export function generatePasswordCandidate(length: number): string {
  return createToken({
    withUppercase: true,
    withLowercase: true,
    withNumbers: true,
    withSymbols: true,
    length,
  });
}

async function copyValue(value: string): Promise<void> {
  if (typeof navigator !== 'undefined' && navigator.clipboard?.writeText) {
    await navigator.clipboard.writeText(value);
    return;
  }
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
  try {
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

function formatSpec(spec: PasswordComposeSpec): string {
  return `L${spec.letters} D${spec.digits} S${spec.symbols}`;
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
    const spec = match.passwordSpec ?? DEFAULT_PASSWORD_SPEC;
    const total = totalPasswordLength(spec);
    const candidates = generatePasswordCandidates(spec, PASSWORD_CANDIDATE_COUNT);

    return candidates.map((pwd, index) => {
      const strength = strengthLabel(pwd);
      return {
        name: pwd,
        description: `pwd ${spec.letters} ${spec.digits} ${spec.symbols} · len ${total} · ${strength} · Enter to copy`,
        category: 'Quick Actions',
        keywords: ['pwd', 'password', 'pass', formatSpec(spec), String(index + 1)],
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
    return tokens.map(token => ({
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
