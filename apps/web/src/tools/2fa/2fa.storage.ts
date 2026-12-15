import { createAccount, createTwoFactorAccountId, normalizeSecret } from './2fa.parser';
import type { AccountsLoadResult, ExportAccountsPayload, StoredAccountsPayload, TwoFactorAccount } from './2fa.types';
import { twoFactorError } from './2fa.errors';

export const TWO_FACTOR_STORAGE_KEY = 'tooldock.2fa.accounts.v1';

export function usesTemporaryAccounts(): boolean {
  // Another local service can acquire the browser origin after DevPilot stops its listener.
  return import.meta.env.MODE === 'tooldock-bundled';
}

function normalizeStoredAccount(value: unknown): TwoFactorAccount | null {
  if (!value || typeof value !== 'object') {
    return null;
  }
  const account = value as Partial<TwoFactorAccount>;
  try {
    const createdAt = Number.isFinite(account.createdAt) ? Number(account.createdAt) : Date.now();
    const normalized = createAccount(
      {
        label: String(account.label ?? ''),
        email: typeof account.email === 'string' ? account.email : undefined,
        issuer: typeof account.issuer === 'string' ? account.issuer : undefined,
        secret: normalizeSecret(String(account.secret ?? '')),
      },
      {
        idFactory: () =>
          typeof account.id === 'string' && account.id.trim() ? account.id.trim() : createTwoFactorAccountId(),
        now: createdAt,
      },
    );
    normalized.updatedAt = Number.isFinite(account.updatedAt) ? Number(account.updatedAt) : createdAt;
    return normalized;
  }
  catch {
    return null;
  }
}

export function normalizeAccounts(values: unknown): TwoFactorAccount[] {
  if (!Array.isArray(values)) {
    return [];
  }
  const seen = new Set<string>();
  return values
    .map(normalizeStoredAccount)
    .filter((account): account is TwoFactorAccount => Boolean(account))
    .filter((account) => {
      if (seen.has(account.secret)) {
        return false;
      }
      seen.add(account.secret);
      return true;
    });
}

export function loadAccounts(storage?: Pick<Storage, 'getItem'>): AccountsLoadResult {
  if (usesTemporaryAccounts()) {
    return { ok: true, accounts: [] };
  }
  let raw: string | null;
  try {
    raw = (storage ?? localStorage).getItem(TWO_FACTOR_STORAGE_KEY);
  }
  catch {
    return { ok: false, accounts: [], reason: 'unavailable' };
  }
  if (!raw) {
    return { ok: true, accounts: [] };
  }

  let parsed: unknown;
  try {
    parsed = JSON.parse(raw);
  }
  catch {
    return { ok: false, accounts: [], reason: 'corrupt' };
  }
  if (!parsed || typeof parsed !== 'object') {
    return { ok: false, accounts: [], reason: 'invalid' };
  }
  const payload = parsed as Partial<StoredAccountsPayload>;
  if (payload.version !== 1) {
    return { ok: false, accounts: [], reason: 'unsupported' };
  }
  if (!Array.isArray(payload.accounts)) {
    return { ok: false, accounts: [], reason: 'invalid' };
  }

  const accounts = payload.accounts.map(normalizeStoredAccount);
  if (accounts.includes(null)) {
    return { ok: false, accounts: [], reason: 'invalid' };
  }
  const validAccounts = accounts as TwoFactorAccount[];
  if (new Set(validAccounts.map(account => account.id)).size !== validAccounts.length) {
    return { ok: false, accounts: [], reason: 'invalid' };
  }
  return { ok: true, accounts: normalizeAccounts(validAccounts) };
}

export function saveAccounts(
  accounts: TwoFactorAccount[],
  storage?: Pick<Storage, 'setItem'>,
): TwoFactorAccount[] {
  const normalized = normalizeAccounts(accounts);
  if (usesTemporaryAccounts()) {
    return normalized;
  }
  const payload: StoredAccountsPayload = { version: 1, accounts: normalized };
  const target = storage ?? localStorage;
  target.setItem(TWO_FACTOR_STORAGE_KEY, JSON.stringify(payload));
  return normalized;
}

export function serializeAccounts(accounts: TwoFactorAccount[], now = new Date()): string {
  const payload: ExportAccountsPayload = {
    version: 1,
    exportedAt: now.toISOString(),
    accounts: normalizeAccounts(accounts).map(({ label, email, issuer, secret }) => ({ label, email, issuer, secret })),
  };
  return JSON.stringify(payload, null, 2);
}

export function parseAccountsJson(value: string): TwoFactorAccount[] {
  let parsed: Partial<ExportAccountsPayload>;
  try {
    parsed = JSON.parse(value) as Partial<ExportAccountsPayload>;
  }
  catch {
    throw twoFactorError('backupFormat');
  }
  if (parsed.version !== 1 || !Array.isArray(parsed.accounts)) {
    throw twoFactorError('backupFormat');
  }
  const normalized = parsed.accounts.map(normalizeStoredAccount);
  if (normalized.includes(null)) {
    throw twoFactorError('backupFormat');
  }
  return normalizeAccounts(normalized).map(({ label, email, issuer, secret }) =>
    createAccount({ label, email, issuer, secret }),
  );
}

export function runConfirmedExport(
  confirmed: boolean,
  accounts: TwoFactorAccount[],
  download: (content: string) => void,
): boolean {
  if (!confirmed) {
    return false;
  }
  download(serializeAccounts(accounts));
  return true;
}
