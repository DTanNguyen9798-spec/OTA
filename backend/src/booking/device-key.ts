import { createHash } from 'node:crypto';
import {
  createParamDecorator,
  type ExecutionContext,
  UnauthorizedException,
} from '@nestjs/common';

// 32 byte viết dạng base64url, không có dấu "=".
const FORMAT = /^[A-Za-z0-9_-]{43}$/;

/** null: thiếu hoặc sai dạng. */
function readDeviceHash(context: ExecutionContext): Buffer | null {
  const { headers } = context
    .switchToHttp()
    .getRequest<{ headers: Record<string, unknown> }>();
  const key = headers['x-device-key'];
  if (typeof key !== 'string' || !FORMAT.test(key)) return null;
  return createHash('sha256').update(key).digest();
}

/**
 * Bản băm của header `x-device-key`, cách định danh khách không có tài khoản. Ai có mã
 * thì xem và huỷ được đơn, nên mã gốc dừng ở đây: không lưu, không log, không trả về.
 * Mã đủ 256 bit ngẫu nhiên nên SHA-256 là đủ, không cần muối.
 */
export const DeviceHash = createParamDecorator(
  (_: unknown, context: ExecutionContext): Buffer => {
    const hash = readDeviceHash(context);
    if (!hash) {
      throw new UnauthorizedException({
        statusCode: 401,
        message: 'Thiếu hoặc sai mã máy',
        errorCode: 'device_key_required',
      });
    }
    return hash;
  },
);

/** Như `DeviceHash` nhưng không bắt buộc: thiếu hoặc sai dạng thì null, coi như không gửi. */
export const OptionalDeviceHash = createParamDecorator(
  (_: unknown, context: ExecutionContext): Buffer | null =>
    readDeviceHash(context),
);
