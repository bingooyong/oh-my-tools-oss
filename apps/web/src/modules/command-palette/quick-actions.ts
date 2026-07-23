/**
 * Alfred-style quick actions for ToolDock command palette.
 *
 * Password syntax (aligned with alfred-pwd-gen):
 *   pwd [letters=10] [digits=3] [symbols=3]
 *
 * Enablement + password defaults come from workflows preferences
 * (Workflows settings page / localStorage).
 */

import { createToken } from '@/tools/token-generator/token-generator.service';
import { generateUuidV4Bulk } from '@/tools/uuid-generator/uuid.models';
import { shuffleString } from '@/utils/random';
import type { PaletteOption } from './command-palette.types';
import type { WorkflowId } from './workflows.registry';
import { WORKFLOW_CATALOG, getWorkflowDefinition } from './workflows.registry';
import type { WorkflowPreferencesMap } from './workflows.storage';
import {
  defaultPreferences,
  isWorkflowEnabled,
  loadWorkflowPreferences,
  passwordParamsFromPref,
} from './workflows.storage';

export type QuickActionKind = WorkflowId;

export interface PasswordComposeSpec {
  letters: number
  digits: number
  symbols: number
}

export interface QuickActionMatch {
  kind: QuickActionKind
  keyword: string
  passwordSpec?: PasswordComposeSpec
  argsText?: string
}

export const DEFAULT_PASSWORD_SPEC: PasswordComposeSpec = {
  letters: 10,
  digits: 3,
  symbols: 3,
};

export const PASSWORD_CANDIDATE_COUNT = 6;
const MAX_COMPONENT = 128;

const LETTERS = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ';
const DIGITS = '0123456789';
const SYMBOLS = '!@#$%^&*()-_=+[]{};:,.?';

function clampCount(n: number): number {
  if (!Number.isFinite(n)) return 0;
  return Math.max(0, Math.min(MAX_COMPONENT, Math.floor(n)));
}

export function normalizePasswordSpec(partial: Partial<PasswordComposeSpec> = {}, defaults: PasswordComposeSpec = DEFAULT_PASSWORD_SPEC): PasswordComposeSpec {
  return {
    letters: clampCount(partial.letters ?? defaults.letters),
    digits: clampCount(partial.digits ?? defaults.digits),
    symbols: clampCount(partial.symbols ?? defaults.symbols),
  };
}

export function totalPasswordLength(spec: PasswordComposeSpec): number {
  return spec.letters + spec.digits + spec.symbols;
}

function pickChars(alphabet: string, count: number): string {
  if (count <= 0 || alphabet.length === 0) return '';
  let out = '';
  for (let i = 0; i < count; i += 1) {
    out += alphabet[Math.floor(Math.random() * alphabet.length)]!;
  }
  return out;
}

export function generateComposedPassword(specInput: Partial<PasswordComposeSpec> = {}, defaults?: PasswordComposeSpec): string {
  const spec = normalizePasswordSpec(specInput, defaults ?? DEFAULT_PASSWORD_SPEC);
  const raw = pickChars(LETTERS, spec.letters) + pickChars(DIGITS, spec.digits) + pickChars(SYMBOLS, spec.symbols);
  if (!raw) return '';
  return shuffleString(raw);
}

export function generatePasswordCandidates(
  specInput: Partial<PasswordComposeSpec> = {},
  count = PASSWORD_CANDIDATE_COUNT,
  defaults?: PasswordComposeSpec,
): string[] {
  const n = Math.max(1, Math.min(20, Math.floor(count)));
  return Array.from({ length: n }, () => generateComposedPassword(specInput, defaults));
}

function parseNonNegativeInt(raw: string | undefined, fallback: number): number {
  if (raw == null || raw === '') return fallback;
  const n = Number.parseInt(raw, 10);
  if (Number.isNaN(n)) return fallback;
  return clampCount(n);
}

function keywordsFor(id: WorkflowId): string[] {
  return getWorkflowDefinition(id).keywords.map(k => k.toLowerCase());
}

export function parsePasswordQuery(
  query: string,
  defaults: PasswordComposeSpec = DEFAULT_PASSWORD_SPEC,
): QuickActionMatch | null {
  const trimmed = query.trim();
  if (!trimmed) return null;

  const normalized = trimmed.replace(/\s+/g, ' ');
  const parts = normalized.split(' ');
  const head = parts[0]?.toLowerCase() ?? '';

  const keyword = keywordsFor('password').find(k => k === head);
  if (!keyword) return null;

  if (parts.length === 1) {
    return {
      kind: 'password',
      keyword,
      passwordSpec: { ...defaults },
      argsText: '',
    };
  }

  const args = parts.slice(1);
  if (args.some(a => !/^\d+$/.test(a))) return null;
  if (args.length > 3) return null;

  const letters = parseNonNegativeInt(args[0], defaults.letters);
  const digits = parseNonNegativeInt(args[1], defaults.digits);
  const symbols = parseNonNegativeInt(args[2], defaults.symbols);

  return {
    kind: 'password',
    keyword,
    passwordSpec: normalizePasswordSpec({ letters, digits, symbols }, defaults),
    argsText: args.join(' '),
  };
}

function matchExactKeyword(query: string, keywords: string[]): string | null {
  const q = query.trim().toLowerCase();
  return keywords.find(k => k === q) ?? null;
}

