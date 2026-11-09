import { describe, expect, it } from 'vitest';
import { parseGoogleAuthenticatorMigrationUri } from './2fa.migration';

function encodeVarint(value: number): number[] {
  const output: number[] = [];
  let remaining = value;
  do {
    let byte = remaining % 128;
    remaining = Math.floor(remaining / 128);
    if (remaining) {
      byte |= 0x80;
    }
    output.push(byte);
  } while (remaining);
  return output;
}

function bytesField(field: number, bytes: number[]): number[] {
  return [field * 8 + 2, ...encodeVarint(bytes.length), ...bytes];
}

function stringField(field: number, value: string): number[] {
  return bytesField(field, [...new TextEncoder().encode(value)]);
}

function varintField(field: number, value: number): number[] {
  return [field * 8, ...encodeVarint(value)];
}

function accountPayload({
  name,
  issuer,
  type = 2,
  algorithm = 1,
  digits = 1,
}: {
  name: string
  issuer: string
  type?: number
  algorithm?: number
  digits?: number
}): number[] {
  return [
    ...bytesField(1, [1, 2, 3, 4, 5]),
    ...stringField(2, name),
    ...stringField(3, issuer),
    ...varintField(4, algorithm),
    ...varintField(5, digits),
    ...varintField(6, type),
  ];
}

function migrationUri(accounts: number[][]): string {
  const payload = accounts.flatMap(account => bytesField(1, account));
  const binary = String.fromCharCode(...payload);
  return `otpauth-migration://offline?data=${encodeURIComponent(btoa(binary))}`;
}

describe('Google Authenticator migration parser', () => {
  it('imports multiple SHA1 six-digit TOTP accounts', () => {
    const accounts = parseGoogleAuthenticatorMigrationUri(
      migrationUri([
        accountPayload({ name: 'alice@example.com', issuer: 'Acme' }),
        accountPayload({ name: 'bob@example.com', issuer: 'ToolDock' }),
      ]),
    );

    expect(accounts).toEqual([
      { label: 'alice@example.com', email: 'alice@example.com', issuer: 'Acme', secret: 'AEBAGBAF' },
      { label: 'bob@example.com', email: 'bob@example.com', issuer: 'ToolDock', secret: 'AEBAGBAF' },
    ]);
  });

  it.each([
    { type: 1, algorithm: 1, digits: 1, expected: 'Only TOTP' },
    { type: 2, algorithm: 2, digits: 1, expected: 'Only SHA1' },
    { type: 2, algorithm: 1, digits: 2, expected: 'Only 6-digit' },
  ])('rejects unsupported Google Authenticator profiles', ({ expected, ...profile }) => {
    const uri = migrationUri([accountPayload({ name: 'alice', issuer: 'Acme', ...profile })]);
    expect(() => parseGoogleAuthenticatorMigrationUri(uri)).toThrow(expected);
  });

  it('rejects missing and malformed migration data', () => {
    expect(() => parseGoogleAuthenticatorMigrationUri('otpauth-migration://offline')).toThrow('data is missing');
    expect(() => parseGoogleAuthenticatorMigrationUri('otpauth-migration://offline?data=%%%')).toThrow('Invalid');
  });
});
