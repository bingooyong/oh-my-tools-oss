import { describe, expect, it, vi } from 'vitest';
import { createAccount } from './2fa.parser';
import {
  TWO_FACTOR_STORAGE_KEY,
  loadAccounts,
  parseAccountsJson,
  runConfirmedExport,
  saveAccounts,
  serializeAccounts,
} from './2fa.storage';
import { getTwoFactorErrorCode } from './2fa.errors';

function memoryStorage(initial?: string) {
  let value = initial ?? null;
  return {
    getItem: vi.fn(() => value),
    setItem: vi.fn((_key: string, next: string) => {
      value = next;
    }),
  };
}

describe('2FA local storage and backup', () => {
  const account = createAccount(
    { label: 'Alice', email: 'alice@example.com', issuer: 'Acme', secret: 'JBSWY3DPEHPK3PXP' },
    { idFactory: () => 'account-1', now: 123 },
  );

  it('round-trips only the versioned canonical account schema', () => {
    const storage = memoryStorage();
    saveAccounts([account], storage);

    expect(storage.setItem).toHaveBeenCalledWith(TWO_FACTOR_STORAGE_KEY, expect.stringContaining('"version":1'));
    expect(loadAccounts(storage)).toEqual({ ok: true, accounts: [account] });
  });

  it('keeps bundled ToolDock accounts in the page and ignores browser storage', () => {
    const storage = memoryStorage('{"version":1,"accounts":[]}');
    vi.stubEnv('MODE', 'tooldock-bundled');
    try {
      expect(loadAccounts(storage)).toEqual({ ok: true, accounts: [] });
      expect(saveAccounts([account], storage)).toEqual([account]);
      expect(storage.getItem).not.toHaveBeenCalled();
      expect(storage.setItem).not.toHaveBeenCalled();
    }
    finally {
      vi.unstubAllEnvs();
    }
  });

  it('returns the exact normalized state that was persisted', () => {
    const storage = memoryStorage();
    const oversized = {
      ...account,
      label: 'L'.repeat(200),
      email: `${'e'.repeat(250)}@example.com`,
    };

    const saved = saveAccounts([oversized], storage);
    const loaded = loadAccounts(storage);

    expect(loaded.ok).toBe(true);
    if (!loaded.ok) {
      throw new Error('Expected normalized accounts to reload');
    }
    expect(saved).toEqual(loaded.accounts);
    expect(saved[0].label).toHaveLength(160);
    expect(saved[0].email).toHaveLength(254);
  });

  it('reports corrupt or unsupported storage without rewriting it', () => {
    const corrupt = memoryStorage('{bad json');
    const unsupported = memoryStorage('{"version":2,"accounts":[]}');
    const nullPayload = memoryStorage('null');

    expect(loadAccounts(corrupt)).toEqual({ ok: false, accounts: [], reason: 'corrupt' });
    expect(loadAccounts(unsupported)).toEqual({ ok: false, accounts: [], reason: 'unsupported' });
    expect(loadAccounts(nullPayload)).toEqual({ ok: false, accounts: [], reason: 'invalid' });
    expect(corrupt.setItem).not.toHaveBeenCalled();
    expect(unsupported.setItem).not.toHaveBeenCalled();
  });

  it('discards credential-shaped and unknown fields during JSON import', () => {
    const imported = parseAccountsJson(
      JSON.stringify({
        version: 1,
        accounts: [
          {
            label: 'Alice',
            secret: 'JBSWY3DPEHPK3PXP',
            password: 'must-not-survive',
            emailPassword: 'also-secret',
            rawLine: 'full original line',
          },
        ],
      }),
    );

    expect(imported).toHaveLength(1);
    expect(JSON.stringify(imported)).not.toMatch(/must-not-survive|also-secret|full original line/);
  });

  it('regenerates attacker-controlled IDs during JSON import', () => {
    const imported = parseAccountsJson(
      JSON.stringify({
        version: 1,
        accounts: [
          { id: 'duplicate', label: 'Alice', secret: 'JBSWY3DPEHPK3PXP' },
          { id: 'duplicate', label: 'Bob', secret: 'MZXW6YTBOI' },
        ],
      }),
    );

    expect(imported).toHaveLength(2);
    expect(imported[0].id).not.toBe('duplicate');
    expect(imported[1].id).not.toBe('duplicate');
    expect(imported[0].id).not.toBe(imported[1].id);
  });

  it('converts malformed JSON into a fixed error without exposing source fragments', () => {
    const secret = 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ';
    let thrown: unknown;
    try {
      parseAccountsJson(`{"version":1,"accounts":[{"secret":"${secret}"}`);
    }
    catch (error) {
      thrown = error;
    }

    expect(getTwoFactorErrorCode(thrown)).toBe('backupFormat');
    expect(String(thrown)).not.toContain(secret);
  });

  it('serializes a portable backup without IDs or timestamps', () => {
    const payload = JSON.parse(serializeAccounts([account], new Date('2026-08-05T00:00:00.000Z')));
    expect(payload).toEqual({
      version: 1,
      exportedAt: '2026-08-05T00:00:00.000Z',
      accounts: [
        {
          label: 'Alice',
          email: 'alice@example.com',
          issuer: 'Acme',
          secret: 'JBSWY3DPEHPK3PXP',
        },
      ],
    });
  });

  it('does not create an export when confirmation is cancelled', () => {
    const download = vi.fn();
    expect(runConfirmedExport(false, [account], download)).toBe(false);
    expect(download).not.toHaveBeenCalled();
  });
});