export function matchQuickAction(
  query: string,
  prefs: WorkflowPreferencesMap = defaultPreferences(),
): QuickActionMatch | null {
  const q = query.trim();
  if (!q) return null;

  const passwordDefaults = passwordParamsFromPref(prefs.password);

  if (isWorkflowEnabled(prefs, 'password')) {
    const pwd = parsePasswordQuery(q, passwordDefaults);
    if (pwd) return pwd;
  }

  const lower = q.toLowerCase();

  if (isWorkflowEnabled(prefs, 'uuid')) {
    const uuidKw = matchExactKeyword(lower, keywordsFor('uuid'));
    if (uuidKw) return { kind: 'uuid', keyword: uuidKw };
  }

  if (isWorkflowEnabled(prefs, 'token')) {
    const tokenKw = matchExactKeyword(lower, keywordsFor('token'));
    if (tokenKw) return { kind: 'token', keyword: tokenKw };
  }

  if (isWorkflowEnabled(prefs, 'timestamp')) {
    const tsKw = matchExactKeyword(lower, keywordsFor('timestamp'));
    if (tsKw) return { kind: 'timestamp', keyword: tsKw };
  }

  // Short prefix only for bare keywords (no args)
  if (lower.length <= 4 && !lower.includes(' ')) {
    const tryPrefix = (id: WorkflowId): QuickActionMatch | null => {
      if (!isWorkflowEnabled(prefs, id)) return null;
      for (const k of keywordsFor(id)) {
        if (k.startsWith(lower)) {
          if (id === 'password') {
            return {
              kind: 'password',
              keyword: k,
              passwordSpec: { ...passwordDefaults },
              argsText: '',
            };
          }
          return { kind: id, keyword: k };
        }
      }
      return null;
    };
    return tryPrefix('uuid') || tryPrefix('token') || tryPrefix('timestamp') || tryPrefix('password');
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
  if (len >= 20 && variety >= 3) return 'strong';
  if (len >= 16 && variety >= 3) return 'good';
  if (len >= 12 && variety >= 2) return 'fair';
  return 'weak';
}

export function countComposition(password: string): PasswordComposeSpec {
  let letters = 0;
  let digits = 0;
  let symbols = 0;
  for (const ch of password) {
    if (/[A-Za-z]/.test(ch)) letters += 1;
    else if (/\d/.test(ch)) digits += 1;
    else symbols += 1;
  }
  return { letters, digits, symbols };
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

/**
 * Build palette options for the current prompt.
 */
export function buildQuickActionOptions(
  query: string,
  prefsInput?: WorkflowPreferencesMap,
): PaletteOption[] {
  const prefs = prefsInput ?? loadWorkflowPreferences();
  const match = matchQuickAction(query, prefs);
  if (!match) return [];

  if (match.kind === 'password') {
    const defaults = passwordParamsFromPref(prefs.password);
    const spec = match.passwordSpec ?? defaults;
    const total = totalPasswordLength(spec);
    const candidates = generatePasswordCandidates(spec, PASSWORD_CANDIDATE_COUNT, defaults);

    return candidates.map((pwd, index) => {
      const strength = strengthLabel(pwd);
      return {
        name: pwd,
        description: `pwd ${spec.letters} ${spec.digits} ${spec.symbols} · len ${total} · ${strength} · Enter to copy`,
        category: 'Quick Actions',
        keywords: ['pwd', 'password', 'pass', String(index + 1)],
        closeOnSelect: true,
        action: () => { void copyAndNotify(pwd, 'Password'); },
      } satisfies PaletteOption;
    });
  }

  if (match.kind === 'uuid') {
    return generateUuidV4Bulk(5).map((id, index) => ({
      name: id,
      description: `UUID v4 · #${index + 1} · Enter to copy`,
      category: 'Quick Actions',
      keywords: ['uuid', 'guid'],
      closeOnSelect: true,
      action: () => { void copyAndNotify(id, 'UUID'); },
    }));
  }

  if (match.kind === 'token') {
    return [32, 48, 64].map(length => {
      const token = createToken({
        withUppercase: true,
        withLowercase: true,
        withNumbers: true,
        withSymbols: false,
        length,
      });
      return {
        name: token,
        description: `Token · length ${token.length} · Enter to copy`,
        category: 'Quick Actions',
        keywords: ['token', 'secret', 'api'],
        closeOnSelect: true,
        action: () => { void copyAndNotify(token, 'Token'); },
      } satisfies PaletteOption;
    });
  }

  const now = Date.now();
  const sec = Math.floor(now / 1000);
  const iso = new Date(now).toISOString();
  return [
    { name: String(sec), description: 'Unix timestamp (seconds) · Enter to copy' },
    { name: String(now), description: 'Unix timestamp (milliseconds) · Enter to copy' },
    { name: iso, description: 'ISO-8601 · Enter to copy' },
  ].map(v => ({
    name: v.name,
    description: v.description,
    category: 'Quick Actions',
    keywords: ['ts', 'timestamp', 'epoch', 'now'],
    closeOnSelect: true,
    action: () => { void copyAndNotify(v.name, 'Timestamp'); },
  }));
}

/** Catalog export for settings UI convenience */
export function listBuiltinWorkflows() {
  return WORKFLOW_CATALOG;
}
