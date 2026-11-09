import { describe, expect, it } from 'vitest';
import { getImageDimensions } from './2fa.image';

describe('QR source image headers', () => {
  function vp8l(width: number, height: number): Uint8Array {
    const bytes = new Uint8Array(30);
    const widthBits = width - 1;
    const heightBits = height - 1;
    bytes.set(new TextEncoder().encode('RIFF'), 0);
    bytes.set(new TextEncoder().encode('WEBP'), 8);
    bytes.set(new TextEncoder().encode('VP8L'), 12);
    bytes[20] = 0x2F;
    bytes[21] = widthBits & 0xFF;
    bytes[22] = ((widthBits >> 8) & 0x3F) | ((heightBits & 0x03) << 6);
    bytes[23] = (heightBits >> 2) & 0xFF;
    bytes[24] = (heightBits >> 10) & 0x0F;
    return bytes;
  }

  it('reads PNG dimensions', () => {
    const png = new Uint8Array(24);
    png.set([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A], 0);
    png.set([0x49, 0x48, 0x44, 0x52], 12);
    new DataView(png.buffer).setUint32(16, 800);
    new DataView(png.buffer).setUint32(20, 600);
    expect(getImageDimensions(png)).toEqual({ width: 800, height: 600 });
  });

  it('reads JPEG start-of-frame dimensions after metadata', () => {
    const jpeg = new Uint8Array(27);
    jpeg.set([
      0xFF, 0xD8,
      0xFF, 0xE0, 0x00, 0x04, 0x00, 0x00,
      0xFF, 0xC0, 0x00, 0x11, 0x08, 0x02, 0x58, 0x03, 0x20, 0x03, 0x01, 0x11, 0x00,
    ]);
    expect(getImageDimensions(jpeg)).toEqual({ width: 800, height: 600 });
  });

  it('reads lossless WebP dimensions without mixing width and height bits', () => {
    expect(getImageDimensions(vp8l(800, 600))).toEqual({ width: 800, height: 600 });
    expect(getImageDimensions(vp8l(1, 16_384))).toEqual({ width: 1, height: 16_384 });
  });

  it('rejects SVG and spoofed image bytes', () => {
    expect(() => getImageDimensions(new TextEncoder().encode('<svg width="100" height="100"/>'))).toThrow(
      'Unsupported or corrupt',
    );
  });
});
