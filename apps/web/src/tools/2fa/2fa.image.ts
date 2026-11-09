import { twoFactorError } from './2fa.errors';

export interface ImageDimensions {
  width: number
  height: number
}

function ascii(bytes: Uint8Array, offset: number, length: number): string {
  return String.fromCharCode(...bytes.subarray(offset, offset + length));
}

function uint16(bytes: Uint8Array, offset: number, littleEndian = false): number {
  return littleEndian
    ? bytes[offset] | (bytes[offset + 1] << 8)
    : (bytes[offset] << 8) | bytes[offset + 1];
}

function uint24le(bytes: Uint8Array, offset: number): number {
  return bytes[offset] | (bytes[offset + 1] << 8) | (bytes[offset + 2] << 16);
}

function uint32(bytes: Uint8Array, offset: number, littleEndian = false): number {
  return new DataView(bytes.buffer, bytes.byteOffset + offset, 4).getUint32(0, littleEndian);
}

function jpegDimensions(bytes: Uint8Array): ImageDimensions | null {
  if (bytes[0] !== 0xFF || bytes[1] !== 0xD8) {
    return null;
  }
  const startOfFrameMarkers = new Set([0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7, 0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF]);
  let offset = 2;
  while (offset + 8 < bytes.length) {
    if (bytes[offset] !== 0xFF) {
      offset += 1;
      continue;
    }
    while (bytes[offset] === 0xFF) {
      offset += 1;
    }
    const marker = bytes[offset++];
    if (marker === 0xD9 || marker === 0xDA) {
      break;
    }
    if (marker === 0x01 || (marker >= 0xD0 && marker <= 0xD8)) {
      continue;
    }
    if (offset + 2 > bytes.length) {
      break;
    }
    const length = uint16(bytes, offset);
    if (length < 2 || offset + length > bytes.length) {
      break;
    }
    if (startOfFrameMarkers.has(marker) && length >= 7) {
      return { width: uint16(bytes, offset + 5), height: uint16(bytes, offset + 3) };
    }
    offset += length;
  }
  return null;
}

function webpDimensions(bytes: Uint8Array): ImageDimensions | null {
  if (bytes.length < 30 || ascii(bytes, 0, 4) !== 'RIFF' || ascii(bytes, 8, 4) !== 'WEBP') {
    return null;
  }
  const chunk = ascii(bytes, 12, 4);
  if (chunk === 'VP8X') {
    return { width: uint24le(bytes, 24) + 1, height: uint24le(bytes, 27) + 1 };
  }
  if (chunk === 'VP8L' && bytes[20] === 0x2F && bytes.length >= 25) {
    return {
      width: 1 + (((bytes[22] & 0x3F) << 8) | bytes[21]),
      height: 1 + ((bytes[22] >> 6) | (bytes[23] << 2) | ((bytes[24] & 0x0F) << 10)),
    };
  }
  if (chunk === 'VP8 ' && bytes[23] === 0x9D && bytes[24] === 0x01 && bytes[25] === 0x2A) {
    return { width: uint16(bytes, 26, true) & 0x3FFF, height: uint16(bytes, 28, true) & 0x3FFF };
  }
  return null;
}

export function getImageDimensions(bytes: Uint8Array): ImageDimensions {
  if (
    bytes.length >= 24
    && bytes[0] === 0x89
    && bytes[1] === 0x50
    && bytes[2] === 0x4E
    && bytes[3] === 0x47
    && bytes[4] === 0x0D
    && bytes[5] === 0x0A
    && bytes[6] === 0x1A
    && bytes[7] === 0x0A
    && ascii(bytes, 12, 4) === 'IHDR'
  ) {
    return { width: uint32(bytes, 16), height: uint32(bytes, 20) };
  }
  if (bytes.length >= 10 && (ascii(bytes, 0, 6) === 'GIF87a' || ascii(bytes, 0, 6) === 'GIF89a')) {
    return { width: uint16(bytes, 6, true), height: uint16(bytes, 8, true) };
  }
  if (bytes.length >= 26 && ascii(bytes, 0, 2) === 'BM') {
    const view = new DataView(bytes.buffer, bytes.byteOffset);
    return { width: Math.abs(view.getInt32(18, true)), height: Math.abs(view.getInt32(22, true)) };
  }

  const dimensions = jpegDimensions(bytes) ?? webpDimensions(bytes);
  if (!dimensions?.width || !dimensions.height) {
    throw twoFactorError('imageFormat');
  }
  return dimensions;
}

export async function readImageDimensions(file: File): Promise<ImageDimensions> {
  return getImageDimensions(new Uint8Array(await file.arrayBuffer()));
}
