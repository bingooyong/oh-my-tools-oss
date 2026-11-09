import QRCode from 'qrcode';
import { describe, expect, it } from 'vitest';
import {
  MAX_QR_DECODE_DIMENSION,
  MAX_QR_DECODE_PIXELS,
  MAX_QR_FILE_BYTES,
  decodeQrFile,
  getQrDecodeSize,
  qrcodeDecoder,
} from './2fa.qr';

function renderQrPixels(value: string, scale = 6, margin = 4) {
  const qr = QRCode.create(value, { errorCorrectionLevel: 'M' });
  const moduleCount = qr.modules.size;
  const size = (moduleCount + margin * 2) * scale;
  const data = new Uint8ClampedArray(size * size * 4).fill(255);

  for (let moduleY = 0; moduleY < moduleCount; moduleY += 1) {
    for (let moduleX = 0; moduleX < moduleCount; moduleX += 1) {
      if (!qr.modules.get(moduleX, moduleY)) {
        continue;
      }
      for (let y = 0; y < scale; y += 1) {
        for (let x = 0; x < scale; x += 1) {
          const pixelX = (moduleX + margin) * scale + x;
          const pixelY = (moduleY + margin) * scale + y;
          const offset = (pixelY * size + pixelX) * 4;
          data[offset] = 0;
          data[offset + 1] = 0;
          data[offset + 2] = 0;
        }
      }
    }
  }
  return { data, size };
}

describe('QR image decoder adapter', () => {
  it('decodes a valid otpauth QR image in memory', () => {
    const uri = 'otpauth://totp/Acme:alice?secret=JBSWY3DPEHPK3PXP&issuer=Acme';
    const { data, size } = renderQrPixels(uri);
    expect(qrcodeDecoder.decode(data, size, size)).toBe(uri);
  });

  it('returns null when no QR code is present', () => {
    const blank = new Uint8ClampedArray(64 * 64 * 4).fill(255);
    expect(qrcodeDecoder.decode(blank, 64, 64)).toBeNull();
  });

  it('bounds the decode canvas while preserving image aspect ratio', () => {
    expect(getQrDecodeSize(800, 600)).toEqual({ width: 800, height: 600 });

    const scaled = getQrDecodeSize(6_000, 4_000);
    expect(scaled.width).toBeLessThanOrEqual(MAX_QR_DECODE_DIMENSION);
    expect(scaled.height).toBeLessThanOrEqual(MAX_QR_DECODE_DIMENSION);
    expect(scaled.width * scaled.height).toBeLessThanOrEqual(MAX_QR_DECODE_PIXELS);
    expect(scaled.width / scaled.height).toBeCloseTo(3 / 2, 2);
  });

  it('rejects invalid and excessive source dimensions before canvas allocation', () => {
    expect(() => getQrDecodeSize(0, 100)).toThrow('Unable to process');
    expect(() => getQrDecodeSize(20_000, 100)).toThrow('dimensions are too large');
    expect(() => getQrDecodeSize(12_000, 12_000)).toThrow('dimensions are too large');
  });

  it('rejects oversized files before attempting to decode the image', async () => {
    const file = new File([new Uint8Array(MAX_QR_FILE_BYTES + 1)], 'large.png', { type: 'image/png' });
    await expect(decodeQrFile(file)).rejects.toThrow('10 MB or smaller');
  });
});
