import { z } from 'zod';
import { idSchema } from '../staff/staff.schemas.js';
import { instant } from './booking.schemas.js';

/**
 * Trần kỹ thuật chống gõ nhầm, chủ dự án chưa chốt: mốc dài tối đa 31 ngày, số phòng mở
 * bán 0 đến 1000 (lớn hơn số phòng thật thì cũng chỉ bán tới số mặc định).
 */
export const MAX_SALE_CAP_DAYS = 31;
export const MAX_SALE_CAP_ROOMS = 1000;

const ROOMS_TEXT = `Số phòng mở bán là số nguyên từ 0 đến ${MAX_SALE_CAP_ROOMS}`;

export const saleCapSchema = z
  .strictObject({
    roomTypeId: idSchema,
    startsAt: instant,
    endsAt: instant,
    rooms: z
      .int(ROOMS_TEXT)
      .min(0, ROOMS_TEXT)
      .max(MAX_SALE_CAP_ROOMS, ROOMS_TEXT),
  })
  .refine((cap) => cap.endsAt.getTime() > cap.startsAt.getTime(), {
    message: 'Mốc cuối phải sau mốc đầu',
    path: ['endsAt'],
  })
  .refine(
    (cap) =>
      cap.endsAt.getTime() - cap.startsAt.getTime() <=
      MAX_SALE_CAP_DAYS * 24 * 3_600_000,
    {
      message: `Mốc dài tối đa ${MAX_SALE_CAP_DAYS} ngày`,
      path: ['endsAt'],
    },
  );
export type SaleCapInput = z.infer<typeof saleCapSchema>;

// Hoàn tác khoá: gửi đúng giờ khoá đã nhận từ PUT, để máy chủ chắc đó là lần khoá đó.
export const undoRoomLockSchema = z.strictObject({ lockedAt: instant });
export type UndoRoomLock = z.infer<typeof undoRoomLockSchema>;
