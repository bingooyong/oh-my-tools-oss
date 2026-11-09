import { Buffer } from 'node:buffer';
import { readFile } from 'node:fs/promises';
import { expect, test } from '@playwright/test';
import QRCode from 'qrcode';

const PASSWORD_SENTINEL = 'pw-sentinel-never-retain';
const MAIL_PASSWORD_SENTINEL = 'mail-pw-sentinel-never-retain';
const TOTP_SENTINEL = 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ';

test.describe('2FA multi-account authenticator', () => {
  test.beforeEach(async ({ page }) => {
    await page.addInitScript(() => {
      Object.defineProperty(navigator, 'clipboard', {
        configurable: true,
        value: {
          writeText(value: string) {
            (window as typeof window & { __lastCopied?: string }).__lastCopied = value;
            return Promise.resolve();
          },
        },
      });
    });
    await page.goto('/2fa');
    await page.evaluate(() => localStorage.clear());
    await page.reload();
  });

  test('imports partial batches, copies six digits, persists, and cancels plaintext export', async ({ page }) => {
    const consoleMessages: string[] = [];
    const requests: string[] = [];
    let downloadStarted = false;
    page.on('console', message => consoleMessages.push(message.text()));
    page.on('request', request => requests.push(`${request.url()} ${request.postData() ?? ''}`));
    page.on('download', () => {
      downloadStarted = true;
    });

    const batchInput = page.locator('textarea').first();
    await expect(batchInput).toHaveAttribute('autocomplete', 'off');
    await expect(batchInput).toHaveAttribute('autocapitalize', 'off');
    await expect(batchInput).toHaveAttribute('autocorrect', 'off');
    await expect(batchInput).toHaveAttribute('spellcheck', 'false');
    await batchInput.fill(
      [
        `uid-42|${PASSWORD_SENTINEL}|${TOTP_SENTINEL}|person@example.com|${MAIL_PASSWORD_SENTINEL}`,
        'INVALID!',
      ].join('\n'),
    );
    await page.getByRole('button', { name: 'Import accounts' }).click();

    await expect(page.getByText('1 imported, 1 invalid')).toBeVisible();
    await expect(page.getByText('Line 2: Secret must be a valid Base32 value')).toBeVisible();
    await expect(page.getByRole('cell', { name: /uid-42 person@example.com/ })).toBeVisible();
    await expect(page.getByText(PASSWORD_SENTINEL)).toHaveCount(0);
    await expect(page.getByText(MAIL_PASSWORD_SENTINEL)).toHaveCount(0);
    await expect(page.getByText(TOTP_SENTINEL)).toHaveCount(0);

    await page.getByRole('button', { name: 'Copy code for uid-42' }).first().click();
    const copied = await page.evaluate(() => (window as typeof window & { __lastCopied?: string }).__lastCopied);
    expect(copied).toMatch(/^\d{6}$/);

    const stored = await page.evaluate(() => localStorage.getItem('tooldock.2fa.accounts.v1'));
    expect(stored).toContain('"label":"uid-42"');
    expect(stored).not.toContain(PASSWORD_SENTINEL);
    expect(stored).not.toContain(MAIL_PASSWORD_SENTINEL);

    await page.getByRole('button', { name: 'Export JSON' }).click();
    await expect(page.getByText('Anyone with the file can generate your codes.')).toBeVisible();
    await page.getByRole('button', { name: 'Cancel' }).click();
    expect(downloadStarted).toBe(false);

    await page.reload();
    await expect(page.getByRole('cell', { name: /uid-42 person@example.com/ })).toBeVisible();
    expect(requests.join('\n')).not.toContain(PASSWORD_SENTINEL);
    expect(requests.join('\n')).not.toContain(MAIL_PASSWORD_SENTINEL);
    expect(requests.join('\n')).not.toContain(TOTP_SENTINEL);
    expect(consoleMessages.join('\n')).not.toContain(PASSWORD_SENTINEL);
    expect(consoleMessages.join('\n')).not.toContain(MAIL_PASSWORD_SENTINEL);
    expect(consoleMessages.join('\n')).not.toContain(TOTP_SENTINEL);
  });

  test('exports after confirmation, clears, restores JSON, searches, and deletes', async ({ page }) => {
    await page.locator('textarea').fill(
      [
        'alpha|password|JBSWY3DPEHPK3PXP|alpha@example.com|mail-password',
        'beta|password|MZXW6YTBOI|beta@example.com|mail-password',
      ].join('\n'),
    );
    await page.getByRole('button', { name: 'Import accounts' }).click();

    await page.getByRole('textbox', { name: 'Search accounts' }).fill('beta@example.com');
    await expect(page.locator('.desktop-table tbody tr')).toHaveCount(1);
    await expect(page.locator('.desktop-table tbody strong')).toHaveText('beta');
    await page.getByRole('textbox', { name: 'Search accounts' }).fill('');

    await page.getByRole('button', { name: 'Export JSON' }).click();
    const downloadPromise = page.waitForEvent('download');
    await page.getByRole('button', { name: 'Export plaintext JSON' }).click();
    const download = await downloadPromise;
    const downloadPath = await download.path();
    expect(downloadPath).not.toBeNull();
    const backup = await readFile(downloadPath!, 'utf8');
    const parsedBackup = JSON.parse(backup);
    expect(parsedBackup.accounts).toHaveLength(2);
    expect(backup).not.toMatch(/password|mail-password/);

    await page.getByRole('button', { name: 'Clear all' }).click();
    await page.getByRole('button', { name: 'Delete all' }).click();
    await expect(page.getByText('No 2FA accounts yet')).toBeVisible();

    await page.locator('input[type="file"][accept*="application/json"]').setInputFiles({
      name: 'backup.json',
      mimeType: 'application/json',
      buffer: Buffer.from(backup),
    });
    await expect(page.locator('.desktop-table tbody tr')).toHaveCount(2);

    await page.getByRole('button', { name: 'Delete alpha' }).first().click();
    await expect(page.locator('.desktop-table tbody tr')).toHaveCount(1);
    await expect(page.locator('.desktop-table tbody strong')).toHaveText('beta');
  });

  test('does not expose source fragments from malformed JSON', async ({ page }) => {
    const consoleMessages: string[] = [];
    const requests: string[] = [];
    page.on('console', message => consoleMessages.push(message.text()));
    page.on('request', request => requests.push(`${request.url()} ${request.postData() ?? ''}`));
    const malformed = `{"version":1,"accounts":[{"secret":"${TOTP_SENTINEL}"}`;

    await page.locator('input[type="file"][accept*="application/json"]').setInputFiles({
      name: 'malformed.json',
      mimeType: 'application/json',
      buffer: Buffer.from(malformed),
    });

    await expect(page.getByText('Unsupported 2FA backup format')).toBeVisible();
    await expect(page.getByText(TOTP_SENTINEL)).toHaveCount(0);
    expect(consoleMessages.join('\n')).not.toContain(TOTP_SENTINEL);
    expect(requests.join('\n')).not.toContain(TOTP_SENTINEL);
  });

  test('shows typed errors for non-QR, wrong-protocol, and missing-secret images', async ({ page }) => {
    const input = page.locator('input[type="file"][accept="image/*"]');
    const blankPng = Buffer.from(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      'base64',
    );
    await input.setInputFiles({ name: 'blank.png', mimeType: 'image/png', buffer: blankPng });
    await expect(page.getByRole('alert').filter({ hasText: 'No QR code was found in the image' })).toBeVisible();

    const wrongProtocol = await QRCode.toBuffer('https://example.com/not-otpauth', { type: 'png', width: 480 });
    await input.setInputFiles({ name: 'wrong-protocol.png', mimeType: 'image/png', buffer: wrongProtocol });
    await expect(page.getByRole('alert').filter({ hasText: 'Only otpauth://totp/ URIs are supported' })).toBeVisible();

    const missingSecret = await QRCode.toBuffer('otpauth://totp/ToolDock:missing?issuer=ToolDock', {
      type: 'png',
      width: 480,
    });
    await input.setInputFiles({ name: 'missing-secret.png', mimeType: 'image/png', buffer: missingSecret });
    await expect(page.getByRole('alert').filter({ hasText: 'Missing TOTP secret' })).toBeVisible();
  });

  test('imports a valid otpauth QR image entirely in the browser', async ({ page }) => {
    const uri = 'otpauth://totp/ToolDock:qa-user?secret=MZXW6YTBOI&issuer=ToolDock&algorithm=SHA1&digits=6&period=30';
    const buffer = await QRCode.toBuffer(uri, { type: 'png', width: 480 });

    await page.locator('input[type="file"][accept="image/*"]').setInputFiles({
      name: 'valid-totp.png',
      mimeType: 'image/png',
      buffer,
    });

    await expect(page.getByRole('alert').filter({ hasText: '1 account imported.' })).toBeVisible();
    await expect(page.getByRole('cell', { name: /qa-user ToolDock/ })).toBeVisible();
  });

  test('preserves unsupported saved data until the user explicitly resets it', async ({ page }) => {
    const original = '{"version":2,"accounts":[{"future":"data"}]}';
    await page.evaluate(value => localStorage.setItem('tooldock.2fa.accounts.v1', value), original);
    await page.reload();

    await expect(
      page.getByRole('alert').filter({ hasText: 'The original browser data was left unchanged.' }),
    ).toBeVisible();
    expect(await page.evaluate(() => localStorage.getItem('tooldock.2fa.accounts.v1'))).toBe(original);

    await page.getByRole('button', { name: 'Reset saved data' }).click();
    expect(await page.evaluate(() => localStorage.getItem('tooldock.2fa.accounts.v1'))).toBe(
      '{"version":1,"accounts":[]}',
    );
  });

  test('keeps masked secrets and countdowns visible on mobile', async ({ page }) => {
    await page.setViewportSize({ width: 390, height: 844 });
    await page
      .locator('textarea')
      .fill('mobile-user|password|GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ|mobile@example.com|mail-password');
    await page.getByRole('button', { name: 'Import accounts' }).click();

    const mobileRow = page.locator('.mobile-list .account-row');
    await expect(mobileRow).toBeVisible();
    await expect(mobileRow.getByText('•••• QOJQ')).toBeVisible();
    await expect(mobileRow.locator('.mobile-seconds')).toHaveText(/^\d+s$/);
  });

  test('does not commit an account when durable storage rejects the write', async ({ page }) => {
    await page.evaluate(() => {
      Storage.prototype.setItem = () => {
        throw new DOMException('Quota exceeded', 'QuotaExceededError');
      };
    });

    await page.locator('textarea').fill('JBSWY3DPEHPK3PXP');
    await page.getByRole('button', { name: 'Import accounts' }).click();

    await expect(page.getByText('Unable to save accounts in local storage').first()).toBeVisible();
    await expect(page.getByText('No 2FA accounts yet')).toBeVisible();
    expect(await page.evaluate(() => localStorage.getItem('tooldock.2fa.accounts.v1'))).toBeNull();
  });

  test('commits the same normalized edit to memory and storage', async ({ page }) => {
    await page.locator('textarea').fill('JBSWY3DPEHPK3PXP');
    await page.getByRole('button', { name: 'Import accounts' }).click();
    await page.getByRole('button', { name: 'Edit Account 1' }).first().click();

    const modal = page.locator('.edit-modal');
    const inputs = modal.locator('input');
    const secretInput = inputs.nth(2);
    await expect(secretInput).toHaveAttribute('autocomplete', 'off');
    await expect(secretInput).toHaveAttribute('autocapitalize', 'off');
    await expect(secretInput).toHaveAttribute('autocorrect', 'off');
    await expect(secretInput).toHaveAttribute('spellcheck', 'false');

    const longLabel = 'L'.repeat(200);
    const longEmail = `${'e'.repeat(250)}@example.com`;
    await inputs.nth(0).fill(longLabel);
    await inputs.nth(1).fill(longEmail);
    await modal.getByRole('button', { name: 'Save' }).click();

    const expectedLabel = longLabel.slice(0, 160);
    const expectedEmail = longEmail.slice(0, 254);
    await expect(page.locator('.desktop-table tbody strong')).toHaveText(expectedLabel);
    const stored = await page.evaluate(() => JSON.parse(localStorage.getItem('tooldock.2fa.accounts.v1') ?? '{}'));
    expect(stored.accounts[0]).toMatchObject({ label: expectedLabel, email: expectedEmail });

    await page.reload();
    await expect(page.locator('.desktop-table tbody strong')).toHaveText(expectedLabel);
    await expect(page.locator('.desktop-table tbody small')).toHaveText(expectedEmail);
  });

  test('keeps a deleted row visible when durable storage rejects the deletion', async ({ page }) => {
    await page.locator('textarea').fill('JBSWY3DPEHPK3PXP');
    await page.getByRole('button', { name: 'Import accounts' }).click();
    const stored = await page.evaluate(() => localStorage.getItem('tooldock.2fa.accounts.v1'));
    await page.evaluate(() => {
      Storage.prototype.setItem = () => {
        throw new DOMException('Quota exceeded', 'QuotaExceededError');
      };
    });

    await page.getByRole('button', { name: 'Delete Account 1' }).first().click();

    await expect(page.getByText('Unable to save accounts in local storage').first()).toBeVisible();
    await expect(page.getByRole('cell', { name: 'Account 1', exact: true })).toBeVisible();
    expect(await page.evaluate(() => localStorage.getItem('tooldock.2fa.accounts.v1'))).toBe(stored);
  });

  test('rejects oversized QR images before decoding', async ({ page }) => {
    await page.locator('input[type="file"][accept="image/*"]').setInputFiles({
      name: 'oversized.png',
      mimeType: 'image/png',
      buffer: Buffer.alloc(10 * 1024 * 1024 + 1),
    });

    await expect(page.getByRole('alert').filter({ hasText: 'QR image must be 10 MB or smaller' })).toBeVisible();
    await expect(page.getByText('No 2FA accounts yet')).toBeVisible();
  });

  test('renders hostile account labels as text', async ({ page }) => {
    const label = '<img src=x onerror="window.__labelExecuted=true">';
    await page.locator('textarea').fill(`${label}|password|JBSWY3DPEHPK3PXP|user@example.com|mail-password`);
    await page.getByRole('button', { name: 'Import accounts' }).click();

    await expect(page.locator('.desktop-table tbody strong')).toHaveText(label);
    await expect(page.locator('.desktop-table tbody img')).toHaveCount(0);
    expect(await page.evaluate(() => (window as typeof window & { __labelExecuted?: boolean }).__labelExecuted)).toBeUndefined();
  });
});
