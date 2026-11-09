import type { AccountDraft, ImportError, ImportResult, TwoFactorAccount } from './2fa.types';
import { parseGoogleAuthenticatorMigrationUri } from './2fa.migration';
import { getTwoFactorErrorCode, twoFactorError } from './2fa.errors';

const BASE32_RE = /^[A-Z2-7]+$/;
const BASE32_ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
const BASE32_PADDING_BY_REMAINDER = new Map([
  [0, 0],
  [2, 6],
  [4, 4],
  [5, 3],
  [7, 1],
]);

export function normalizeSecret(value: string): string {
  const compact = value
    .trim()
    .toUpperCase()
    .replace(/[\s-]+/g, '');
  if (!compact) {
    throw twoFactorError('secretMissing');
  }

  const match = /^([A-Z2-7]+)(=*)$/.exec(compact);
  if (!match) {
    throw twoFactorError('base32');
  }
  const [, secret, padding] = match;
  if (!BASE32_RE.test(secret)) {
    throw twoFactorError('base32');
  }

  const remainder = secret.length % 8;
  const expectedPadding = BASE32_PADDING_BY_REMAINDER.get(remainder);
  if (expectedPadding === undefined || (padding.length > 0 && padding.length !== expectedPadding)) {
    throw twoFactorError('base32');
  }

  const trailingBits = (secret.length * 5) % 8;
  const lastValue = BASE32_ALPHABET.indexOf(secret.at(-1) ?? '');
  if (trailingBits > 0 && (lastValue & ((1 << trailingBits) - 1)) !== 0) {
    throw twoFactorError('base32');
  }
  return secret;
}

export function parseOtpAuthUri(value: string): AccountDraft {
  let url: URL;
  try {
    url = new URL(value.trim());
  }
  catch {
    throw twoFactorError('invalidOtpUri');
  }

  if (url.protocol !== 'otpauth:' || url.hostname.toLowerCase() !== 'totp') {
    throw twoFactorError('totpOnly');
  }

  const algorithm = (url.searchParams.get('algorithm') ?? 'SHA1').toUpperCase();
  const digits = Number(url.searchParams.get('digits') ?? '6');
  const period = Number(url.searchParams.get('period') ?? '30');
  if (algorithm !== 'SHA1' || digits !== 6 || period !== 30) {
    throw twoFactorError('profileUnsupported');
  }

  let rawLabel: string;
  try {
    rawLabel = decodeURIComponent(url.pathname.replace(/^\//, '')).trim();
  }
  catch {
    throw twoFactorError('invalidOtpUri');
  }
  const issuer = (url.searchParams.get('issuer') ?? '').trim();
  const separator = rawLabel.indexOf(':');
  const accountLabel = separator >= 0 ? rawLabel.slice(separator + 1).trim() : rawLabel;
  const label = accountLabel || issuer;
  if (!label) {
    throw twoFactorError('labelMissing');
  }

  return {
    label,
    issuer: issuer || (separator >= 0 ? rawLabel.slice(0, separator).trim() || undefined : undefined),
    secret: normalizeSecret(url.searchParams.get('secret') ?? ''),
  };
}

export function parseOtpAuthPayload(value: string): AccountDraft[] {
  if (/^otpauth-migration:/i.test(value.trim())) {
    return parseGoogleAuthenticatorMigrationUri(value);
  }
  return [parseOtpAuthUri(value)];
}

function parseLine(line: string, lineNumber: number, labelFactory: (line: number) => string): AccountDraft {
  const trimmed = line.trim();
  if (/^otpauth:/i.test(trimmed)) {
    return parseOtpAuthUri(trimmed);
  }

  const fields = trimmed.split('|').map(field => field.trim());
  if (fields.length >= 3) {
    const label = fields[0] || labelFactory(lineNumber);
    const email = fields[3] && fields[3].includes('@') ? fields[3] : undefined;
    return {
      label,
      email,
      secret: normalizeSecret(fields[2]),
    };
  }

  return {
    label: labelFactory(lineNumber),
    secret: normalizeSecret(trimmed),
  };
}

export function createTwoFactorAccountId(): string {
  return typeof crypto !== 'undefined' && 'randomUUID' in crypto
    ? crypto.randomUUID()
    : `${Date.now().toString(36)}-${Math.random().toString(36).slice(2)}`;
}

export function createAccount(
  draft: AccountDraft,
  { idFactory = createTwoFactorAccountId, now = Date.now() }: { idFactory?: () => string; now?: number } = {},
): TwoFactorAccount {
  return {
    id: idFactory(),
    label: draft.label.trim().slice(0, 160) || 'Account',
    email: draft.email?.trim().slice(0, 254) || undefined,
    issuer: draft.issuer?.trim().slice(0, 160) || undefined,
    secret: normalizeSecret(draft.secret),
    createdAt: now,
    updatedAt: now,
  };
}

export function parseAccountLines(
  input: string,
  {
    existingSecrets = [],
    idFactory = createTwoFactorAccountId,
    labelFactory = line => `Account ${line}`,
    now = Date.now(),
  }: {
    existingSecrets?: Iterable<string>
    idFactory?: () => string
    labelFactory?: (line: number) => string
    now?: number
  } = {},
): ImportResult {
  const accounts: TwoFactorAccount[] = [];
  const errors: ImportError[] = [];
  const seen = new Set([...existingSecrets].map(secret => normalizeSecret(secret)));
  let duplicates = 0;

  input.split(/\r?\n/).forEach((line, index) => {
    const lineNumber = index + 1;
    if (!line.trim()) {
      return;
    }
    try {
      const draft = parseLine(line, lineNumber, labelFactory);
      if (seen.has(draft.secret)) {
        duplicates += 1;
        return;
      }
      seen.add(draft.secret);
      accounts.push(createAccount(draft, { idFactory, now }));
    }
    catch (error) {
      errors.push({ line: lineNumber, reason: getTwoFactorErrorCode(error) ?? 'invalidLine' });
    }
  });

  return { accounts, errors, duplicates };
}
