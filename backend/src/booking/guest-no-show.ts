import { ForbiddenException } from '@nestjs/common';

/**
 * Chặn đặt ảo kiểu Go2Joy, nhưng chưa có trả trước nên chỉ khoá giữ chỗ mới: mã máy bị
 * quầy chốt không đến từ `count` đơn trở lên trong `days` ngày (theo giờ hẹn) thì không
 * giữ chỗ mới được. Số mặc định là số tự chọn, chủ dự án chưa chốt. `count` = 0 là tắt.
 */
export interface NoShowLimit {
  count: number;
  days: number;
}

export const DEFAULT_NO_SHOW_LIMIT: NoShowLimit = { count: 2, days: 90 };

function readInt(
  env: NodeJS.ProcessEnv,
  name: string,
  fallback: number,
  min: number,
): number {
  const raw = env[name]?.trim();
  if (!raw) return fallback;
  if (!/^\d+$/.test(raw) || Number(raw) < min) {
    throw new Error(`${name} phải là số nguyên từ ${min} trở lên`);
  }
  return Number(raw);
}

/** Sai dạng thì báo lỗi lúc khởi động, không lặng lẽ dùng số mặc định. */
export function readNoShowLimit(env: NodeJS.ProcessEnv): NoShowLimit {
  return {
    count: readInt(env, 'GUEST_NO_SHOW_LIMIT', DEFAULT_NO_SHOW_LIMIT.count, 0),
    days: readInt(env, 'GUEST_NO_SHOW_DAYS', DEFAULT_NO_SHOW_LIMIT.days, 1),
  };
}

/**
 * Đơn từ app (theo mã máy, mọi khách sạn) có lượt bị chốt không đến, giờ hẹn trong
 * `$2` ngày gần nhất. Không tính đơn đã huỷ. Lượt đã chốt rồi khách vẫn tới nhận phòng
 * thì không còn là `no_show` nên không tính. Dùng `bookings_device_idx`.
 */
export const NO_SHOW_COUNT = `
  SELECT count(DISTINCT b.id)::int AS n
  FROM bookings b JOIN booking_rooms br ON br.booking_id = b.id
  WHERE b.device_hash = $1 AND b.status <> 'cancelled'
    AND br.status = 'no_show'
    AND br.starts_at > clock_timestamp() - make_interval(days => $2)`;

/** Không nói lý do hay số lần. `errorCode` không đổi. */
export const bookingRestricted = () =>
  new ForbiddenException({
    statusCode: 403,
    message:
      'Xin lỗi, hiện chưa đặt được phòng mới trên app. Bạn vui lòng liên hệ trực tiếp khách sạn để được hỗ trợ.',
    errorCode: 'booking_restricted',
  });
