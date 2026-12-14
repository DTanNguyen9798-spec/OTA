import { z } from 'zod';
import { BOOKING_RULE_LIMITS } from './booking-rules.js';

const rule = (name: keyof typeof BOOKING_RULE_LIMITS, message: string) => {
  const { min, max } = BOOKING_RULE_LIMITS[name];
  return z.int(message).min(min, message).max(max, message);
};

export const updateBookingRulesSchema = z
  .strictObject({
    maxHours: rule('maxHours', 'Số giờ tối đa từ 1 đến 24'),
    bookableDays: rule('bookableDays', 'Số ngày đặt trước từ 1 đến 30'),
    dayLastStartHour: rule(
      'dayLastStartHour',
      'Giờ vào trễ nhất từ 14 (14:00) đến 35 (11:00 sáng hôm sau)',
    ),
  })
  .partial()
  .refine((v) => Object.keys(v).length > 0, 'Không có gì để sửa');
export type UpdateBookingRules = z.infer<typeof updateBookingRulesSchema>;
