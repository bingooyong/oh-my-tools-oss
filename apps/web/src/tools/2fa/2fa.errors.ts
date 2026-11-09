const ERROR_MESSAGES = {
  backupFormat: 'Unsupported 2FA backup format',
  base32: 'Secret must be a valid Base32 value',
  duplicateSecret: 'Another account already uses this secret',
  imageDimensionsMismatch: 'Image dimensions do not match its file header',
  imageFormat: 'Unsupported or corrupt image file',
  imageOnly: 'Select an image file',
  imageProcess: 'Unable to process the selected image',
  imageRead: 'Unable to read the selected image',
  invalidLine: 'Invalid account data',
  invalidOtpUri: 'Invalid otpauth URI',
  labelMissing: 'TOTP account label is missing',
  migrationAlgorithmUnsupported: 'Only SHA1 Google Authenticator accounts are supported',
  migrationDataInvalid: 'Invalid Google Authenticator migration data',
  migrationDataMissing: 'Google Authenticator migration data is missing',
  migrationDigitsUnsupported: 'Only 6-digit Google Authenticator accounts are supported',
  migrationFieldUnsupported: 'Unsupported field in Google Authenticator migration payload',
  migrationLabelMissing: 'Google Authenticator account label is missing',
  migrationNoAccounts: 'Google Authenticator migration contains no accounts',
  migrationPayloadInvalid: 'Invalid Google Authenticator migration payload',
  migrationPayloadTooLarge: 'Google Authenticator migration payload is too large',
  migrationPayloadTruncated: 'Truncated Google Authenticator migration payload',
  migrationSecretMissing: 'Google Authenticator account is missing a secret',
  migrationTooManyAccounts: 'Google Authenticator migration contains too many accounts',
  migrationTypeUnsupported: 'Only TOTP Google Authenticator accounts are supported',
  migrationUriInvalid: 'Invalid Google Authenticator migration URI',
  profileUnsupported: 'Only SHA1, 6-digit, 30-second TOTP profiles are supported',
  qrDimensions: 'QR image dimensions are too large',
  qrFileSize: 'QR image must be 10 MB or smaller',
  qrNotFound: 'No QR code was found in the image',
  secretMissing: 'Missing TOTP secret',
  totpOnly: 'Only otpauth://totp/ URIs are supported',
} as const;

export type TwoFactorErrorCode = keyof typeof ERROR_MESSAGES;

export class TwoFactorError extends Error {
  constructor(public readonly code: TwoFactorErrorCode) {
    super(ERROR_MESSAGES[code]);
    this.name = 'TwoFactorError';
  }
}

export function twoFactorError(code: TwoFactorErrorCode): TwoFactorError {
  return new TwoFactorError(code);
}

export function getTwoFactorErrorCode(error: unknown): TwoFactorErrorCode | null {
  return error instanceof TwoFactorError ? error.code : null;
}
