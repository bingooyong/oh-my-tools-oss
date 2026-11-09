import { Decoder, Detector, binarize, grayscale } from '@nuintun/qrcode';
import { readImageDimensions } from './2fa.image';
import { twoFactorError } from './2fa.errors';

export const MAX_QR_FILE_BYTES = 10 * 1024 * 1024;
export const MAX_QR_SOURCE_DIMENSION = 8_192;
export const MAX_QR_SOURCE_PIXELS = 25_000_000;
export const MAX_QR_DECODE_DIMENSION = 2_048;
export const MAX_QR_DECODE_PIXELS = 4_000_000;

export interface QrDecoder {
  decode: (data: Uint8ClampedArray, width: number, height: number) => string | null
}

export const qrcodeDecoder: QrDecoder = {
  decode(data, width, height) {
    const imageData = { data, width, height } as ImageData;
    const detected = new Detector().detect(binarize(grayscale(imageData), width, height));
    const decoder = new Decoder();
    let current = detected.next();

    while (!current.done) {
      try {
        const content = decoder.decode(current.value.matrix).content;
        current = detected.next(true);
        return content;
      }
      catch {
        current = detected.next(false);
      }
    }
    return null;
  },
};

function loadImage(url: string): Promise<HTMLImageElement> {
  return new Promise((resolve, reject) => {
    const image = new Image();
    image.onload = () => resolve(image);
    image.onerror = () => reject(twoFactorError('imageRead'));
    image.src = url;
  });
}

export function getQrDecodeSize(width: number, height: number): { width: number; height: number } {
  if (!Number.isSafeInteger(width) || !Number.isSafeInteger(height) || width <= 0 || height <= 0) {
    throw twoFactorError('imageProcess');
  }
  if (width > MAX_QR_SOURCE_DIMENSION || height > MAX_QR_SOURCE_DIMENSION || width * height > MAX_QR_SOURCE_PIXELS) {
    throw twoFactorError('qrDimensions');
  }

  const scale = Math.min(
    1,
    MAX_QR_DECODE_DIMENSION / width,
    MAX_QR_DECODE_DIMENSION / height,
    Math.sqrt(MAX_QR_DECODE_PIXELS / (width * height)),
  );
  return {
    width: Math.max(1, Math.floor(width * scale)),
    height: Math.max(1, Math.floor(height * scale)),
  };
}

export async function decodeQrFile(file: File, decoder: QrDecoder = qrcodeDecoder): Promise<string> {
  if (!file.type.startsWith('image/')) {
    throw twoFactorError('imageOnly');
  }
  if (file.size > MAX_QR_FILE_BYTES) {
    throw twoFactorError('qrFileSize');
  }

  const headerSize = await readImageDimensions(file);
  getQrDecodeSize(headerSize.width, headerSize.height);

  const objectUrl = URL.createObjectURL(file);
  try {
    const image = await loadImage(objectUrl);
    const sourceWidth = image.naturalWidth || image.width;
    const sourceHeight = image.naturalHeight || image.height;
    const dimensionsMatch
      = (sourceWidth === headerSize.width && sourceHeight === headerSize.height)
      || (sourceWidth === headerSize.height && sourceHeight === headerSize.width);
    if (!dimensionsMatch) {
      throw twoFactorError('imageDimensionsMismatch');
    }
    const decodeSize = getQrDecodeSize(sourceWidth, sourceHeight);
    const canvas = document.createElement('canvas');
    canvas.width = decodeSize.width;
    canvas.height = decodeSize.height;
    const context = canvas.getContext('2d', { willReadFrequently: true });
    if (!context || !canvas.width || !canvas.height) {
      throw twoFactorError('imageProcess');
    }
    context.drawImage(image, 0, 0, canvas.width, canvas.height);
    const imageData = context.getImageData(0, 0, canvas.width, canvas.height);
    const decoded = decoder.decode(imageData.data, imageData.width, imageData.height);
    if (!decoded) {
      throw twoFactorError('qrNotFound');
    }
    return decoded;
  }
  finally {
    URL.revokeObjectURL(objectUrl);
  }
}
