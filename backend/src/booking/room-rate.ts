import type { StayType } from './booking.service.js';

/** Một dòng của bảng `room_type_rates`, tiền là số nguyên VND. */
export interface RoomRate {
  hourFirstHours: number;
  hourFirstVnd: number;
  hourExtraVnd: number;
  nightVnd: number;
  dayVnd: number;
}

/**
 * Biểu thức SQL trả `RoomRate` dạng JSON của hạng `rt`, NULL khi hạng chưa có giá.
 * bigint trong JSON thành số JavaScript: đúng tới 2^53, thừa cho giá phòng.
 */
export const ROOM_RATE_JSON = `(
  SELECT json_build_object(
    'hourFirstHours', rr.hour_first_hours, 'hourFirstVnd', rr.hour_first_vnd,
    'hourExtraVnd', rr.hour_extra_vnd, 'nightVnd', rr.night_vnd, 'dayVnd', rr.day_vnd)
  FROM room_type_rates rr WHERE rr.room_type_id = rt.id)`;

const HOUR_MS = 3_600_000;

/**
 * Giá tham khảo để hiện cho khách. Giữ chỗ chụp đúng số này vào
 * `bookings.quoted_price_vnd` (giá đã báo, không phải giá thật để đối soát).
 * Chỉ dùng cho app Khách (`guest-catalog.service.ts`, `guest-booking.service.ts`).
 * Không dùng cho đơn từ kênh hay lễ tân: theo ngày ở đây chỉ tính một đêm, đơn nhiều
 * đêm sẽ ra sai giá.
 * - Theo giờ: gói giờ đầu, rồi mỗi giờ thêm. App Khách chỉ gửi số giờ chẵn; giờ lẻ (nếu
 *   sau này có) tính tròn một giờ, giả định chưa chốt.
 * - Qua đêm, theo ngày: giá một đêm. App Khách chỉ cho đặt một đêm (guest-window.ts).
 * `rate` là bảng giá đã chọn cho lượt này: giá riêng theo ngày, thứ, khung giờ nằm ở
 * `effectiveRate` (rate-rule.ts). Chưa có phụ thu quá giờ, gia hạn: quầy nhập tay.
 */
export function quoteVnd(
  rate: RoomRate,
  stayType: StayType,
  startsAt: Date,
  endsAt: Date,
): number {
  if (stayType === 'night') return rate.nightVnd;
  if (stayType === 'day') return rate.dayVnd;
  const hours = Math.ceil((endsAt.getTime() - startsAt.getTime()) / HOUR_MS);
  const extra = Math.max(0, hours - rate.hourFirstHours);
  return rate.hourFirstVnd + extra * rate.hourExtraVnd;
}
