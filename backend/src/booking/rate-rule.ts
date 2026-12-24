import { wallClock } from './guest-window.js';
import type { RoomRate } from './room-rate.js';

/** Khi nào một giá riêng được áp. Phần nào không dùng thì cả cụm là null. */
export interface RateRuleCondition {
  /** "YYYY-MM-DD", tính cả hai đầu. */
  dateFrom: string | null;
  dateTo: string | null;
  /** 1 = Thứ Hai ... 7 = Chủ nhật. */
  weekdays: number[] | null;
  /** "HH:MM", gồm timeFrom, không gồm timeTo; timeFrom > timeTo là qua nửa đêm. */
  timeFrom: string | null;
  timeTo: string | null;
}

/** Một dòng của bảng `room_rate_rules`, phần cần để tính giá. */
export interface RateRule extends RateRuleCondition {
  rate: RoomRate;
}

/**
 * Biểu thức SQL trả các giá riêng (`RateRule[]`) của hạng `rt`, luật tạo sau đứng SAU
 * (`effectiveRate` dựa vào thứ tự này). Không có luật nào thì mảng rỗng.
 */
export const RATE_RULES_JSON = `(
  SELECT COALESCE(json_agg(json_build_object(
    'dateFrom', to_char(ru.date_from, 'YYYY-MM-DD'), 'dateTo', to_char(ru.date_to, 'YYYY-MM-DD'),
    'weekdays', ru.weekdays,
    'timeFrom', to_char(ru.time_from, 'HH24:MI'), 'timeTo', to_char(ru.time_to, 'HH24:MI'),
    'rate', json_build_object(
      'hourFirstHours', ru.hour_first_hours, 'hourFirstVnd', ru.hour_first_vnd,
      'hourExtraVnd', ru.hour_extra_vnd, 'nightVnd', ru.night_vnd, 'dayVnd', ru.day_vnd)
    ) ORDER BY ru.created_at, ru.id), '[]'::json)
  FROM room_rate_rules ru WHERE ru.room_type_id = rt.id)`;

const DAY_MS = 86_400_000;
const DAY_MINUTES = 1440;

const minutesOf = (time: string) =>
  Number(time.slice(0, 2)) * 60 + Number(time.slice(3, 5));

/** Độ dài khung giờ tính bằng phút; không có khung giờ thì null. */
function windowMinutes(rule: RateRuleCondition): number | null {
  if (rule.timeFrom === null || rule.timeTo === null) return null;
  const span = minutesOf(rule.timeTo) - minutesOf(rule.timeFrom);
  return (span + DAY_MINUTES) % DAY_MINUTES;
}

/** `wall`: giờ nhận phòng trên đồng hồ khách sạn, biểu diễn như giờ UTC (`wallClock`). */
function matches(rule: RateRuleCondition, wall: number): boolean {
  let day = Math.floor(wall / DAY_MS) * DAY_MS;
  if (rule.timeFrom !== null && rule.timeTo !== null) {
    const minute = Math.floor((wall - day) / 60_000);
    const from = minutesOf(rule.timeFrom);
    const to = minutesOf(rule.timeTo);
    if (from < to) {
      if (minute < from || minute >= to) return false;
    } else if (minute < to) {
      // Phần sau nửa đêm: khung bắt đầu từ hôm trước, ngày và thứ xét theo hôm trước.
      day -= DAY_MS;
    } else if (minute < from) {
      return false;
    }
  }
  const date = new Date(day);
  if (rule.dateFrom !== null && rule.dateTo !== null) {
    const text = date.toISOString().slice(0, 10);
    if (text < rule.dateFrom || text > rule.dateTo) return false;
  }
  return (
    rule.weekdays === null || rule.weekdays.includes(date.getUTCDay() || 7)
  );
}

/** Dương: `a` thắng `b`; 0: hoà, luật tạo sau thắng. */
function compare(a: RateRuleCondition, b: RateRuleCondition): number {
  const dated = Number(a.dateFrom !== null) - Number(b.dateFrom !== null);
  if (dated !== 0) return dated;
  // Không có khung giờ thì coi như dài hơn mọi khung giờ.
  const length = (rule: RateRuleCondition) =>
    windowMinutes(rule) ?? DAY_MINUTES;
  return length(b) - length(a);
}

/**
 * Bảng giá áp cho lượt khách nhận phòng lúc `startsAt`: giá riêng thắng cuộc, không có luật
 * nào khớp thì giá thường. Cả lượt dùng một bảng giá, không chia theo khung (chủ dự án chốt
 * 24/12/2026). Hạng chưa có giá thường thì vẫn là chưa có giá.
 * - Giá khai cho ngày cụ thể luôn thắng giá khai theo thứ, khung giờ.
 * - Cùng nhóm: có khung giờ thắng không có, khung ngắn hơn thắng, còn hoà thì luật tạo sau
 *   thắng (`rules` xếp theo lúc tạo, xem `RATE_RULES_JSON`).
 */
export function effectiveRate(
  base: RoomRate | null,
  rules: readonly RateRule[],
  startsAt: Date,
  timeZone: string,
): RoomRate | null {
  if (base === null || rules.length === 0) return base;
  const wall = wallClock(startsAt, timeZone);
  let best: RateRule | null = null;
  for (const rule of rules) {
    if (!matches(rule, wall)) continue;
    if (best === null || compare(rule, best) >= 0) best = rule;
  }
  return best?.rate ?? base;
}
