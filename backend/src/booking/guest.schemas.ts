import { z } from 'zod';
import { idSchema } from '../staff/staff.schemas.js';
import { guestNickname, instant } from './booking.schemas.js';
import { STAY_TYPES } from './booking.service.js';

// Không nhận kênh, giá hay số phòng từ app: một lần giữ là một phòng, kênh luôn là 'direct'.
export const guestHoldSchema = z.strictObject({
  hotelId: idSchema,
  roomTypeId: idSchema,
  stayType: z.enum(STAY_TYPES),
  startsAt: instant,
  endsAt: instant,
});
export type GuestHold = z.infer<typeof guestHoldSchema>;

export const guestConfirmSchema = z.strictObject({ nickname: guestNickname });
export type GuestConfirm = z.infer<typeof guestConfirmSchema>;

// Tìm phòng: cùng khung giờ như lúc giữ chỗ, để số phòng còn khớp với lần giữ ngay sau đó.
const windowFields = {
  stayType: z.enum(STAY_TYPES),
  startsAt: instant,
  endsAt: instant,
};
export const offersQuerySchema = z.strictObject(windowFields);
export type OffersQuery = z.infer<typeof offersQuerySchema>;

export const hotelSearchSchema = z.strictObject({
  areaId: idSchema,
  ...windowFields,
});
export type HotelSearch = z.infer<typeof hotelSearchSchema>;
