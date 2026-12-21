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

/** Biến môi trường số nguyên; thiếu thì lấy `fallback`, sai dạng thì báo lỗi. */
export function readInt(
  env: NodeJS.ProcessEnv,
  name: string,
  fallback: number,
  min: number,
  max = Number.MAX_SAFE_INTEGER,
): number {
  const raw = env[name]?.trim();
  if (!raw) return fallback;
  const value = Number(raw);
  if (!/^\d+$/.test(raw) || value < min || value > max) {
    throw new Error(`${name} phải là số nguyên từ ${min} đến ${max}`);
  }
  return value;
}

/** Trần số ngày: 10 năm, đủ xa mà không tràn phép trừ ngày trong SQL. */
export const MAX_NO_SHOW_DAYS = 3650;

/** Sai dạng thì báo lỗi lúc khởi động, không lặng lẽ dùng số mặc định. */
export function readNoShowLimit(env: NodeJS.ProcessEnv): NoShowLimit {
  return {
    count: readInt(env, 'GUEST_NO_SHOW_LIMIT', DEFAULT_NO_SHOW_LIMIT.count, 0),
    days: readInt(
      env,
      'GUEST_NO_SHOW_DAYS',
      DEFAULT_NO_SHOW_LIMIT.days,
      1,
      MAX_NO_SHOW_DAYS,
    ),
  };
}

/**
 * Đơn từ app (theo mã máy, mọi khách sạn) có lượt bị chốt không đến, giờ hẹn trong
 * `$2` ngày gần nhất. Không tính đơn đã huỷ. Lượt đã chốt rồi khách vẫn tới nhận phòng
 * thì không còn là `no_show` nên không tính. Dùng `bookings_device_idx`.
 * Quản trị hệ thống đã xoá nợ cho máy (`guest_no_show_resets`) thì chỉ đếm lượt có giờ
 * hẹn sau mốc xoá nợ. `GREATEST` bỏ qua NULL: máy chưa từng được xoá nợ thì chỉ theo
 * `$2` ngày. Giữ chỗ và bước kiểm cọc/OTP cùng dùng câu này nên cùng thấy mốc.
 */
export const NO_SHOW_COUNT = `
  SELECT count(DISTINCT b.id)::int AS n
  FROM bookings b JOIN booking_rooms br ON br.booking_id = b.id
  WHERE b.device_hash = $1 AND b.status <> 'cancelled'
    AND br.status = 'no_show'
    AND br.starts_at > GREATEST(
      clock_timestamp() - make_interval(days => $2),
      (SELECT reset_at FROM guest_no_show_resets WHERE device_hash = $1))`;

/** Không nói lý do hay số lần. `errorCode` không đổi. */
export const bookingRestricted = () =>
  new ForbiddenException({
    statusCode: 403,
    message:
      'Xin lỗi, hiện chưa đặt được phòng mới trên app. Bạn vui lòng liên hệ trực tiếp khách sạn để được hỗ trợ.',
    errorCode: 'booking_restricted',
  });
