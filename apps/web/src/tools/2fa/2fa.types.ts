import type { TwoFactorErrorCode } from './2fa.errors';

export interface TwoFactorAccount {
  id: string
  label: string
  email?: string
  issuer?: string
  secret: string
  createdAt: number
  updatedAt: number
}

export interface AccountDraft {
  label: string
  email?: string
  issuer?: string
  secret: string
}

export interface ImportError {
  line: number
  reason: TwoFactorErrorCode
}

export interface ImportResult {
  accounts: TwoFactorAccount[]
  errors: ImportError[]
  duplicates: number
}

export interface StoredAccountsPayload {
  version: 1
  accounts: TwoFactorAccount[]
}

export type AccountsLoadResult =
  | { ok: true; accounts: TwoFactorAccount[] }
  | { ok: false; accounts: []; reason: 'unavailable' | 'corrupt' | 'unsupported' | 'invalid' };

export interface ExportAccountsPayload {
  version: 1
  exportedAt: string
  accounts: AccountDraft[]
}
