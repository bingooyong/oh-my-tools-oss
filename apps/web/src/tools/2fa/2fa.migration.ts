import type { AccountDraft } from './2fa.types';
import { twoFactorError } from './2fa.errors';

const BASE32_ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
const MAX_PAYLOAD_BYTES = 1024 * 1024;
const MAX_ACCOUNTS = 200;

class ProtobufReader {
  private offset = 0;

  constructor(private readonly bytes: Uint8Array) {}

  get done(): boolean {
    return this.offset >= this.bytes.length;
  }

  readVarint(): number {
    let value = 0;
    let multiplier = 1;
    for (let index = 0; index < 10; index += 1) {
      const byte = this.bytes[this.offset];
      if (byte === undefined) {
        throw twoFactorError('migrationPayloadTruncated');
      }
      this.offset += 1;
      value += (byte & 0x7F) * multiplier;
      if ((byte & 0x80) === 0) {
        return value;
      }
      multiplier *= 128;
    }
    throw twoFactorError('migrationPayloadInvalid');
  }

  readBytes(): Uint8Array {
    const length = this.readVarint();
    const end = this.offset + length;
    if (!Number.isSafeInteger(length) || length < 0 || end > this.bytes.length) {
      throw twoFactorError('migrationPayloadTruncated');
    }
    const value = this.bytes.slice(this.offset, end);
    this.offset = end;
    return value;
  }

  readString(): string {
    return new TextDecoder().decode(this.readBytes());
  }

  skip(wireType: number): void {
    if (wireType === 0) {
      this.readVarint();
      return;
    }
    if (wireType === 2) {
      this.readBytes();
      return;
    }
    if (wireType === 1) {
      this.offset += 8;
    }
    else if (wireType === 5) {
      this.offset += 4;
    }
    else {
      throw twoFactorError('migrationFieldUnsupported');
    }
    if (this.offset > this.bytes.length) {
      throw twoFactorError('migrationPayloadTruncated');
    }
  }
}

function decodeBase64(value: string): Uint8Array {
  const normalized = value.replace(/ /g, '+').replace(/-/g, '+').replace(/_/g, '/');
  const padded = normalized.padEnd(Math.ceil(normalized.length / 4) * 4, '=');
  let binary: string;
  try {
    binary = atob(padded);
  }
  catch {
    throw twoFactorError('migrationDataInvalid');
  }
  if (binary.length > MAX_PAYLOAD_BYTES) {
    throw twoFactorError('migrationPayloadTooLarge');
  }
  return Uint8Array.from(binary, character => character.charCodeAt(0));
}

function bytesToBase32(bytes: Uint8Array): string {
  let bits = 0;
  let value = 0;
  let output = '';
  for (const byte of bytes) {
    value = (value << 8) | byte;
    bits += 8;
    while (bits >= 5) {
      output += BASE32_ALPHABET[(value >>> (bits - 5)) & 31];
      bits -= 5;
    }
  }
  if (bits > 0) {
    output += BASE32_ALPHABET[(value << (5 - bits)) & 31];
  }
  return output;
}

function parseOtpParameters(bytes: Uint8Array): AccountDraft {
  const reader = new ProtobufReader(bytes);
  let secret = new Uint8Array();
  let name = '';
  let issuer = '';
  let algorithm = 0;
  let digits = 0;
  let type = 0;

  while (!reader.done) {
    const tag = reader.readVarint();
    const field = Math.floor(tag / 8);
    const wireType = tag % 8;
    if (field === 1 && wireType === 2) {
      secret = reader.readBytes();
    }
    else if (field === 2 && wireType === 2) {
      name = reader.readString();
    }
    else if (field === 3 && wireType === 2) {
      issuer = reader.readString();
    }
    else if (field === 4 && wireType === 0) {
      algorithm = reader.readVarint();
    }
    else if (field === 5 && wireType === 0) {
      digits = reader.readVarint();
    }
    else if (field === 6 && wireType === 0) {
      type = reader.readVarint();
    }
    else {
      reader.skip(wireType);
    }
  }

  if (!secret.length) {
    throw twoFactorError('migrationSecretMissing');
  }
  if (algorithm !== 0 && algorithm !== 1) {
    throw twoFactorError('migrationAlgorithmUnsupported');
  }
  if (digits !== 0 && digits !== 1) {
    throw twoFactorError('migrationDigitsUnsupported');
  }
  if (type !== 2) {
    throw twoFactorError('migrationTypeUnsupported');
  }

  const label = name.trim() || issuer.trim();
  if (!label) {
    throw twoFactorError('migrationLabelMissing');
  }
  return {
    label,
    email: label.includes('@') ? label : undefined,
    issuer: issuer.trim() || undefined,
    secret: bytesToBase32(secret),
  };
}

export function parseGoogleAuthenticatorMigrationUri(value: string): AccountDraft[] {
  let url: URL;
  try {
    url = new URL(value.trim());
  }
  catch {
    throw twoFactorError('migrationUriInvalid');
  }
  if (url.protocol !== 'otpauth-migration:' || url.hostname !== 'offline') {
    throw twoFactorError('migrationUriInvalid');
  }
  const data = url.searchParams.get('data');
  if (!data) {
    throw twoFactorError('migrationDataMissing');
  }

  const reader = new ProtobufReader(decodeBase64(data));
  const accounts: AccountDraft[] = [];
  while (!reader.done) {
    const tag = reader.readVarint();
    const field = Math.floor(tag / 8);
    const wireType = tag % 8;
    if (field === 1 && wireType === 2) {
      if (accounts.length >= MAX_ACCOUNTS) {
        throw twoFactorError('migrationTooManyAccounts');
      }
      accounts.push(parseOtpParameters(reader.readBytes()));
    }
    else {
      reader.skip(wireType);
    }
  }
  if (!accounts.length) {
    throw twoFactorError('migrationNoAccounts');
  }
  return accounts;
}
