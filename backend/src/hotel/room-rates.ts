import { z } from 'zod';
import type { RoomRate } from '../booking/room-rate.js';

/**
 * Bảng giá thường theo hạng phòng (`room_type_rates`), khách sạn tự sửa. Cùng nghĩa với
 * `RoomRate` trong `backend/src/booking/room-rate.ts` (app Khách đọc giá từ đó).
 */
export interface RoomTypeRate {
  roomTypeId: string;
  code: string;
  name: string;
  /** Để màn khai hạng phòng của app Đối tác đọc; sửa ở `PATCH /hotel/room-types/:id`. */
  description: string;
  amenities: string[];
  /** `null` = hạng chưa có giá. */
  rate: RoomRate | null;
}

export const RATE_KEYS = [
  'hourFirstHours',
  'hourFirstVnd',
  'hourExtraVnd',
  'nightVnd',
  'dayVnd',
] as const satisfies readonly (keyof RoomRate)[];

/**
 * hourFirstHours giống CHECK của database (1 đến 24). Tiền: database chỉ chặn âm; cận
 * trên 1 tỷ VND là trần kỹ thuật để chặn gõ nhầm và giữ trong số nguyên an toàn của
 * JavaScript, chủ dự án chưa chốt mức tối đa hay bước làm tròn.
 */
export const ROOM_RATE_LIMITS = {
  hourFirstHours: { min: 1, max: 24 },
  vnd: { min: 0, max: 1_000_000_000 },
} as const;

const hours = (() => {
  const { min, max } = ROOM_RATE_LIMITS.hourFirstHours;
  const text = `Số giờ của gói giờ đầu từ ${min} đến ${max}`;
  return z.int(text).min(min, text).max(max, text);
})();

const vnd = (label: string) => {
  const { min, max } = ROOM_RATE_LIMITS.vnd;
  const text = `${label} là số nguyên VND từ ${min} đến ${max.toLocaleString('vi-VN')}`;
  return z.int(text).min(min, text).max(max, text);
};

export const rateSchema = z.strictObject({
  hourFirstHours: hours,
  hourFirstVnd: vnd('Giá gói giờ đầu'),
  hourExtraVnd: vnd('Giá mỗi giờ thêm'),
  nightVnd: vnd('Giá qua đêm'),
  dayVnd: vnd('Giá theo ngày'),
});

/**
 * Gửi đủ năm trường, thay cả dòng giá của hạng. `expected` = giá người sửa đang thấy
 * (`null` = chưa có giá); giá đã đổi thì 409 `price_changed`. App cũ không gửi thì không so.
 */
export const putRoomRateSchema = rateSchema.extend({
  expected: rateSchema.nullable().optional(),
});
export type PutRoomRate = z.infer<typeof putRoomRateSchema>;

/**
 * Query của lệnh xoá: `expected` = năm số người xoá đang thấy, theo thứ tự `RATE_KEYS`,
 * cách nhau dấu phẩy. App cũ không gửi thì không so.
 */
export const deleteRoomRateSchema = z.strictObject({
  expected: z
    .string()
    .regex(/^\d{1,10}(,\d{1,10}){4}$/, 'expected không đúng dạng')
    .optional(),
});
export type DeleteRoomRate = z.infer<typeof deleteRoomRateSchema>;

/** Đọc giá của hạng từ `room_type_rates` bí danh `rr`, NULL khi chưa có dòng. */
export const RATE_SELECT = `CASE WHEN rr.room_type_id IS NULL THEN NULL ELSE json_build_object(
  'hourFirstHours', rr.hour_first_hours, 'hourFirstVnd', rr.hour_first_vnd,
  'hourExtraVnd', rr.hour_extra_vnd, 'nightVnd', rr.night_vnd, 'dayVnd', rr.day_vnd) END`;
