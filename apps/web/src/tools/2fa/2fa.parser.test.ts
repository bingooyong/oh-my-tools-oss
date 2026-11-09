import { describe, expect, it } from 'vitest';
import { generateTOTP } from '../otp-code-generator-and-validator/otp.service';
import { normalizeSecret, parseAccountLines, parseOtpAuthUri } from './2fa.parser';

describe('2FA account parser', () => {
  it('imports pure Base32 and pipe-delimited accounts without retaining credentials', () => {
    let id = 0;
    const result = parseAccountLines(
      [
        'JBSWY3DPEHPK3PXP',
        'uid-42|super-secret-password|GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ|person@example.com|mail-password|ignored',
      ].join('\n'),
      { idFactory: () => `id-${++id}`, now: 123 },
    );

    expect(result.errors).toEqual([]);
    expect(result.accounts).toHaveLength(2);
    expect(result.accounts[0]).toMatchObject({ id: 'id-1', label: 'Account 1', secret: 'JBSWY3DPEHPK3PXP' });
    expect(result.accounts[1]).toMatchObject({
      id: 'id-2',
      label: 'uid-42',
      email: 'person@example.com',
      secret: 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ',
    });
    const canonicalJson = JSON.stringify(result.accounts);
    expect(canonicalJson).not.toContain('super-secret-password');
    expect(canonicalJson).not.toContain('mail-password');
    expect(canonicalJson).not.toContain('ignored');
  });

  it('reports invalid lines without blocking valid accounts and deduplicates secrets', () => {
    const result = parseAccountLines('INVALID!\nJBSWY3DPEHPK3PXP\njbsw y3dp ehpk 3pxp', {
      idFactory: () => 'stable-id',
    });

    expect(result.accounts).toHaveLength(1);
    expect(result.errors).toEqual([{ line: 1, reason: 'base32' }]);
    expect(result.duplicates).toBe(1);
  });

  it('deduplicates against already-saved accounts', () => {
    const result = parseAccountLines('JBSWY3DPEHPK3PXP', { existingSecrets: ['jbswy3dpehpk3pxp'] });
    expect(result.accounts).toEqual([]);
    expect(result.duplicates).toBe(1);
  });

  it('uses a caller-provided label for plain secrets', () => {
    const result = parseAccountLines('JBSWY3DPEHPK3PXP', {
      labelFactory: line => `账号 ${line}`,
    });
    expect(result.accounts[0].label).toBe('账号 1');
  });

  it('accepts canonical padded or unpadded Base32 and rejects malformed encodings', () => {
    expect(normalizeSecret('MY======')).toBe('MY');
    expect(normalizeSecret('MZXW6YTBOI')).toBe('MZXW6YTBOI');

    for (const secret of ['A', 'ABC', 'ABCDEF', 'MZ', 'MY=====', 'MY=======', 'MY=AAAA']) {
      expect(() => normalizeSecret(secret)).toThrow('valid Base32');
    }
  });

  it('parses strict otpauth TOTP URIs', () => {
    expect(parseOtpAuthUri('otpauth://totp/Acme:alice%40example.com?secret=JBSWY3DPEHPK3PXP&issuer=Acme')).toEqual({
      label: 'alice@example.com',
      issuer: 'Acme',
      secret: 'JBSWY3DPEHPK3PXP',
    });
  });

  it.each([
    'otpauth://hotp/Acme:alice?secret=JBSWY3DPEHPK3PXP',
    'otpauth://totp/Acme:alice?secret=JBSWY3DPEHPK3PXP&algorithm=SHA256',
    'otpauth://totp/Acme:alice?secret=JBSWY3DPEHPK3PXP&digits=8',
    'otpauth://totp/Acme:alice?secret=JBSWY3DPEHPK3PXP&period=60',
  ])('rejects unsupported profile %s', (uri) => {
    expect(() => parseOtpAuthUri(uri)).toThrow();
  });

  it('matches the RFC 6238 SHA1 vector at 59 seconds', () => {
    expect(generateTOTP({ key: 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ', now: 59_000 })).toBe('287082');
  });
});
