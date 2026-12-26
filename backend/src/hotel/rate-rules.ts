import { z } from 'zod';
import type { RateRuleCondition } from '../booking/rate-rule.js';
import type { RoomRate } from '../booking/room-rate.js';
import { idSchema } from '../staff/staff.schemas.js';
import { RATE_KEYS, rateSchema } from './room-rates.js';

/**
 * Giá riêng theo ngày, thứ, khung giờ (`room_rate_rules`), đè lên giá thường của hạng. Cách
 * chọn luật nằm ở `backend/src/booking/rate-rule.ts`.
 */
export interface RateRuleView extends RateRuleCondition, RoomRate {
  id: string;
  roomTypeId: string;
  name: string;
  updatedAt: Date;
}

/** Trần kỹ thuật một hạng, không phải quy định kinh doanh. */
export const MAX_RATE_RULES = 50;

export const RATE_RULE_KEYS = [
  'roomTypeId',
  'name',
  'dateFrom',
  'dateTo',
  'weekdays',
  'timeFrom',
  'timeTo',
  ...RATE_KEYS,
] as const satisfies readonly (keyof RateRuleView)[];

const NAME = 'Tên giá riêng dài từ 1 đến 60 ký tự';
const DATE = 'Ngày dạng YYYY-MM-DD, từ năm 2000';
const TIME = 'Giờ dạng HH:MM, từ 00:00 đến 23:59';
const WEEKDAYS = 'Thứ là các số khác nhau từ 1 (Thứ Hai) đến 7 (Chủ nhật)';

const date = z.iso.date(DATE).regex(/^2/, DATE).nullable();
const time = z
  .string(TIME)
  .regex(/^([01]\d|2[0-3]):[0-5]\d$/, TIME)
  .nullable();

const fields = rateSchema.extend({
  roomTypeId: idSchema,
  name: z
    .string(NAME)
    .normalize('NFC')
    .trim()
    .min(1, NAME)
    .max(60, NAME)
    .regex(
      /^[^\p{Cc}\p{Cs}]*$/u,
      'Tên giá riêng không được có ký tự điều khiển',
    ),
  dateFrom: date,
  dateTo: date,
  weekdays: z
    .array(z.int(WEEKDAYS).min(1, WEEKDAYS).max(7, WEEKDAYS), WEEKDAYS)
    .min(1, WEEKDAYS)
    .refine((days) => new Set(days).size === days.length, WEEKDAYS)
    .transform((days) => days.toSorted((a, b) => a - b))
    .nullable(),
  timeFrom: time,
  timeTo: time,
});

function checkCondition(
  rule: RateRuleCondition,
  ctx: z.core.$RefinementCtx,
): void {
  const fail = (path: string, message: string) =>
    ctx.addIssue({ code: 'custom', path: [path], message });
  if ((rule.dateFrom === null) !== (rule.dateTo === null)) {
    fail('dateTo', 'Ngày bắt đầu và ngày kết thúc phải cùng có hoặc cùng bỏ');
  } else if (
    rule.dateFrom !== null &&
    rule.dateTo !== null &&
    rule.dateFrom > rule.dateTo
  ) {
    fail('dateTo', 'Ngày kết thúc không được trước ngày bắt đầu');
  }
  if ((rule.timeFrom === null) !== (rule.timeTo === null)) {
    fail('timeTo', 'Giờ bắt đầu và giờ kết thúc phải cùng có hoặc cùng bỏ');
  } else if (rule.timeFrom !== null && rule.timeFrom === rule.timeTo) {
    fail('timeTo', 'Giờ kết thúc phải khác giờ bắt đầu');
  }
  if (
    rule.dateFrom === null &&
    rule.weekdays === null &&
    rule.timeFrom === null
  ) {
    fail('weekdays', 'Chọn ít nhất ngày, thứ hoặc khung giờ áp dụng');
  }
}

/** Gửi đủ mọi trường, trường không dùng để null. */
export const createRateRuleSchema = fields.superRefine(checkCondition);
export type RateRuleInput = z.infer<typeof createRateRuleSchema>;

/**
 * Như lúc tạo, thay cả luật. `expectedUpdatedAt` = `updatedAt` của bản người sửa đang thấy;
 * luật đã đổi thì 409 `rate_rule_changed`. Không gửi thì không so.
 */
export const updateRateRuleSchema = fields
  .extend({ expectedUpdatedAt: z.iso.datetime({ offset: true }).optional() })
  .superRefine(checkCondition);
export type UpdateRateRule = z.infer<typeof updateRateRuleSchema>;

/** Query của lệnh xoá: `expectedUpdatedAt` như lúc sửa, không gửi thì không so. */
export const removeRateRuleSchema = z.strictObject({
  expectedUpdatedAt: z.iso.datetime({ offset: true }).optional(),
});
export type RemoveRateRule = z.infer<typeof removeRateRuleSchema>;
