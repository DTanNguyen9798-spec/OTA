import type { StayType } from './booking.service.js';

/**
 * Khung giờ khách được tự đặt trên app. Đây là mức mặc định chủ dự án chốt 14/12/2026
 * (docs/nghiep-vu-khach-san.md, mục 1), khớp với `stay_window.dart` của app Khách.
 * Khách sạn chưa cài riêng được. Nhân viên đặt tại quầy không bị các giới hạn này.
 */
const MAX_HOURS = 8;
/** Số ngày đặt trước được, tính cả hôm nay. */
const BOOKABLE_DAYS = 3;
const NIGHT_ENTRY_HOUR = 22;
const DAY_ENTRY_HOUR = 14;
const CHECKOUT_HOUR = 12;
/** Vào trễ nhất, đếm từ 00:00 của ngày đặt: 27 là 03:00 sáng hôm sau. */
const LAST_ENTRY_HOUR = 27;
/** Bù độ trễ mạng và đồng hồ máy khách lệch: chọn 14:00 rồi gửi lúc 14:00:05 vẫn được. */
const LATE_GRACE_MS = 5 * 60_000;

/** Quy tắc gửi cho app, cùng tên với `BookingRules` của app Khách. */
export const GUEST_RULES = {
  maxHours: MAX_HOURS,
  bookableDays: BOOKABLE_DAYS,
  dayLastStartHour: LAST_ENTRY_HOUR,
} as const;

const HALF_HOUR_MS = 30 * 60_000;
const HOUR_MS = 3_600_000;
const DAY_MS = 24 * HOUR_MS;

/** Giờ trên đồng hồ treo tường của khách sạn, biểu diễn như thể là giờ UTC. */
function wallClock(instant: Date, timeZone: string): number {
  const parts = new Intl.DateTimeFormat('en-US', {
    timeZone,
    hourCycle: 'h23',
    year: 'numeric',
    month: 'numeric',
    day: 'numeric',
    hour: 'numeric',
    minute: 'numeric',
    second: 'numeric',
  }).formatToParts(instant);
  const get = (type: Intl.DateTimeFormatPartTypes) =>
    Number(parts.find((p) => p.type === type)?.value);
  return (
    Date.UTC(
      get('year'),
      get('month') - 1,
      get('day'),
      get('hour'),
      get('minute'),
      get('second'),
    ) + instant.getUTCMilliseconds()
  );
}

const startOfDay = (wall: number) => Math.floor(wall / DAY_MS) * DAY_MS;

export function isGuestWindow(
  stayType: StayType,
  startsAt: Date,
  endsAt: Date,
  now: Date,
  timeZone: string,
): boolean {
  const start = wallClock(startsAt, timeZone);
  const end = wallClock(endsAt, timeZone);
  const current = wallClock(now, timeZone);
  if (start % HALF_HOUR_MS !== 0 || end <= start) return false;
  if (start < current - LATE_GRACE_MS) return false;
  if (start >= startOfDay(current) + BOOKABLE_DAYS * DAY_MS) return false;

  if (stayType === 'hour') {
    const duration = end - start;
    return duration % HOUR_MS === 0 && duration <= MAX_HOURS * HOUR_MS;
  }
  // Vào lúc 1 giờ sáng vẫn thuộc đêm hôm trước.
  const date = startOfDay(start - CHECKOUT_HOUR * HOUR_MS);
  const entry = stayType === 'night' ? NIGHT_ENTRY_HOUR : DAY_ENTRY_HOUR;
  return (
    start >= date + entry * HOUR_MS &&
    start <= date + LAST_ENTRY_HOUR * HOUR_MS &&
    end === date + DAY_MS + CHECKOUT_HOUR * HOUR_MS
  );
}
