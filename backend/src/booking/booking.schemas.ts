import { z } from 'zod';
import { idSchema } from '../staff/staff.schemas.js';
import { STAY_TYPES } from './booking.service.js';

// Trần kỹ thuật chống gõ nhầm và truy vấn quá nặng, không phải quy định của khách sạn.
const MAX_ROOMS = 20;
const MAX_PERIOD_MS = 366 * 24 * 3_600_000;

// Bắt buộc kèm múi giờ: "14:00" trống không sẽ bị hiểu theo giờ của máy chủ.
const instant = z.iso
  .datetime({
    offset: true,
    // Dừng ngay khi sai dạng, để bước kiểm khoảng thời gian không nhận phải chuỗi thô.
    abort: true,
    error: 'Giờ phải có dạng ISO 8601 kèm múi giờ',
  })
  .transform((value) => new Date(value));

const notTooLong = (period: { startsAt: Date; endsAt: Date }) =>
  period.endsAt.getTime() - period.startsAt.getTime() <= MAX_PERIOD_MS;
const TOO_LONG = 'Khoảng thời gian quá dài, hãy kiểm tra lại ngày';

export const availabilityQuerySchema = z
  .strictObject({ startsAt: instant, endsAt: instant })
  .refine(notTooLong, TOO_LONG);
export type AvailabilityQuery = z.infer<typeof availabilityQuerySchema>;

export const holdSchema = z.strictObject({
  channelCode: z
    .string()
    .max(32)
    .regex(/^[a-z][a-z0-9_]*$/, 'Mã kênh không hợp lệ'),
  // Số điện thoại trong biệt danh do database từ chối.
  guestNickname: z
    .string()
    .trim()
    .min(1)
    .max(50)
    .regex(/^\P{Cc}+$/u, 'Biệt danh chứa ký tự không hợp lệ')
    .optional(),
  rooms: z
    .array(
      z
        .strictObject({
          roomTypeId: idSchema,
          stayType: z.enum(STAY_TYPES),
          startsAt: instant,
          endsAt: instant,
        })
        .refine(notTooLong, TOO_LONG),
    )
    .min(1)
    .max(MAX_ROOMS),
});
export type Hold = z.infer<typeof holdSchema>;

export const moveGuestSchema = z.strictObject({ roomId: idSchema });
export type MoveGuest = z.infer<typeof moveGuestSchema>;
