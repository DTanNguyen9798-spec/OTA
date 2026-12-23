import { ConflictException } from '@nestjs/common';
import { readInt } from './guest-no-show.js';

/**
 * Chặn một máy đặt kín phòng (câu 75): mã máy đang có từ chừng này đơn đã xác nhận mà khách
 * chưa nhận phòng, tính mọi khách sạn, thì không giữ chỗ mới được. 0 là tắt. Không chặn được
 * người đổi mã máy liên tục, việc đó chờ cọc/OTP.
 */
export const DEFAULT_MAX_UPCOMING = 3;

/** Sai dạng thì báo lỗi lúc khởi động, không lặng lẽ dùng số mặc định. */
export const readMaxUpcoming = (env: NodeJS.ProcessEnv): number =>
  readInt(env, 'GUEST_MAX_UPCOMING_BOOKINGS', DEFAULT_MAX_UPCOMING, 0);

/**
 * Đơn đã xác nhận của máy còn lượt chờ nhận phòng và chưa hết giờ. Khách đã nhận phòng, bị
 * chốt không đến, đã huỷ hay đã qua giờ ra thì không tính. Dùng `bookings_device_idx`.
 */
export const UPCOMING_COUNT = `
  SELECT count(*)::int AS n FROM bookings b
  WHERE b.device_hash = $1 AND b.status = 'confirmed' AND EXISTS (
    SELECT 1 FROM booking_rooms br
    WHERE br.booking_id = b.id AND br.status = 'reserved'
      AND br.ends_at > clock_timestamp())`;

export const tooManyBookings = (count: number) =>
  new ConflictException({
    statusCode: 409,
    message: `Bạn đang có ${count} đơn chưa nhận phòng, chưa đặt thêm được. Huỷ bớt đơn không dùng hoặc đặt tiếp sau khi nhận phòng.`,
    errorCode: 'too_many_bookings',
  });
