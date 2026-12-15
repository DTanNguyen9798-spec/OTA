import { z } from 'zod';
import { BOOKING_RULE_LIMITS } from './booking-rules.js';

type RuleName = keyof typeof BOOKING_RULE_LIMITS;

const rule = (
  name: RuleName,
  message: (limit: { min: number; max: number }) => string,
) => {
  const { min, max } = BOOKING_RULE_LIMITS[name];
  const text = message({ min, max });
  return z.int(text).min(min, text).max(max, text);
};

const clock = (hour: number) => `${String(hour % 24).padStart(2, '0')}:00`;

export const updateBookingRulesSchema = z
  .strictObject({
    maxHours: rule(
      'maxHours',
      ({ min, max }) => `Số giờ tối đa từ ${min} đến ${max}`,
    ),
    bookableDays: rule(
      'bookableDays',
      ({ min, max }) => `Số ngày đặt trước từ ${min} đến ${max}`,
    ),
    dayLastStartHour: rule(
      'dayLastStartHour',
      ({ min, max }) =>
        `Giờ vào trễ nhất từ ${min} (${clock(min)}) đến ${max} (${clock(max)} sáng hôm sau)`,
    ),
  })
  .partial()
  .refine((v) => Object.keys(v).length > 0, 'Không có gì để sửa');
export type UpdateBookingRules = z.infer<typeof updateBookingRulesSchema>;
